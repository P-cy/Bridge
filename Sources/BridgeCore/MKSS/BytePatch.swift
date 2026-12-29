import Foundation

/// A small change to a game executable at a fixed file offset.
///
/// It is applied only when the bytes there are exactly the expected original
/// (or already the patched result), so a game update that moves the code is
/// left alone instead of being corrupted.
public struct BytePatch: Equatable {
    public let offset: Int
    /// The bytes expected at `offset` before patching. Longer than
    /// `replacement` so a match also checks the surrounding instructions.
    public let original: [UInt8]
    /// Written over the start of `original`.
    public let replacement: [UInt8]

    public enum State: Equatable { case original, patched, unknown }

    public func state(in data: Data) -> State {
        guard offset >= 0, offset + original.count <= data.count else { return .unknown }
        let here = Array(data[data.startIndex + offset ..< data.startIndex + offset + original.count])
        if here == original { return .original }
        if here == replacement + original.dropFirst(replacement.count) { return .patched }
        return .unknown
    }

    func apply(to data: inout Data) {
        let start = data.startIndex + offset
        data.replaceSubrange(start ..< start + replacement.count, with: replacement)
    }
}

extension BytePatch {
    public enum PatchError: Error, CustomStringConvertible {
        case unexpectedBytes(file: String, offsets: [Int])

        public var description: String {
            switch self {
            case .unexpectedBytes(let file, let offsets):
                let list = offsets.map { String(format: "0x%x", $0) }.joined(separator: ", ")
                return "\(file) does not contain the expected code at \(list). "
                    + "This game version is not supported yet; nothing was changed."
            }
        }
    }

    /// Applies all `patches` to `file`, or none of them.
    ///
    /// The first time the file is changed its original is kept as
    /// `<name>.bridge-original`. Returns how many patches were newly applied.
    @discardableResult
    public static func apply(_ patches: [BytePatch], to file: URL, fileManager: FileManager = .default) throws -> Int {
        var data = try Data(contentsOf: file)
        let states = patches.map { $0.state(in: data) }
        let bad = zip(patches, states).filter { $0.1 == .unknown }.map { $0.0.offset }
        guard bad.isEmpty else { throw PatchError.unexpectedBytes(file: file.lastPathComponent, offsets: bad) }
        let pending = zip(patches, states).filter { $0.1 == .original }.map { $0.0 }
        guard !pending.isEmpty else { return 0 }

        // Only a fully unpatched file is a true original. It replaces any older
        // backup, which may come from a previous game version.
        let backup = file.appendingPathExtension("bridge-original")
        if pending.count == patches.count {
            if fileManager.fileExists(atPath: backup.path) { try fileManager.removeItem(at: backup) }
            try fileManager.copyItem(at: file, to: backup)
        }
        for patch in pending { patch.apply(to: &data) }
        try data.write(to: file, options: .atomic)
        return pending.count
    }
}
