//! Video and input for a session on the USB cable tunnel.
//!
//! There is no network and therefore no WebRTC: encoded H.264 frames, cursor updates and control
//! messages travel as binary messages of the already encrypted session. The iPad acknowledges each
//! frame it displays; the encoder pauses while [`WINDOW`] frames are still on their way, so the
//! picture can never fall behind the pen.

use super::rtc::{self, PipelineCommand, RtcContext, State};
use std::collections::VecDeque;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::sync::mpsc;

/// Frames allowed between the encoder and the iPad's screen.
pub const WINDOW: u32 = 3;
const ACK_TIMEOUT: Duration = Duration::from_secs(2);

/// Agent → iPad binary message kinds.
pub const OUT_VIDEO: u8 = 1;
pub const OUT_CURSOR: u8 = 2;
/// iPad → agent binary message kinds.
pub const IN_INPUT: u8 = 3;
pub const IN_ACK: u8 = 4;

/// Video header: kind, flags (bit 0 = keyframe), two reserved bytes, frame number (LE).
pub const VIDEO_HEADER: usize = 8;

pub enum CableOut {
    /// A binary message, already framed with its kind byte.
    Binary(Vec<u8>),
    /// A control message (same JSON as the WebRTC control channel).
    Control(String),
}

pub enum CableCommand {
    Input(Vec<u8>),
    Control(serde_json::Value),
    Ack(u32),
}

pub fn video_message(frame: u32, keyframe: bool, data: &[u8]) -> Vec<u8> {
    let mut message = Vec::with_capacity(VIDEO_HEADER + data.len());
    message.extend_from_slice(&[OUT_VIDEO, u8::from(keyframe), 0, 0]);
    message.extend_from_slice(&frame.to_le_bytes());
    message.extend_from_slice(data);
    message
}

/// Where the time goes between the capture of a frame and its acknowledgement by the iPad.
#[derive(Default)]
struct Delays {
    sent: VecDeque<(u32, Instant)>,
    encode: Vec<f32>,
    link: Vec<f32>,
    since: Option<Instant>,
}

/// Median and 95th percentile, in milliseconds.
type Spread = (f32, f32);

fn spread(values: &mut Vec<f32>) -> Spread {
    let mut values = std::mem::take(values);
    if values.is_empty() {
        return (0.0, 0.0);
    }
    values.sort_by(f32::total_cmp);
    let at = |f: f32| values[((values.len() - 1) as f32 * f) as usize];
    (at(0.5), at(0.95))
}

impl Delays {
    fn sent(&mut self, frame: u32, captured_at: Instant) {
        self.encode
            .push(captured_at.elapsed().as_secs_f32() * 1000.0);
        self.sent.push_back((frame, Instant::now()));
        if self.sent.len() > 64 {
            self.sent.pop_front();
        }
    }

    fn acknowledged(&mut self, frame: u32) {
        while let Some((id, at)) = self.sent.front().copied() {
            // Numbers wrap: anything "after" the acknowledged frame is still on its way.
            if frame.wrapping_sub(id) > u32::MAX / 2 {
                break;
            }
            self.sent.pop_front();
            if id == frame {
                self.link.push(at.elapsed().as_secs_f32() * 1000.0);
            }
        }
    }

    /// Encoding and link delays of the last period, and how many frames it had.
    fn report(&mut self, period: Duration) -> Option<(Spread, Spread, usize)> {
        let since = *self.since.get_or_insert_with(Instant::now);
        if since.elapsed() < period || self.link.is_empty() {
            return None;
        }
        self.since = Some(Instant::now());
        let frames = self.link.len();
        Some((spread(&mut self.encode), spread(&mut self.link), frames))
    }
}

