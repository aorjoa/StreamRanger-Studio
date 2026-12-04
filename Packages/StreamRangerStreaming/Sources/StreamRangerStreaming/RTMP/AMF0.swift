import Foundation

public enum AMF0Value: Sendable, Equatable {
    case number(Double)
    case boolean(Bool)
    case string(String)
    case object([(String, AMF0Value)])
    case null
    case ecmaArray([(String, AMF0Value)])

    public static func == (lhs: AMF0Value, rhs: AMF0Value) -> Bool {
        switch (lhs, rhs) {
        case (.number(let a), .number(let b)): return a == b
        case (.boolean(let a), .boolean(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        case (.null, .null): return true
        case (.object(let a), .object(let b)):
            guard a.count == b.count else { return false }
            return zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        case (.ecmaArray(let a), .ecmaArray(let b)):
            guard a.count == b.count else { return false }
            return zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default:
            return false
        }
    }
}

public struct AMF0Encoder: Sendable {
    public init() {}

    public func encode(_ values: [AMF0Value]) -> Data {
        var data = Data()
        for value in values {
            append(value, to: &data)
        }
        return data
    }

    public func encode(_ value: AMF0Value) -> Data {
        var data = Data()
        append(value, to: &data)
        return data
    }

    private func append(_ value: AMF0Value, to data: inout Data) {
        switch value {
        case .number(let num):
            data.append(0x00)
            var bits = num.bitPattern.bigEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }

        case .boolean(let flag):
            data.append(0x01)
            data.append(flag ? 0x01 : 0x00)

        case .string(let str):
            let utf8 = Data(str.utf8)
            if utf8.count <= Int(UInt16.max) {
                data.append(0x02)
                var len = UInt16(utf8.count).bigEndian
                withUnsafeBytes(of: &len) { data.append(contentsOf: $0) }
                data.append(utf8)
            } else {
                data.append(0x0C)
                var len = UInt32(utf8.count).bigEndian
                withUnsafeBytes(of: &len) { data.append(contentsOf: $0) }
                data.append(utf8)
            }

        case .object(let pairs):
            data.append(0x03)
            for (key, val) in pairs {
                appendKey(key, to: &data)
                append(val, to: &data)
            }
            data.append(contentsOf: [0x00, 0x00, 0x09])

        case .null:
            data.append(0x05)

        case .ecmaArray(let pairs):
            data.append(0x08)
            var count = UInt32(pairs.count).bigEndian
            withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
            for (key, val) in pairs {
                appendKey(key, to: &data)
                append(val, to: &data)
            }
            data.append(contentsOf: [0x00, 0x00, 0x09])
        }
    }

    private func appendKey(_ key: String, to data: inout Data) {
        let utf8 = Data(key.utf8)
        var len = UInt16(utf8.count).bigEndian
        withUnsafeBytes(of: &len) { data.append(contentsOf: $0) }
        data.append(utf8)
    }
}

public struct AMF0Decoder: Sendable {
    public init() {}

    public func decodeAll(_ data: Data) -> [AMF0Value] {
        var offset = 0
        var results: [AMF0Value] = []
        while offset < data.count {
            guard let val = decodeValue(data, offset: &offset) else { break }
            results.append(val)
        }
        return results
    }

    private func decodeValue(_ data: Data, offset: inout Int) -> AMF0Value? {
        guard offset < data.count else { return nil }
        let marker = data[offset]
        offset += 1

        switch marker {
        case 0x00:
            guard offset + 8 <= data.count else { return nil }
            var bits: UInt64 = 0
            for i in 0..<8 {
                bits = (bits << 8) | UInt64(data[offset + i])
            }
            offset += 8
            return .number(Double(bitPattern: bits))

        case 0x01:
            guard offset + 1 <= data.count else { return nil }
            let val = data[offset] != 0
            offset += 1
            return .boolean(val)

        case 0x02:
            guard let str = decodeShortString(data, offset: &offset) else { return nil }
            return .string(str)

        case 0x03:
            var pairs: [(String, AMF0Value)] = []
            while offset + 3 <= data.count {
                if data[offset] == 0x00 && data[offset + 1] == 0x00 && data[offset + 2] == 0x09 {
                    offset += 3
                    break
                }
                guard let key = decodeShortString(data, offset: &offset),
                      let val = decodeValue(data, offset: &offset) else {
                    break
                }
                pairs.append((key, val))
            }
            return .object(pairs)

        case 0x05, 0x06:
            return .null

        case 0x08:
            guard offset + 4 <= data.count else { return nil }
            offset += 4
            var pairs: [(String, AMF0Value)] = []
            while offset + 3 <= data.count {
                if data[offset] == 0x00 && data[offset + 1] == 0x00 && data[offset + 2] == 0x09 {
                    offset += 3
                    break
                }
                guard let key = decodeShortString(data, offset: &offset),
                      let val = decodeValue(data, offset: &offset) else {
                    break
                }
                pairs.append((key, val))
            }
            return .ecmaArray(pairs)

        default:
            return nil
        }
    }

    private func decodeShortString(_ data: Data, offset: inout Int) -> String? {
        guard offset + 2 <= data.count else { return nil }
        let len = (Int(data[offset]) << 8) | Int(data[offset + 1])
        offset += 2
        guard offset + len <= data.count else { return nil }
        let slice = data[offset..<(offset + len)]
        offset += len
        return String(data: slice, encoding: .utf8) ?? ""
    }
}
