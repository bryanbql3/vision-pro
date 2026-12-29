//! USB cable tunnel: the iPad app and this PC talk through the cable itself, with no network at all.
//!
//! Apple's USB service (installed with "Apple Devices" or iTunes, listening on 127.0.0.1:27015)
//! can open a TCP stream to an app on a plugged-in iPad or iPhone. The iPad app listens on
//! [`IPAD_PORT`]; this module keeps one idle tunnel armed per device, tells the app who this PC is,
//! and, as soon as the app starts talking, splices the tunnel into the local TLS signaling server.
//! TLS and the Vision-Pro session layer stay end to end: the tunnel only carries opaque bytes.

use crate::agent::Core;
use crate::util::b64u;
use serde::Serialize;
use std::collections::{HashMap, HashSet};
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpSocket, TcpStream};
use tokio::task::JoinHandle;

/// Port the iPad app listens on (loopback only on the tablet).
pub const IPAD_PORT: u16 = 47810;
const APPLE_SERVICE: SocketAddr = SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), 27015);
const SCAN: Duration = Duration::from_millis(500);
const RETRY: Duration = Duration::from_millis(250);
const STEP: Duration = Duration::from_secs(3);
/// Failed or empty device lists in a row before the cable is considered gone. The Apple service
/// is shared with other programs and misses a request now and then.
const MISSES: u32 = 4;
const MAX_REPLY: usize = 1024 * 1024;

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CableStatus {
    /// Apple's USB service answers on this PC.
    pub service: bool,
    /// iPads and iPhones plugged in with a data cable.
    pub devices: usize,
    /// Devices whose Vision-Pro app is open and ready to use the cable.
    pub ready: usize,
}

/// Source ports of the tunnel connections to our own server, so it can tell them apart.
#[derive(Default)]
pub struct CablePeers(parking_lot::Mutex<HashSet<SocketAddr>>);

impl CablePeers {
    pub fn contains(&self, peer: SocketAddr) -> bool {
        self.0.lock().contains(&peer)
    }
}

pub struct Monitor(JoinHandle<()>);

impl Drop for Monitor {
    fn drop(&mut self) {
        self.0.abort();
    }
}

impl Monitor {
    pub fn start(core: Arc<Core>) -> Monitor {
        Monitor(tokio::spawn(monitor(core)))
    }
}

/// Aborts its tasks when dropped (device unplugged or service stopped).
struct Worker {
    task: JoinHandle<()>,
}

impl Drop for Worker {
    fn drop(&mut self) {
        self.task.abort();
    }
}

fn service_address() -> SocketAddr {
    // Debug builds only: the end-to-end tests stand in for Apple's service.
    #[cfg(debug_assertions)]
    if let Some(address) = std::env::var("VP_USBMUX_ADDR")
        .ok()
        .and_then(|v| v.parse::<SocketAddr>().ok())
        .filter(|a| a.ip().is_loopback())
    {
        return address;
    }
    APPLE_SERVICE
}

fn publish(core: &Core, status: CableStatus) {
    let changed = {
        let mut current = core.cable.write();
        let changed = *current != status;
        *current = status;
        changed
    };
    if changed {
        let _ = core.events.send(crate::events::AgentEvent::SessionsChanged);
    }
}

/// Remembers the plugged-in devices through short hiccups of the Apple service.
#[derive(Default)]
struct Presence {
    service: bool,
    failures: u32,
    /// Device and how many lists in a row did not have it.
    devices: Vec<(u32, u32)>,
}

impl Presence {
    /// `None` is a request that failed.
    fn update(&mut self, listed: Option<&[u32]>) {
        match listed {
            Some(_) => {
                self.failures = 0;
                self.service = true;
            }
            None => {
                self.failures += 1;
                self.service &= self.failures < MISSES;
            }
        }
        let listed = listed.unwrap_or_default();
        for (id, missed) in &mut self.devices {
            *missed = if listed.contains(id) { 0 } else { *missed + 1 };
        }
        self.devices.retain(|(_, missed)| *missed < MISSES);
        for id in listed {
            if !self.devices.iter().any(|(known, _)| known == id) {
                self.devices.push((*id, 0));
            }
        }
    }

