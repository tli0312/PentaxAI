import Foundation

/// Reads a .safetensors file, the format Hugging Face models are published
/// in: an 8-byte header length, a JSON header naming each tensor's type,
/// shape and place, then the raw numbers. Only reads; never runs code from
/// the file, unlike the older pickle format.
public struct SafeTensors: Sendable {
    public enum Problem: Error, Equatable, CustomStringConvertible {
        case tooShort
        case badHeader(String)
        case missing(String)
        case unsupported(name: String, type: String)
        case wrongShape(name: String, expected: [Int], found: [Int])

        public var description: String {
            switch self {
            case .tooShort: return "the model file is too short"
            case .badHeader(let why): return "the model file's header couldn't be read (\(why))"
            case .missing(let name): return "the model file has no \(name)"
            case .unsupported(let name, let type): return "\(name) is stored as \(type), which isn't supported"
            case .wrongShape(let name, let expected, let found):
                return "\(name) has the shape \(found), not \(expected)"
            }
        }
    }

    public struct Entry: Sendable, Equatable {
        public var type: String
        public var shape: [Int]
        /// Byte range within the data that follows the header.
        public var range: Range<Int>
    }

    public let entries: [String: Entry]
    private let data: Data
    private let dataStart: Int

    /// Opens a file. It is mapped, not read, so a large model costs little
    /// until its numbers are used.
    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped))
    }

    public init(data: Data) throws {
        guard data.count >= 8 else { throw Problem.tooShort }
        var length: UInt64 = 0
        for i in 0..<8 {
            length |= UInt64(data[data.startIndex + i]) << (8 * UInt64(i))
        }
        guard length > 1, length <= UInt64(data.count - 8), length < 100_000_000 else {
            throw Problem.badHeader("its length is \(length)")
        }
        let headerStart = data.startIndex + 8
        let header = data[headerStart..<(headerStart + Int(length))]
        let json: [String: Any]
        do {
            guard let object = try JSONSerialization.jsonObject(with: header) as? [String: Any] else {
                throw Problem.badHeader("it isn't a JSON object")
            }
            json = object
        } catch let problem as Problem {
            throw problem
        } catch {
            throw Problem.badHeader("it isn't JSON")
        }
        let start = 8 + Int(length)
        let available = data.count - start
        var entries: [String: Entry] = [:]
        for (name, value) in json where name != "__metadata__" {
            guard let info = value as? [String: Any],
                  let type = info["dtype"] as? String,
                  let shape = (info["shape"] as? [NSNumber])?.map(\.intValue),
                  let offsets = (info["data_offsets"] as? [NSNumber])?.map(\.intValue),
                  offsets.count == 2, offsets[0] >= 0, offsets[0] <= offsets[1], offsets[1] <= available,
                  shape.allSatisfy({ $0 >= 0 }) else {
                throw Problem.badHeader("\(name) is described wrongly")
            }
            let count = shape.reduce(1, *)
            if let size = Self.byteSize(of: type), count * size != offsets[1] - offsets[0] {
                throw Problem.badHeader("\(name)'s size doesn't match its shape")
            }
            entries[name] = Entry(type: type, shape: shape, range: offsets[0]..<offsets[1])
        }
        self.entries = entries
        self.data = data
        dataStart = start
    }

    static func byteSize(of type: String) -> Int? {
        switch type {
        case "F64", "I64", "U64": return 8
        case "F32", "I32", "U32": return 4
        case "F16", "BF16", "I16", "U16": return 2
        case "I8", "U8", "BOOL": return 1
        default: return nil
        }
    }

    public func has(_ name: String) -> Bool { entries[name] != nil }

    /// A tensor's numbers as 32-bit floats, row after row. `shape`, when
    /// given, must match.
    public func floats(_ name: String, shape expected: [Int]? = nil) throws -> [Float] {
        guard let entry = entries[name] else { throw Problem.missing(name) }
        if let expected, expected != entry.shape {
            throw Problem.wrongShape(name: name, expected: expected, found: entry.shape)
        }
        let count = entry.shape.reduce(1, *)
        let base = data.startIndex + dataStart
        let bytes = data[(base + entry.range.lowerBound)..<(base + entry.range.upperBound)]
        var out = [Float](repeating: 0, count: count)
        switch entry.type {
        case "F32":
            // Stored little-endian, as every Mac is.
            _ = out.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
        case "F16":
            let halves = Self.uint16s(bytes, count: count)
            for i in 0..<count { out[i] = Self.float(half: halves[i]) }
        case "BF16":
            let halves = Self.uint16s(bytes, count: count)
            for i in 0..<count { out[i] = Float(bitPattern: UInt32(halves[i]) << 16) }
        default:
            throw Problem.unsupported(name: name, type: entry.type)
        }
        return out
    }

    private static func uint16s(_ bytes: Data, count: Int) -> [UInt16] {
        var out = [UInt16](repeating: 0, count: count)
        _ = out.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
        return out
    }

    /// IEEE half precision to single, written out so it builds for every Mac.
    static func float(half: UInt16) -> Float {
        let sign = UInt32(half & 0x8000) << 16
        let exponent = Int(half >> 10) & 0x1F
        var mantissa = UInt32(half & 0x03FF)
        switch exponent {
        case 0:
            guard mantissa != 0 else { return Float(bitPattern: sign) }
            // Subnormal: shift until the hidden bit appears.
            var e = -1
            repeat {
                e += 1
                mantissa <<= 1
            } while mantissa & 0x0400 == 0
            let bits = sign | UInt32(127 - 15 - e) << 23 | (mantissa & 0x03FF) << 13
            return Float(bitPattern: bits)
        case 0x1F:
            return Float(bitPattern: sign | 0x7F80_0000 | mantissa << 13)
        default:
            return Float(bitPattern: sign | UInt32(exponent - 15 + 127) << 23 | mantissa << 13)
        }
    }
}