pub async fn run(
    ctx: RtcContext,
    mut commands: mpsc::UnboundedReceiver<CableCommand>,
    out: mpsc::Sender<CableOut>,
    outstanding: Arc<AtomicU32>,
) {
    let mut state = State::new(ctx);
    state.connected = true;
    state.cursor_open = true;
    state.announce();
    let mut stop = state.ctx.stop.clone();
    let mut ticker = tokio::time::interval(Duration::from_millis(500));
    let mut frame = 0u32;
    let mut last_ack = Instant::now();
    let mut delays = Delays::default();
    let _ = state.ctx.pipeline.send(PipelineCommand::Keyframe);

    loop {
        for message in std::mem::take(&mut state.pending_control) {
            if out.send(CableOut::Control(message)).await.is_err() {
                state.ended = true;
                break;
            }
        }
        if let Some(cursor) = state.pending_cursor.take() {
            let mut message = vec![OUT_CURSOR];
            message.extend_from_slice(&cursor);
            if out.send(CableOut::Binary(message)).await.is_err() {
                state.ended = true;
            }
        }
        if state.ended {
            break;
        }
        tokio::select! {
            _ = stop.changed() => break,
            video = state.ctx.video.recv() => {
                let Some(video) = video else { break };
                frame = frame.wrapping_add(1);
                delays.sent(frame, video.captured_at);
                let message = video_message(frame, video.keyframe, &video.data);
                state.sent_bytes.0 += message.len() as u64;
                state.sent_bytes.2 += 1;
                if out.send(CableOut::Binary(message)).await.is_err() {
                    break;
                }
            }
            event = state.ctx.events.recv() => {
                let Some(event) = event else { break };
                rtc::handle_pipeline_event(&mut state, event);
            }
            command = commands.recv() => match command {
                Some(CableCommand::Input(packet)) => rtc::handle_input(&mut state, &packet, false),
                Some(CableCommand::Control(message)) => {
                    if let Ok(bytes) = serde_json::to_vec(&message) {
                        rtc::handle_control(&mut state, &bytes);
                    }
                }
                Some(CableCommand::Ack(id)) => {
                    delays.acknowledged(id);
                    last_ack = Instant::now();
                    let _ = outstanding.fetch_update(Ordering::SeqCst, Ordering::SeqCst, |n| {
                        Some(n.saturating_sub(1))
                    });
                }
                None => break,
            },
            _ = ticker.tick() => {
                // A frame the iPad never acknowledged must not stall the picture forever. One new
                // frame is enough to find out: more would only queue behind a slow link.
                if outstanding.load(Ordering::SeqCst) >= WINDOW && last_ack.elapsed() > ACK_TIMEOUT {
                    tracing::warn!("cable: no acknowledgement for {:.1} s", last_ack.elapsed().as_secs_f32());
                    outstanding.store(WINDOW - 1, Ordering::SeqCst);
                    last_ack = Instant::now();
                    let _ = state.ctx.pipeline.send(PipelineCommand::Keyframe);
                }
                if let Some((encode, link, frames)) = delays.report(Duration::from_secs(2)) {
                    state.rtt_ms = Some(link.0);
                    tracing::info!(
                        "cable: encode p50 {:.1} p95 {:.1} ms, link p50 {:.1} p95 {:.1} ms, {frames} frames",
                        encode.0, encode.1, link.0, link.1
                    );
                }
                rtc::periodic(&mut state);
            }
        }
    }

    let _ = state
        .ctx
        .injector
        .send(crate::platform::inject::InjectCommand::Event(
            crate::input::InputEvent::ReleaseAll,
        ));
    let _ = state.ctx.pipeline.send(PipelineCommand::Stop);
    {
        let mut info = state.ctx.info.write();
        info.streaming = false;
        info.stats = None;
    }
    (state.ctx.on_change)();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn video_messages_have_a_fixed_header() {
        let message = video_message(0x0102_0304, true, &[9, 8]);
        assert_eq!(message, [OUT_VIDEO, 1, 0, 0, 4, 3, 2, 1, 9, 8]);
    }
}