    fn ids(&self) -> Vec<u32> {
        self.devices.iter().map(|(id, _)| *id).collect()
    }
}

/// Running sessions. They belong to the monitor and not to a device's worker: only the closing of
/// their own tunnel may end them, never a missing line in a device list.
type Sessions = Arc<tokio::sync::Mutex<tokio::task::JoinSet<()>>>;

async fn monitor(core: Arc<Core>) {
    let mut workers: HashMap<u32, Worker> = HashMap::new();
    let ready = Arc::new(parking_lot::Mutex::new(HashSet::<u32>::new()));
    let sessions: Sessions = Arc::default();
    let mut presence = Presence::default();
    loop {
        let enabled = core.settings.read().network.usb_direct;
        if enabled {
            let listed = tokio::time::timeout(STEP, list_devices(service_address()))
                .await
                .unwrap_or_else(|_| Err(anyhow::anyhow!("Apple USB service timed out")));
            match listed {
                Ok(devices) => presence.update(Some(&devices)),
                Err(error) => {
                    if presence.service {
                        tracing::warn!(%error, "Apple USB service did not answer");
                    }
                    presence.update(None);
                }
            }
        } else {
            presence = Presence::default();
        }
        let devices = presence.ids();
        workers.retain(|id, _| {
            let kept = devices.contains(id);
            if !kept {
                tracing::info!(device = id, "cable: device gone");
            }
            kept
        });
        ready.lock().retain(|id| devices.contains(id));
        for id in &devices {
            if workers.get(id).is_none_or(|w| w.task.is_finished()) {
                tracing::info!(device = id, "cable: device attached");
                let task = tokio::spawn(device_loop(
                    core.clone(),
                    *id,
                    ready.clone(),
                    sessions.clone(),
                ));
                workers.insert(*id, Worker { task });
            }
        }
        publish(
            &core,
            CableStatus {
                service: presence.service,
                devices: devices.len(),
                ready: ready.lock().len(),
            },
        );
        tokio::time::sleep(SCAN).await;
    }
}

/// Keeps one tunnel armed to a device; each tunnel the app starts using is served in the background.
async fn device_loop(
    core: Arc<Core>,
    device: u32,
    ready: Arc<parking_lot::Mutex<HashSet<u32>>>,
    sessions: Sessions,
) {
    loop {
        match arm(&core, device).await {
            Ok(mut tunnel) => {
                if ready.lock().insert(device) {
                    tracing::info!(device, "cable: iPad app ready");
                }
                // The app sends nothing until it wants a session, so waiting here costs nothing
                // and the local server's TLS timer does not start before it is needed.
                let mut first = [0u8; 4096];
                match tunnel.read(&mut first).await {
                    Ok(n) if n > 0 => {
                        let core = core.clone();
                        let head = first[..n].to_vec();
                        let mut sessions = sessions.lock().await;
                        while sessions.try_join_next().is_some() {}
                        sessions.spawn(async move {
                            let started = std::time::Instant::now();
                            let result = splice(core, tunnel, head).await;
                            let seconds = started.elapsed().as_secs();
                            match result {
                                Ok(()) => tracing::info!(seconds, "cable: tunnel closed"),
                                Err(error) => {
                                    tracing::warn!(%error, seconds, "cable: tunnel broken")
                                }
                            }
                        });
                    }
                    _ => {
                        if ready.lock().remove(&device) {
                            tracing::info!(device, "cable: iPad app closed");
                        }
                        tokio::time::sleep(RETRY).await;
                    }
                }
            }
            Err(error) => {
                if ready.lock().remove(&device) {
                    tracing::info!(device, %error, "cable: iPad app closed");
                }
                tokio::time::sleep(RETRY).await;
            }
        }
    }
}

