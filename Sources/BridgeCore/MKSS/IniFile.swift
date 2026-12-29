import Foundation

/// Minimal editing of Windows `.ini` text that keeps every other line as it was.
enum IniFile {
    /// Returns `text` with `key=value` set in `[section]`. Section and key
    /// names match case-insensitively, as Windows does. A missing section is
    /// added at the end; a missing key is added at the end of its section.
    static func setting(_ key: String, to value: String, in section: String, of text: String) -> String {
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        var lines = text.components(separatedBy: newline)
        if lines.last == "" { lines.removeLast() }

        let entry = "\(key)=\(value)"
        guard let start = lines.firstIndex(where: { sectionName($0)?.caseInsensitiveCompare(section) == .orderedSame }) else {
            if let last = lines.last, !last.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("") }
            lines += ["[\(section)]", entry]
            return lines.joined(separator: newline) + newline
        }
        var end = lines.count
        for i in (start + 1)..<lines.count where sectionName(lines[i]) != nil { end = i; break }
        if let i = (start + 1..<end).first(where: { keyName(lines[$0])?.caseInsensitiveCompare(key) == .orderedSame }) {
            lines[i] = entry
        } else {
            // After the section's last non-blank line, so blank separators stay put.
            var insert = end
            while insert > start + 1, lines[insert - 1].trimmingCharacters(in: .whitespaces).isEmpty { insert -= 1 }
            lines.insert(entry, at: insert)
        }
        return lines.joined(separator: newline) + newline
    }

    private static func sectionName(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("["), let end = t.firstIndex(of: "]") else { return nil }
        return String(t[t.index(after: t.startIndex)..<end])
    }

    private static func keyName(_ line: String) -> String? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        return line[..<eq].trimmingCharacters(in: .whitespaces)
    }

    /// The value of `key` in `[section]`, or nil if it is not there.
    static func value(of key: String, in section: String, of text: String) -> String? {
        var inSection = false
        for line in text.components(separatedBy: .newlines) {
            if let name = sectionName(line) {
                inSection = name.caseInsensitiveCompare(section) == .orderedSame
            } else if inSection, keyName(line)?.caseInsensitiveCompare(key) == .orderedSame,
                      let eq = line.firstIndex(of: "=") {
                return String(line[line.index(after: eq)...])
            }
        }
        return nil
    }

    /// Whether `text` has a `[section]` header.
    static func hasSection(_ section: String, in text: String) -> Bool {
        text.components(separatedBy: .newlines)
            .contains { sectionName($0)?.caseInsensitiveCompare(section) == .orderedSame }
    }

    /// Returns `text` without `key` in `[section]`. With `dropEmptySection`, a
    /// section left with nothing in it goes too.
    static func removing(_ key: String, in section: String, of text: String, dropEmptySection: Bool) -> String {
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        var lines = text.components(separatedBy: newline)
        guard let start = lines.firstIndex(where: { sectionName($0)?.caseInsensitiveCompare(section) == .orderedSame })
        else { return text }
        func sectionEnd() -> Int {
            lines[(start + 1)...].firstIndex { sectionName($0) != nil } ?? lines.count
        }
        for i in (start + 1..<sectionEnd()).reversed()
        where keyName(lines[i])?.caseInsensitiveCompare(key) == .orderedSame {
            lines.remove(at: i)
        }
        let end = sectionEnd()
        if dropEmptySection,
           lines[(start + 1)..<end].allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            lines.removeSubrange(start..<end)
            // The blank line that separated the section from the one above it.
            if end >= lines.count, lines.last?.isEmpty == true, lines.dropLast().last?.isEmpty == true { lines.removeLast() }
            if start == lines.count, lines.last != "" { lines.append("") }
        }
        return lines.joined(separator: newline)
    }

    /// Reads a settings file so that every byte survives being written back.
    /// A missing file reads as empty. A UTF-16 file is refused, because
    /// editing it as single bytes would destroy it.
    static func read(_ url: URL, fileManager: FileManager = .default) throws -> String {
        guard fileManager.fileExists(atPath: url.path) else { return "" }
        let data = try Data(contentsOf: url)
        if MKSS.hasUTF16BOM(data) { throw MKSS.MKSSError.utf16Unsupported(url) }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    static func write(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .isoLatin1)
    }
}
