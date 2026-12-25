import Foundation

/// The rules of the run sheet: what the operator pasted, as names for the marks, and where it
/// stands. It never reaches a camera.
public enum RunSheet {
    /// A list is a list, not a book pasted by mistake.
    static let most = 200
    static let longest = 120

    /// One name per line that says something, in order, without the number or the bullet that a
    /// list from a message brings («3. », «4) », «- »). A name that begins with a number keeps it.
    public static func names(_ text: String) -> [String] {
        let lines = text.split(whereSeparator: \.isNewline).lazy
            .map { name(String($0)) }.filter { !$0.isEmpty }
        return Array(lines.prefix(most))
    }

    /// One name on one line, without the spaces around it.
    public static func clean(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return String(line.trimmingCharacters(in: .whitespaces).prefix(longest))
    }

    private static func name(_ line: String) -> String {
        let text = clean(line)
        var rest = text[...]
        let digits = rest.prefix { ("0"..."9").contains($0) }
        if (1...3).contains(digits.count) {
            rest = rest.dropFirst(digits.count).drop { $0 == " " }
        }
        // The sign, and then a space: «18:30 Ana», «10.000 maniacs» and «7 rings» are whole names.
        let signs = rest.prefix { digits.isEmpty ? "-–—•·*".contains($0) : ".):ºª-–—".contains($0) }
        guard !signs.isEmpty else { return text }
        let after = rest.dropFirst(signs.count)
        guard after.isEmpty || after.first?.isWhitespace == true else { return text }
        return after.trimmingCharacters(in: .whitespaces)
    }

    /// Where a corrected sheet goes on, when `next` was the place in the one before: the names
    /// already used stay used, wherever the next one is now. Another list begins at its first name.
    public static func place(of next: Int, in old: [String], now names: [String]) -> Int {
        guard next > 0, next <= old.count else { return 0 }
        if names.count >= next, names[..<next] == old[..<next] { return next }
        guard old.indices.contains(next) else { return 0 }
        return names.firstIndex(of: old[next]) ?? 0
    }

    /// The sheet as this phone keeps it between sessions.
    public struct Kept: Hashable, Sendable, Codable {
        public var names: [String]
        public var next: Int
        /// When it last changed.
        public var at: Date

        public init(names: [String], next: Int, at: Date) {
            self.names = names
            self.next = next
            self.at = at
        }

        /// It may still be of use: pasted days before the show, but over the morning after it.
        public func isCurrent(at now: Date) -> Bool {
            now.timeIntervalSince(at) < (next > 0 ? 12 * 3600 : 7 * 24 * 3600)
        }
    }
}