/// Opens a tunnel and introduces this PC to the app.
async fn arm(core: &Core, device: u32) -> anyhow::Result<TcpStream> {
    let mut tunnel =
        tokio::time::timeout(STEP, connect(service_address(), device, IPAD_PORT)).await??;
    let identity = core.identity.read().clone();
    let name: String = core
        .settings
        .read()
        .computer_name
        .chars()
        .filter(|c| !c.is_control())
        .take(48)
        .collect();
    let mut hello = serde_json::to_vec(&serde_json::json!({
        "vp": 1,
        "id": identity.agent_id,
        "name": name,
        "host": core.hostname,
        "fp": identity.fingerprint,
        "ca": core.authority_digest(),
    }))?;
    hello.push(b'\n');
    tokio::time::timeout(STEP, tunnel.write_all(&hello)).await??;
    Ok(tunnel)
}

/// Connects the tunnel to the local signaling server and copies bytes until either side closes.
async fn splice(core: Arc<Core>, mut tunnel: TcpStream, head: Vec<u8>) -> anyhow::Result<()> {
    let port = core.settings.read().network.https_port;
    let socket = TcpSocket::new_v4()?;
    socket.bind(SocketAddr::from((Ipv4Addr::LOCALHOST, 0)))?;
    let source = socket.local_addr()?;
    // Registered before connecting: the server looks the port up as soon as it accepts.
    core.cable_peers.0.lock().insert(source);
    let result = async {
        let mut local = socket
            .connect(SocketAddr::from((Ipv4Addr::LOCALHOST, port)))
            .await?;
        local.set_nodelay(true)?;
        local.write_all(&head).await?;
        tokio::io::copy_bidirectional(&mut tunnel, &mut local).await?;
        anyhow::Ok(())
    }
    .await;
    core.cable_peers.0.lock().remove(&source);
    result
}

// --- Apple usbmux protocol ------------------------------------------------------------------

fn request_packet(message_type: &str, fields: &[(&str, u64)]) -> Vec<u8> {
    let mut body = String::from(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict>\
         <key>ProgName</key><string>Vision-Pro</string>\
         <key>ClientVersionString</key><string>Vision-Pro</string>\
         <key>kLibUSBMuxVersion</key><integer>3</integer>",
    );
    body.push_str(&format!(
        "<key>MessageType</key><string>{message_type}</string>"
    ));
    for (key, value) in fields {
        body.push_str(&format!("<key>{key}</key><integer>{value}</integer>"));
    }
    body.push_str("</dict></plist>");
    let mut packet = Vec::with_capacity(16 + body.len());
    for word in [16 + body.len() as u32, 1, 8, 1] {
        packet.extend_from_slice(&word.to_le_bytes());
    }
    packet.extend_from_slice(body.as_bytes());
    packet
}

async fn exchange(
    stream: &mut TcpStream,
    message_type: &str,
    fields: &[(&str, u64)],
) -> anyhow::Result<plist::Dictionary> {
    stream
        .write_all(&request_packet(message_type, fields))
        .await?;
    let mut header = [0u8; 16];
    stream.read_exact(&mut header).await?;
    let size = u32::from_le_bytes(header[..4].try_into()?) as usize;
    anyhow::ensure!(
        size > 16 && size <= MAX_REPLY,
        "invalid Apple USB reply size"
    );
    let mut body = vec![0u8; size - 16];
    stream.read_exact(&mut body).await?;
    let value: plist::Value = plist::from_bytes(&body)?;
    value
        .into_dictionary()
        .ok_or_else(|| anyhow::anyhow!("invalid Apple USB reply"))
}

/// Devices attached by cable (Wi-Fi sync entries are ignored).
async fn list_devices(service: SocketAddr) -> anyhow::Result<Vec<u32>> {
    let mut stream = TcpStream::connect(service).await?;
    let reply = exchange(&mut stream, "ListDevices", &[]).await?;
    Ok(usb_device_ids(&reply))
}

