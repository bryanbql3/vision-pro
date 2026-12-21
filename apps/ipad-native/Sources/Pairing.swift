import Foundation
import Network
import SwiftUI
@preconcurrency import AVFoundation

struct PairLink {
    let host, name, fingerprint, token: String

    init(_ raw: String) throws {
        guard let url = URLComponents(string: raw), url.scheme == "https",
              let domain = url.host, domain.hasSuffix(".local"), domain.count > 6, domain.count <= 253,
              domain.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) }),
              url.port == 47800, url.path == "/", url.user == nil, url.password == nil, url.query == nil,
              let fragment = url.percentEncodedFragment, fragment.hasPrefix("/pair?"),
              let items = URLComponents(string: fragment.replacingOccurrences(of: "+", with: "%20"))?.queryItems
        else { throw SignalError("qr") }
        var values: [String: String] = [:]
        for item in items {
            guard values[item.name] == nil, let value = item.value else { throw SignalError("qr") }
            values[item.name] = value
        }
        guard let id = values["a"], let fp = values["fp"],
              let digest = try? Data(base64URL: fp, length: 32), digest.prefix(16).base64URL == id,
              let secret = values["t"], (22...64).contains(secret.utf8.count),
              secret.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) })
        else { throw SignalError("qr") }
        host = domain
        name = String((values["n"] ?? domain).prefix(64))
        fingerprint = fp
        token = secret
    }
}

enum Enrollment {
    static func hex(_ text: String, count: Int) throws -> Data {
        let chars = text.filter { !$0.isWhitespace && $0 != ":" }
        guard chars.count == count * 2, chars.allSatisfy({ $0.isHexDigit && $0.isASCII }) else {
            throw SignalError("pin")
        }
        var data = Data()
        var rest = chars[...]
        while !rest.isEmpty {
            guard let byte = UInt8(rest.prefix(2), radix: 16) else { throw SignalError("pin") }
            data.append(byte)
            rest = rest.dropFirst(2)
        }
        return data
    }

    static func manual(host: String, authority: Data, identity: String) async throws -> PC {
        let prefix = try hex(identity, count: 16)
        guard authority.count == 32, !host.isEmpty,
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) }),
              let url = URL(string: "https://\(host):47800/api/info"), url.host == host else { throw SignalError("pin") }
        let session = URLSession(configuration: .ephemeral, delegate: PinnedTLS(host: host, authority: authority),
                                 delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let info = try JSONSerialization.jsonObject(with: data) as? Message,
              let fp = info["fingerprint"] as? String, try Data(base64URL: fp, length: 32).prefix(16) == prefix,
              info["agentId"] as? String == prefix.base64URL else { throw SignalError("pin") }
        return PC(host: host, name: info["name"] as? String ?? host, fingerprint: fp, authority: authority)
    }
}

final class Nearby: NSObject, ObservableObject, NetServiceDelegate {
    @Published private(set) var computers: [PC] = []
    private var browser: NWBrowser?
    private var services: [NetService] = []

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_vision-pro._tcp", domain: "local."), using: .tcp)
        self.browser = browser
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            self.reset()
            for result in results {
                guard case let .service(name, type, domain, _) = result.endpoint else { continue }
                let service = NetService(domain: domain, type: type, name: name, port: -1)
                service.delegate = self
                self.services.append(service)
                service.resolve(withTimeout: 6)
            }
        }
        browser.start(queue: .main)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard services.contains(sender), sender.port == 47800, let name = sender.hostName else { return }
        let host = name.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard host.hasSuffix(".local"), let raw = sender.txtRecordData() else { return }
        let fields = NetService.dictionary(fromTXTRecord: raw)
        func value(_ key: String) -> String? {
            fields[key].flatMap { String(data: $0, encoding: .utf8) }
        }
        guard value("native") == "1", let id = value("id"), let fingerprint = value("fp"),
              let encoded = value("ca"), let authority = try? Data(base64URL: encoded, length: 32)
        else { return }
        let pc = PC(host: host, name: String((value("name") ?? host).prefix(48)),
                    fingerprint: fingerprint, authority: authority)
        guard pc.agentID == id, (try? pc.endpoint()) != nil,
              !computers.contains(where: { $0 == pc }) else { return }
        computers.append(pc)
    }

    private func reset() {
        services.forEach { $0.stop() }
        services.removeAll()
        computers.removeAll()
    }

    func stop() {
        browser?.cancel()
        browser = nil
        reset()
    }
}

struct QRScanner: UIViewControllerRepresentable {
    let result: (String?) -> Void

    func makeUIViewController(context: Context) -> Camera {
        let camera = Camera()
        camera.result = result
        return camera
    }

    func updateUIViewController(_ controller: Camera, context: Context) {}

    final class Camera: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var result: ((String?) -> Void)?
        private let capture = AVCaptureSession()
        private let queue = DispatchQueue(label: "vision.camera")
        private lazy var preview = AVCaptureVideoPreviewLayer(session: capture)

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            view.backgroundColor = .black
            Task {
                guard await AVCaptureDevice.requestAccess(for: .video),
                      let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device), capture.canAddInput(input)
                else { result?(nil); return }
                capture.addInput(input)
                let output = AVCaptureMetadataOutput()
                guard capture.canAddOutput(output) else { result?(nil); return }
                capture.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: .main)
                guard output.availableMetadataObjectTypes.contains(.qr) else { result?(nil); return }
                output.metadataObjectTypes = [.qr]
                preview.videoGravity = .resizeAspectFill
                preview.frame = view.bounds
                view.layer.addSublayer(preview)
                guard view.window != nil else { return }
                queue.async { [capture] in capture.startRunning() }
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview.frame = view.bounds
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            queue.async { [capture] in capture.stopRunning() }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard let code = objects.first as? AVMetadataMachineReadableCodeObject,
                  let raw = code.stringValue else { return }
            result?(raw)
            result = nil
        }
    }
}
