import Foundation
import Network

/// The USB cable side of the app. The PC reaches this app through Apple's USB service, which
/// connects to a loopback port on the tablet; no Wi-Fi, hotspot or network is involved. The bridge
/// lets the app's own TLS WebSocket client use that tunnel: the client connects to a second
/// loopback port and the bytes are copied between the two, so TLS stays end to end with the PC.
@MainActor
final class CableBridge: ObservableObject {
    nonisolated static let port: UInt16 = 47810
    private static let preambleLimit = 2048

    /// The PC at the other end of the cable, while it is plugged in and running.
    @Published private(set) var peer: PC?
    /// Loopback port the app's WebSocket client connects to.
    private(set) var proxyPort: UInt16?

    private var tunnelListener: NWListener?
    private var proxyListener: NWListener?
    /// Tunnels that have not introduced themselves yet: nothing else keeps them alive.
    private var arriving: [Tunnel] = []
    private var idle: Tunnel?
    /// The app's client, when it connects a moment before the PC has a tunnel ready.
    private var waiting: NWConnection?
    private var active: [Tunnel] = []
    private let tunnelPort: UInt16

    init(tunnelPort: UInt16 = CableBridge.port) {
        self.tunnelPort = tunnelPort
    }

    func start() {
        if tunnelListener == nil { tunnelListener = listen(on: tunnelPort) { [weak self] in self?.accept($0) } }
        // The port is picked here rather than left to the system: the client has to be told which one.
        if proxyListener == nil {
            proxyListener = listen(on: UInt16.random(in: 49_152...60_999), exclusive: true) { [weak self] in self?.bridge($0) }
        }
    }

    func stop() {
        tunnelListener?.cancel()
        proxyListener?.cancel()
        tunnelListener = nil
        proxyListener = nil
        proxyPort = nil
        arriving.forEach { $0.close() }
        arriving = []
        idle?.close()
        idle = nil
        waiting?.cancel()
        waiting = nil
        active.forEach { $0.close() }
        active = []
        peer = nil
    }