fn usb_device_ids(reply: &plist::Dictionary) -> Vec<u32> {
    let Some(list) = reply.get("DeviceList").and_then(|v| v.as_array()) else {
        return vec![];
    };
    list.iter()
        .filter_map(|entry| {
            let entry = entry.as_dictionary()?;
            let properties = entry.get("Properties")?.as_dictionary()?;
            if properties.get("ConnectionType")?.as_string()? != "USB" {
                return None;
            }
            u32::try_from(entry.get("DeviceID")?.as_unsigned_integer()?).ok()
        })
        .collect()
}

/// Returns a raw stream to `port` on the device.
async fn connect(service: SocketAddr, device: u32, port: u16) -> anyhow::Result<TcpStream> {
    let mut stream = TcpStream::connect(service).await?;
    stream.set_nodelay(true)?;
    let reply = exchange(
        &mut stream,
        "Connect",
        &[
            ("DeviceID", u64::from(device)),
            // Apple expects the port in network byte order, read as a little-endian integer.
            ("PortNumber", u64::from(port.swap_bytes())),
        ],
    )
    .await?;
    let status = reply.get("Number").and_then(|v| v.as_unsigned_integer());
    anyhow::ensure!(
        status == Some(0),
        "device refused the connection ({status:?})"
    );
    Ok(stream)
}

/// SHA-256 of the local certificate authority, as sent to the iPad over the cable and in mDNS.
pub(crate) fn authority_digest(cert_der: &[u8]) -> String {
    b64u(&crate::crypto::sha256(&[cert_der]))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn connect_requests_carry_the_port_in_network_order() {
        let packet = request_packet("Connect", &[("PortNumber", u64::from(0xBAC2u16))]);
        assert_eq!(IPAD_PORT, 0xBAC2);
        assert_eq!(
            u32::from_le_bytes(packet[..4].try_into().unwrap()) as usize,
            packet.len()
        );
        assert_eq!(u32::from_le_bytes(packet[8..12].try_into().unwrap()), 8);
        let body = std::str::from_utf8(&packet[16..]).unwrap();
        assert!(body.contains("<key>MessageType</key><string>Connect</string>"));
        let value: plist::Value = plist::from_bytes(body.as_bytes()).unwrap();
        assert!(value.as_dictionary().is_some());
    }

    #[test]
    fn a_hiccup_of_the_apple_service_does_not_unplug_the_ipad() {
        let mut presence = Presence::default();
        presence.update(Some(&[7]));
        for missing in [None, Some(&[][..]), None] {
            presence.update(missing);
            assert_eq!(presence.ids(), vec![7]);
            assert!(presence.service);
        }
        presence.update(Some(&[7]));
        for _ in 0..MISSES {
            presence.update(Some(&[]));
        }
        assert!(presence.ids().is_empty(), "a real unplug is still seen");
        for _ in 0..MISSES {
            presence.update(None);
        }
        assert!(!presence.service);
    }

    #[test]
    fn a_reattached_ipad_gets_its_worker_at_once() {
        let mut presence = Presence::default();
        presence.update(Some(&[7]));
        presence.update(Some(&[8]));
        assert!(presence.ids().contains(&8));
    }

    #[test]
    fn only_cable_devices_are_listed() {
        let body = br#"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>DeviceList</key><array>
            <dict><key>DeviceID</key><integer>3</integer><key>Properties</key><dict><key>ConnectionType</key><string>USB</string></dict></dict>
            <dict><key>DeviceID</key><integer>4</integer><key>Properties</key><dict><key>ConnectionType</key><string>Network</string></dict></dict>
        </array></dict></plist>"#;
        let value: plist::Value = plist::from_bytes(body).unwrap();
        assert_eq!(usb_device_ids(value.as_dictionary().unwrap()), vec![3]);
    }
}
