import Foundation

/// Keep read-only size queries off the actor that swaps and rolls back live files.
actor FileSizeService {
    static let shared = FileSizeService()

    struct Measurement {
        var bytes: Int64 = 0
        var childBytes: [String: Int64] = [:]

        static func display(_ bytes: Int64) -> String {
            ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }

    /// Count logical file bytes, including dotfiles and package contents, in one pass.
    func measure(at path: String, withChildSizes: Bool = false) throws -> Measurement {
        try Task.checkCancellation()
        let root = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey]
        let rootValues = try root.resourceValues(forKeys: keys)
        guard rootValues.isDirectory == true else {
            return Measurement(bytes: Int64(rootValues.fileSize ?? 0))
        }

        var failure: Error?
        guard let iterator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys),
            errorHandler: { _, error in failure = error; return false }
        ) else { throw CocoaError(.fileReadUnknown) }

        var result = Measurement()
        var child: String?
        while let url = iterator.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: keys)
            if withChildSizes && iterator.level == 1 {
                // The enumerator may resolve /var to /private/var. Keep the caller's path identity.
                child = values.isDirectory == true ? root.appendingPathComponent(url.lastPathComponent, isDirectory: true).path : nil
            }
            guard values.isDirectory != true else { continue }
            let bytes = Int64(values.fileSize ?? 0)
            result.bytes += bytes
            if let child { result.childBytes[child, default: 0] += bytes }
        }
        if let failure { throw failure }
        return result
    }
}
