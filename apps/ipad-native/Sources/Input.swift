import Foundation

private extension Data {
    mutating func u16(_ n: UInt16) {
        Swift.withUnsafeBytes(of: n.littleEndian) { append(contentsOf: $0) }
    }

    mutating func real(_ value: CGFloat, min lo: CGFloat = 0, max hi: CGFloat = 1) {
        let n = Float(value.isFinite ? Swift.max(lo, Swift.min(value, hi)) : 0)
        Swift.withUnsafeBytes(of: n.bitPattern.littleEndian) { append(contentsOf: $0) }
    }

    mutating func point(_ p: CGPoint?) {
        if let p { real(p.x); real(p.y) }
        else { append(contentsOf: [0, 0, 192, 127, 0, 0, 192, 127]) }
    }
}

struct Contact {
    let id, phase: UInt8
    let point: CGPoint
    let pressure: CGFloat
}

struct InputEncoder {
    private var sequence: UInt16 = 0

    private mutating func header(_ kind: UInt8, _ flags: UInt8 = 0) -> Data {
        var bytes = Data([kind, flags])
        bytes.u16(sequence)
        sequence &+= 1
        return bytes
    }

    mutating func move(_ p: CGPoint, relative: Bool = false) -> Data {
        var bytes = header(relative ? 2 : 1)
        bytes.real(p.x, min: relative ? -1 : 0)
        bytes.real(p.y, min: relative ? -1 : 0)
        return bytes
    }

    mutating func button(_ id: UInt8, down: Bool, at p: CGPoint?) -> Data {
        var bytes = header(3)
        bytes.append(contentsOf: [id, down ? 1 : 0, 0, 0])
        bytes.point(p)
        return bytes
    }

    mutating func wheel(_ delta: CGPoint, at p: CGPoint?, precise: Bool = true) -> Data {
        var bytes = header(4, precise ? 1 : 0)
        bytes.real(delta.x, min: -12000, max: 12000)
        bytes.real(delta.y, min: -12000, max: 12000)
        bytes.point(p)
        return bytes
    }

    mutating func key(_ vk: UInt16, down: Bool) -> Data {
        var bytes = header(5)
        bytes.u16(vk)
        bytes.append(contentsOf: [down ? 1 : 0, 0])
        return bytes
    }

    mutating func text(_ text: String) -> [Data] {
        let units = Array(text.utf16)
        var chunks = [Data]()
        for offset in stride(from: 0, to: units.count, by: 256) {
            let part = units[offset...].prefix(256)
            var bytes = header(6)
            bytes.u16(UInt16(part.count))
            for unit in part { bytes.u16(unit) }
            chunks.append(bytes)
        }
        return chunks
    }

    mutating func pen(_ phase: UInt8, at p: CGPoint, pressure: CGFloat, tilt: CGPoint,
                      twist: CGFloat = 0, buttons: UInt8 = 0) -> Data {
        func angle(_ degrees: CGFloat) -> UInt8 {
            UInt8(bitPattern: Int8(floor(max(-90, min(90, degrees.isFinite ? degrees : 0)) + 0.5)))
        }
        var bytes = header(7)
        bytes.append(contentsOf: [phase, buttons & 3, angle(tilt.x), angle(tilt.y)])
        bytes.point(p)
        bytes.real(pressure)
        let rotation = twist.isFinite ? twist.truncatingRemainder(dividingBy: 360) : 0
        bytes.u16(UInt16((rotation < 0 ? rotation + 360 : rotation).rounded()))
        bytes.u16(0)
        return bytes
    }

    mutating func touch(_ contacts: [Contact]) -> Data {
        let list = contacts.prefix(10)
        var bytes = header(8)
        bytes.append(contentsOf: [UInt8(list.count), 0, 0, 0])
        for item in list {
            bytes.append(contentsOf: [item.id, item.phase, 0, 0])
            bytes.point(item.point)
            bytes.real(item.pressure)
        }
        return bytes
    }

    mutating func combo(_ keys: [UInt16]) -> Data {
        let list = keys.prefix(6)
        var bytes = header(9)
        bytes.append(contentsOf: [UInt8(list.count), 0])
        for key in list { bytes.u16(key) }
        return bytes
    }

    mutating func release() -> Data { header(10) }

    static func cursor(_ bytes: Data) -> (point: CGPoint, shape: UInt32, visible: Bool)? {
        guard bytes.count == 20, bytes.first == 64 else { return nil }
        func word(_ index: Int) -> UInt32 {
            bytes.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: index, as: UInt32.self)) }
        }
        let x = Float(bitPattern: word(4)), y = Float(bitPattern: word(8))
        guard x.isFinite, y.isFinite else { return nil }
        return (CGPoint(x: CGFloat(x), y: CGFloat(y)), word(12), bytes[bytes.startIndex + 16] == 1)
    }
}
