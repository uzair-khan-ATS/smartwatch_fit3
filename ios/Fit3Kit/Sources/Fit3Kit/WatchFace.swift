// Service 6: watch faces. Lists the faces installed on the band, reads and changes the current one,
// and removes one. Installing a new face file needs the band's Bluetooth Classic file channel,
// which iOS does not give apps, so it is not here.
// Message layouts follow Fit3-App (github.com/yuriyurin/Fit3-App, GPL-3.0), Fit3SapCodec.kt.
import Foundation

public enum BandFace {
    public struct Face: Equatable, Hashable, Identifiable {
        /// Face number. Up to five digits when the band names it `wf_name-NNNNN`.
        public let id: Int
        /// Style (colour variant) of the face, 0...9.
        public let style: Int
        public let name: String?
        public let current: Bool

        public init(id: Int, style: Int, name: String?, current: Bool) {
            self.id = id
            self.style = style
            self.name = name
            self.current = current
        }

        public var key: String { "\(id).\(style)" }
        /// The protocol carries one byte for the face number.
        public var wireId: Int { id & 0xFF }
        /// Faces numbered above 255 can only be chosen on the band itself.
        public var selectable: Bool { (1...255).contains(id) }
        /// A readable name: the band's own name unless it is the generated `wf_name-NNNNN`.
        public var title: String {
            if let name, !name.hasPrefix("wf_name-") { return name }
            return "Face \(id)"
        }
    }

    public struct List: Equatable {
        public let maximum: Int
        public let faces: [Face]
        public var current: Face? { faces.first { $0.current } }
    }

    // Header byte: bit 7 format, bit 6 type (1 = response), bits 0-5 message id.
    static func responseId(_ m: [UInt8]) -> Int? {
        guard let first = m.first, first & 0x40 != 0 else { return nil }
        return Int(first & 0x3F)
    }

    // MARK: Requests

    /// Every installed face with its name, style and which one is current (message 0).
    public static let listRequest: [UInt8] = [0x00]
    /// Only the current face (message 2).
    public static let currentRequest: [UInt8] = [0x02]

    /// Makes an installed face the current one (message 3: WF_ID 4, WF_SAMPLER_ID 29).
    public static func selectRequest(_ face: Face) -> [UInt8]? {
        guard face.selectable, (0...9).contains(face.style) else { return nil }
        return [0x03, 4, UInt8(face.id), 29, UInt8(face.style)]
    }

    /// Removes an installed face (message 5). Never send it for the current face.
    public static func deleteRequest(_ face: Face) -> [UInt8]? {
        guard face.selectable, !face.current, (0...9).contains(face.style) else { return nil }
        return [0x05, 4, UInt8(face.id), 29, UInt8(face.style)]
    }

    // MARK: Responses

    /// The answer to `listRequest`, or nil if the message is something else or does not parse.
    public static func parseList(_ m: [UInt8]) -> List? {
        guard responseId(m) == 0, m.count >= 9, m[1] == 0, m[3] == 1, m[5] == 2, m[7] == 3,
              m[6] == m[8] else { return nil }
        let maximum = Int(m[4])
        let count = Int(m[8])
        guard maximum > 0, count <= maximum, let faces = parseEntries(m, from: 9, count: count) else { return nil }
        if !faces.isEmpty {
            let current = faces.filter { $0.current }
            guard current.count == 1, current[0].wireId == Int(m[2]) else { return nil }
        }
        return List(maximum: maximum, faces: faces)
    }

    /// The answer to `currentRequest`: (face number low byte, style).
    public static func parseCurrent(_ m: [UInt8]) -> (wireId: Int, style: Int)? {
        guard responseId(m) == 2 else { return nil }
        return idAndStyle(m)
    }

    /// The band's confirmation of `selectRequest`: (face number low byte, style).
    public static func parseSelected(_ m: [UInt8]) -> (wireId: Int, style: Int)? {
        guard responseId(m) == 3 else { return nil }
        return idAndStyle(m)
    }

    /// The band's answer to `deleteRequest`.
    public static func parseDeleted(_ m: [UInt8]) -> (wireId: Int, style: Int, success: Bool)? {
        guard responseId(m) == 5, m.count == 7, m[1] == 4, m[3] == 29, m[5] == 26, m[6] <= 1 else { return nil }
        return (Int(m[2]), Int(m[4]), m[6] == 1)
    }

    /// `[header, 4, id, 29, style]` in either order of the two fields.
    static func idAndStyle(_ m: [UInt8]) -> (wireId: Int, style: Int)? {
        guard m.count == 5 else { return nil }
        var id: Int?
        var style: Int?
        for i in stride(from: 1, to: 5, by: 2) {
            switch m[i] {
            case 4 where id == nil: id = Int(m[i + 1])
            case 29 where style == nil: style = Int(m[i + 1])
            default: return nil
            }
        }
        guard let id, let style else { return nil }
        return (id, style)
    }

    /// Entries are `24, field count, (field, value)...`. Fields 5, 6, 7, 17 and 19 carry a length and
    /// that many bytes; the others carry one byte. An unknown field fails the whole list rather than
    /// guessing its width.
    static func parseEntries(_ m: [UInt8], from start: Int, count: Int) -> [Face]? {
        guard count <= 100 else { return nil }
        var o = start
        var faces: [Face] = []
        for _ in 0..<count {
            guard o + 2 <= m.count, m[o] == 24 else { return nil }
            let fields = Int(m[o + 1])
            o += 2
            guard (1...32).contains(fields) else { return nil }
            var seen = Set<UInt8>()
            var id: Int?
            var style: Int?
            var name: String?
            var current = false
            for _ in 0..<fields {
                guard o + 2 <= m.count else { return nil }
                let field = m[o]
                let value = Int(m[o + 1])
                o += 2
                guard seen.insert(field).inserted else { return nil }
                switch field {
                case 5, 6, 7, 17, 19:
                    guard o + value <= m.count else { return nil }
                    if field == 6 {
                        let text = String(decoding: m[o..<(o + value)], as: UTF8.self)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespaces))
                        name = text.isEmpty ? nil : text
                    }
                    o += value
                case 4:
                    id = value
                case 8, 29:   // the list uses STYLE_ID 8, the other messages WF_SAMPLER_ID 29
                    if let style, style != value { return nil }
                    style = value
                case 11:
                    guard value <= 1 else { return nil }
                    current = value == 1
                case 9, 10, 12, 13, 14, 15, 16, 18, 30:
                    break
                default:
                    return nil
                }
            }
            guard let wireId = id, let style else { return nil }
            // The generated name keeps all five digits of the face number; the id field only its
            // low byte. When both are there they must agree.
            var number = wireId
            if let name, name.hasPrefix("wf_name-"), let n = Int(name.dropFirst(8)), name.count == 13 {
                guard (1...99_999).contains(n), n & 0xFF == wireId else { return nil }
                number = n
            }
            faces.append(Face(id: number, style: style, name: name, current: current))
        }
        guard o == m.count, Set(faces.map(\.key)).count == count,
              faces.filter({ $0.current }).count <= 1 else { return nil }
        return faces
    }
}
