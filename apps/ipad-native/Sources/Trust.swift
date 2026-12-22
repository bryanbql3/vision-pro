import Foundation
import Security
import CryptoKit

struct PC: Codable, Equatable, Identifiable {
    let host, name, fingerprint: String
    let authority: Data
    var id: String { fingerprint }
    var agentID: String { (try? Data(base64URL: fingerprint, length: 32).prefix(16).base64URL) ?? "" }

    func endpoint() throws -> URL {
        guard authority.count == 32, !agentID.isEmpty, !host.isEmpty,
              host.utf8.count <= 253, host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) }),
              let url = URL(string: "wss://\(host):47800/ws"), url.host == host else {
            throw SignalError("pin")
        }
        return url
    }
}

enum Vault {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.zaalis.visionpro.native.v1",
         kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data else { throw SignalError("vault") }
        return bytes
    }

    private static func save(_ bytes: Data, _ account: String) throws {
        let request = query(account)
        let attributes: [String: Any] = [
            kSecValueData as String: bytes,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = request.merging(attributes) { _, value in value }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw SignalError("vault") }
        } else if status != errSecSuccess { throw SignalError("vault") }
    }

    static func computers() throws -> [PC] {
        guard let data = try read("computers") else { return [] }
        return try JSONDecoder().decode([PC].self, from: data)
    }

    static func remember(_ pc: PC) throws {
        let all = try computers().filter { $0.id != pc.id }
        try save(JSONEncoder().encode(all + [pc]), "computers")
    }

    /// Removes a PC and the key this iPad used with it.
    static func forget(_ pc: PC) throws {
        try save(JSONEncoder().encode(try computers().filter { $0.id != pc.id }), "computers")
        let status = SecItemDelete(query(pc.id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SignalError("vault") }
    }

    static func identity(for pc: PC, pairing: Bool) throws -> P256.Signing.PrivateKey {
        if let bytes = try read(pc.id) { return try P256.Signing.PrivateKey(rawRepresentation: bytes) }
        guard pairing else { throw SignalError("unknown_device") }
        let key = P256.Signing.PrivateKey()
        try save(key.rawRepresentation, pc.id)
        return key
    }

    static func rotate(_ key: P256.Signing.PrivateKey, for pc: PC) throws {
        try save(key.rawRepresentation, pc.id)
    }
}

final class PinnedTLS: NSObject, URLSessionTaskDelegate {
    /// Name the certificate must carry.
    private let host: String
    /// Address actually dialled: the PC itself, or the local end of the cable bridge.
    private let address: String
    private let port: Int
    private let authority: Data
    init(host: String, authority: Data, address: String? = nil, port: Int = 47800) {
        self.host = host
        self.authority = authority
        self.address = address ?? host
        self.port = port
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host.lowercased() == address.lowercased(), space.port == port,
              let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              chain.count >= 2, let ca = chain.last,
              Data(SHA256.hash(data: SecCertificateCopyData(ca) as Data)) == authority,
              SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString)) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [ca] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
