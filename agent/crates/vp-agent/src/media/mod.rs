//! Media: codec negotiation, capture → encode → WebRTC pipeline, input dispatch.

pub mod cable;
pub mod codec;
pub mod engine;
pub mod rtc;

use crate::config::{Settings, VideoSettings};
use crate::protocol::{AgentCaps, AppliedVideo, ClientDisplay, RtcOffer};
use crate::session::SessionInfo;
use parking_lot::RwLock;
use std::sync::atomic::AtomicBool;
use std::sync::Arc;

pub struct MediaRequest {
    pub offer: RtcOffer,
    pub session_id: String,
    pub device_name: String,
    /// Present when the iPad reached this PC through the relay.
    pub relay: Option<crate::relay::RelayMediaLink>,
    /// Only address offered as ICE candidate (the USB cable the session arrived on), so video
    /// and input stay on the cable.
    pub bind: Option<std::net::Ipv4Addr>,
    /// Addresses never offered on a local-network session (cable addresses).
    pub exclude: Vec<std::net::Ipv4Addr>,
}

#[derive(Clone)]
pub struct MediaContext {
    /// Cleared instantly when the device is switched to view-only.
    pub control_allowed: Arc<AtomicBool>,
    pub info: Arc<RwLock<SessionInfo>>,
    pub settings: Settings,
    pub on_change: Arc<dyn Fn() + Send + Sync>,
}

pub struct MediaStarted {
    pub answer_sdp: String,
    pub applied: AppliedVideo,
    pub handle: Box<dyn MediaHandle>,
}

/// Video over the cable tunnel: no WebRTC, the frames travel in the encrypted session itself.
pub struct CableRequest {
    pub video: VideoSettings,
    pub display: ClientDisplay,
    pub device_name: String,
    pub pictureless: bool,
}

pub struct CableStarted {
    pub applied: AppliedVideo,
    pub handle: Box<dyn MediaHandle>,
    /// Frames, cursor and control messages to send to the iPad, in order.
    pub outbound: tokio::sync::mpsc::Receiver<cable::CableOut>,
}

/// Dropping the handle stops capture, encoding and the peer connection.
pub trait MediaHandle: Send {
    fn stop(&mut self);
    /// One input packet from the iPad (cable sessions; WebRTC has its own channels).
    fn input(&mut self, _packet: &[u8]) {}
    /// One control message from the iPad (cable sessions).
    fn control(&mut self, _message: serde_json::Value) {}
    /// The iPad displayed this video frame (cable flow control).
    fn ack(&mut self, _frame: u32) {}
}

pub trait MediaEngine: Send + Sync {
    fn capabilities(&self) -> AgentCaps;
    fn start(&self, request: MediaRequest, context: MediaContext) -> anyhow::Result<MediaStarted>;
    fn start_cable(
        &self,
        _request: CableRequest,
        _context: MediaContext,
    ) -> anyhow::Result<CableStarted> {
        anyhow::bail!("cable streaming is not available on this system")
    }
}
