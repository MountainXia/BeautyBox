import Foundation

/// Owns only app-created temporary transfer folders, never user-selected destinations.
public struct TemporaryTransferFiles: Sendable {
    private let root: URL
    private var manager: FileManager { .default }

    public init(in temporaryDirectory: URL) {
        root = temporaryDirectory.appendingPathComponent("BeautyBoxTransfers", isDirectory: true)
    }

    public func createFileURL(named name: String) throws -> URL {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            throw BackupError.unsafePath
        }
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        try verifyRoot()
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder.appendingPathComponent(name)
    }

    public func discardFile(at url: URL) throws {
        let folder = url.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().path == root.path,
              UUID(uuidString: folder.lastPathComponent) != nil else { return }
        try verifyRoot()
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        if values.isDirectory == true, values.isSymbolicLink == false {
            try manager.removeItem(at: folder)
        }
    }

    /// Run at app startup before any document picker or share sheet is active.
    public func discardAbandonedFiles() throws {
        guard manager.fileExists(atPath: root.path) else { return }
        try verifyRoot()
        let folders = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
            let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values.isDirectory == true, values.isSymbolicLink == false {
                try manager.removeItem(at: folder)
            }
        }
    }

    private func verifyRoot() throws {
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else { throw BackupError.unsafePath }
    }
}
