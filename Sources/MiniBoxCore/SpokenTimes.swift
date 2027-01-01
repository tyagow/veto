import Foundation

/// When the voice reaches each place of the text. The letters alone guess it up to 1.2 s late, because a pause and a
/// number take longer than they look. The times travel inside the MP3 (an ID3 note with numbers only, never the words),
/// so a saved audio keeps them.
public struct SpokenTimes: Equatable, Sendable {
    /// UTF-16 place in the text and the second when it is said, both growing.
    public let marks: [(offset: Int, second: Double)]

    public static func == (a: Self, b: Self) -> Bool { a.marks.elementsEqual(b.marks) { $0 == $1 } }

    public init(marks: [(offset: Int, second: Double)]) {
        var kept: [(offset: Int, second: Double)] = []
        for mark in marks where mark.offset >= 0 && mark.second >= 0 && mark.second.isFinite {
            if let last = kept.last, mark.offset <= last.offset || mark.second <= last.second { continue }
            kept.append(mark)
        }
        self.marks = kept
    }

    /// From the subtitles of edge-tts (SRT or VTT).
    public init(subtitles: String, text: String) {
        var marks: [(offset: Int, second: Double)] = [], from = text.startIndex
        for block in subtitles.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n")
            guard let clock = lines.firstIndex(where: { $0.contains("-->") }), let second = Self.seconds(lines[clock]) else { continue }
            let words = lines[(clock + 1)...].joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !words.isEmpty, let found = text.range(of: words, range: from..<text.endIndex) else { continue }
            marks.append((found.lowerBound.utf16Offset(in: text), second))
            from = found.upperBound
        }
        self.init(marks: marks)
    }

    private static func seconds(_ line: String) -> Double? {
        let parts = line.components(separatedBy: "-->")[0].trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    /// The place in the text that is said at `second`.
    public func offset(at second: Double, length: Int, duration: Double) -> Int {
        let (a, b) = around(length: length, duration: duration) { $0.second <= second }
        guard b.second > a.second else { return a.offset }
        return a.offset + Int((Double(b.offset - a.offset) * min(1, max(0, (second - a.second) / (b.second - a.second)))).rounded(.down))
    }

    /// The second when the place `offset` of the text is said.
    public func second(at offset: Int, length: Int, duration: Double) -> Double {
        let (a, b) = around(length: length, duration: duration) { $0.offset <= offset }
        guard b.offset > a.offset else { return a.second }
        return a.second + (b.second - a.second) * min(1, max(0, Double(offset - a.offset) / Double(b.offset - a.offset)))
    }

    private func around(length: Int, duration: Double, _ before: ((offset: Int, second: Double)) -> Bool) -> ((offset: Int, second: Double), (offset: Int, second: Double)) {
        let inside = marks.filter { $0.offset < length && $0.second < duration }
        let next = inside.firstIndex { !before($0) } ?? inside.count
        return (next > 0 ? inside[next - 1] : (0, 0), next < inside.count ? inside[next] : (length, duration))
    }

    // MARK: Inside the MP3

    private static let name = "minibox.times"

    /// The same audio with the times in front of it.
    public func written(into audio: Data) -> Data {
        guard !marks.isEmpty, !audio.starts(with: Data("ID3".utf8)) else { return audio }
        let note = Data([0]) + Data(Self.name.utf8) + Data([0])
            + Data(marks.map { "\($0.offset):\(Int(($0.second * 1000).rounded()))" }.joined(separator: " ").utf8)
        let frame = Data("TXXX".utf8) + Self.bytes(note.count, bits: 8) + Data([0, 0]) + note
        return Data("ID3".utf8) + Data([3, 0, 0]) + Self.bytes(frame.count, bits: 7) + frame + audio
    }

    public init?(audio: Data) {
        let head = [UInt8](audio.prefix(20))
        guard head.count == 20, head.starts(with: Array("ID3".utf8)), head[3] == 3, Array(head[10..<14]) == Array("TXXX".utf8) else { return nil }
        let size = head[14..<18].reduce(0) { $0 << 8 | Int($1) }
        let note = audio.dropFirst(20).prefix(size), start = Data([0]) + Data(Self.name.utf8) + Data([0])
        guard note.count == size, note.starts(with: start), let words = String(data: note.dropFirst(start.count), encoding: .utf8) else { return nil }
        self.init(marks: words.split(separator: " ").compactMap { pair in
            let two = pair.split(separator: ":").compactMap { Int($0) }
            return two.count == 2 ? (two[0], Double(two[1]) / 1000) : nil
        })
        if marks.isEmpty { return nil }
    }

    private static func bytes(_ value: Int, bits: Int) -> Data {
        Data((0..<4).reversed().map { UInt8((value >> ($0 * bits)) & ((1 << bits) - 1)) })
    }
}