    private func listen(on port: UInt16, exclusive: Bool = false,
                        handler: @escaping (NWConnection) -> Void) -> NWListener? {
        // Pen strokes and acknowledgements are tiny: never hold them back to fill a packet.
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = !exclusive
        let endpoint = NWEndpoint.Port(rawValue: port) ?? .any
        // Loopback only: nothing on the Wi-Fi network can ever reach these ports.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: endpoint)
        guard let listener = try? NWListener(using: parameters) else { return nil }
        listener.newConnectionHandler = { connection in
            Task { @MainActor in handler(connection) }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor in
                guard let self, let listener else { return }
                switch state {
                case .ready where self.proxyListener === listener:
                    self.proxyPort = port
                case .failed, .waiting:
                    listener.cancel()
                    if self.tunnelListener === listener { self.tunnelListener = nil }
                    if self.proxyListener === listener {
                        self.proxyListener = nil
                        self.proxyPort = nil
                    }
                    try? await Task.sleep(for: .seconds(1))
                    self.start()
                default:
                    break
                }
            }
        }
        listener.start(queue: .main)
        return listener
    }

    /// A tunnel opened by the PC. It introduces itself with one line of JSON.
    private func accept(_ connection: NWConnection) {
        let tunnel = Tunnel(connection)
        tunnel.onClose = { [weak self] closed in self?.lost(closed) }
        arriving.append(tunnel)
        tunnel.start(preambleLimit: Self.preambleLimit) { [weak self, weak tunnel] line in
            guard let self, let tunnel, let pc = Self.computer(from: line) else {
                tunnel?.close()
                return
            }
            // It may have closed while the introduction was on its way here.
            guard self.arriving.contains(where: { $0 === tunnel }) else { return }
            self.arriving.removeAll { $0 === tunnel }
            if let client = self.waiting {
                self.waiting = nil
                self.active.append(tunnel)
                tunnel.attach(client)
            } else {
                self.idle?.close()
                self.idle = tunnel
            }
            if self.peer != pc { self.peer = pc }
        }
    }

    private func lost(_ tunnel: Tunnel) {
        arriving.removeAll { $0 === tunnel }
        active.removeAll { $0 === tunnel }
        if idle === tunnel { idle = nil }
        guard idle == nil, active.isEmpty else { return }
        // The PC re-arms a tunnel within a fraction of a second unless the cable is gone.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if let self, self.idle == nil, self.active.isEmpty { self.peer = nil }
        }
    }

    /// The app's WebSocket client: hand it the armed tunnel, or the next one to arrive.
    private func bridge(_ client: NWConnection) {
        if let tunnel = idle {
            idle = nil
            active.append(tunnel)
            tunnel.attach(client)
            return
        }
        waiting?.cancel()
        waiting = client
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.waiting === client else { return }
            self.waiting = nil
            client.cancel()
        }
    }

    /// Returns as soon as this PC is on the cable, or once the limit has passed.
    func wait(for pc: PC, upTo limit: Duration) async {
        let end = ContinuousClock.now + limit
        while !Task.isCancelled, ContinuousClock.now < end {
            if peer?.id == pc.id, proxyPort != nil { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Parses the PC introduction. Public values only: pairing still needs the code shown on the PC.
    nonisolated static func computer(from line: Data) -> PC? {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              message["vp"] as? Int == 1,
              let id = message["id"] as? String,
              let host = message["host"] as? String,
              let fingerprint = message["fp"] as? String,
              let encoded = message["ca"] as? String,
              let authority = try? Data(base64URL: encoded, length: 32)
        else { return nil }
        let name = String((message["name"] as? String ?? host).prefix(48))
        let pc = PC(host: host.hasSuffix(".local") ? host : host + ".local", name: name,
                    fingerprint: fingerprint, authority: authority)
        guard pc.agentID == id, (try? pc.endpoint()) != nil else { return nil }
        return pc
    }
}

/// One connection from the PC, and later the local client it is spliced to. Everything runs on its
/// own queue: video bytes must not wait for the interface.
final class Tunnel: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.zaalis.visionpro.tunnel", qos: .userInteractive)
    private let remote: NWConnection
    private var local: NWConnection?
    private var closed = false
    /// Set before `start`, called once on the main actor.
    var onClose: (@MainActor (Tunnel) -> Void)?

    init(_ remote: NWConnection) {
        self.remote = remote
    }

    func start(preambleLimit: Int, preamble: @escaping @MainActor (Data) -> Void) {
        remote.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.shut()
            default: break
            }
        }
        remote.start(queue: queue)
        queue.async { self.readPreamble(Data(), limit: preambleLimit, done: preamble) }
    }

    private func readPreamble(_ received: Data, limit: Int, done: @escaping @MainActor (Data) -> Void) {
        remote.receive(minimumIncompleteLength: 1, maximumLength: limit) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            var buffer = received
            buffer.append(data ?? Data())
            if let end = buffer.firstIndex(of: 0x0A) {
                // The PC sends nothing else until this app's client speaks first.
                let line = Data(buffer[buffer.startIndex..<end])
                DispatchQueue.main.async { MainActor.assumeIsolated { done(line) } }
                self.pump(self.remote, into: nil)
                return
            }
            guard error == nil, !complete, buffer.count < limit else { return self.shut() }
            self.readPreamble(buffer, limit: limit, done: done)
        }
    }

    /// Copies one direction. With no destination it only watches for the PC closing the tunnel;
    /// bytes that arrive once a client is attached are forwarded to it.
    private func pump(_ source: NWConnection, into destination: NWConnection?) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            if let data, !data.isEmpty {
                guard let target = destination ?? self.local else { return self.shut() }
                target.send(content: data, completion: .contentProcessed { [weak self] failure in
                    guard let self, !self.closed else { return }
                    if failure != nil || complete || error != nil { return self.shut() }
                    self.pump(source, into: destination)
                })
            } else if complete || error != nil {
                self.shut()
            } else {
                self.pump(source, into: destination)
            }
        }
    }

    func attach(_ client: NWConnection) {
        queue.async {
            guard !self.closed else { return client.cancel() }
            self.local = client
            client.stateUpdateHandler = { [weak self] state in
                if case .failed = state { self?.shut() }
            }
            client.start(queue: self.queue)
            self.pump(client, into: self.remote)
        }
    }

    func close() {
        queue.async { self.shut() }
    }

    /// Only ever called on `queue`.
    private func shut() {
        guard !closed else { return }
        closed = true
        remote.cancel()
        local?.cancel()
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onClose?(self) } }
    }
}
