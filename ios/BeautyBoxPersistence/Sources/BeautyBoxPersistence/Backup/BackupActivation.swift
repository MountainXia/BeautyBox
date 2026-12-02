import Foundation
import GRDB

public struct StagedBackup: Sendable {
    public let generation: String
    public let manifest: BackupManifest
}

/// Stores pointers beside the datasets. Switching one pointer never overwrites the previous dataset.
public struct BackupActivation: Sendable {
    private struct Selection: Codable {
        var active: String
        var previous: String?
    }

    public let root: URL
    private static let base = "base"

    public init(root: URL) { self.root = root }

    private var versions: URL { root.appendingPathComponent("Datasets", isDirectory: true) }
    private var stateURL: URL { root.appendingPathComponent("dataset-selection.json") }
    private var pendingURL: URL { root.appendingPathComponent("pending-restore.json") }

    public func prepare(_ archive: URL, migrations: [SQLMigrationStep]) throws -> StagedBackup {
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        let manifest = try BackupService.prepareRestore(from: archive, to: dataset(id), migrations: migrations)
        return StagedBackup(generation: id, manifest: manifest)
    }

    public func schedule(_ backup: StagedBackup) throws {
        try writePending(backup.generation)
    }

    public func discard(_ backup: StagedBackup) throws {
        let current = try selection()
        guard current.active != backup.generation, current.previous != backup.generation,
              try pendingGeneration() != backup.generation else { return }
        try FileManager.default.removeItem(at: dataset(backup.generation))
    }

    public func hasSafetyPoint() throws -> Bool { try selection().previous != nil }

    public func scheduleSafetyPoint() throws {
        guard let previous = try selection().previous else { throw BackupError.invalidDatabase }
        try writePending(previous)
    }

    /// Called before the app opens its active SQLite connection, so no running writer is redirected.
    public func open(migrations: [SQLMigrationStep]) throws -> (database: BeautyBoxDatabase, directory: URL, notice: String?) {
        let current = try selection()
        let incoming: String?
        do {
            incoming = try pendingGeneration()
        } catch {
            try? FileManager.default.removeItem(at: pendingURL)
            return try reopen(current.active, migrations: migrations, notice: "无法读取待恢复记录，仍在使用原数据。")
        }
        if let incoming, incoming != current.active {
            do {
                let directory = try dataset(incoming)
                let sqlite = directory.appendingPathComponent("BeautyBox.sqlite")
                guard try sqlite.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isRegularFile == true,
                      try sqlite.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
                else { throw BackupError.invalidDatabase }
                let candidate = try BeautyBoxDatabase.open(atPath: sqlite.path, migrations: migrations)
                try candidate.read { db in
                    guard try String.fetchAll(db, sql: "PRAGMA integrity_check") == ["ok"],
                          try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil else { throw BackupError.invalidDatabase }
                    try BackupService.verifyRegisteredMedia(in: db, directory: directory.appendingPathComponent("Media"))
                }
                let next = Selection(active: incoming, previous: current.active)
                try JSONEncoder().encode(next).write(to: stateURL, options: .atomic)
                try? FileManager.default.removeItem(at: pendingURL)
                return (candidate, directory, "已恢复备份，原数据已保留为本机安全点。")
            } catch {
                try? FileManager.default.removeItem(at: pendingURL)
                return try reopen(current.active, migrations: migrations, notice: "备份未能启用，仍在使用恢复前的数据。")
            }
        }
        try? FileManager.default.removeItem(at: pendingURL)
        return try reopen(current.active, migrations: migrations, notice: nil)
    }

    private func reopen(_ generation: String, migrations: [SQLMigrationStep], notice: String?) throws
        -> (database: BeautyBoxDatabase, directory: URL, notice: String?) {
        let directory = try dataset(generation)
        return (try openActive(at: directory, migrations: migrations), directory, notice)
    }

    private func openActive(at directory: URL, migrations: [SQLMigrationStep]) throws -> BeautyBoxDatabase {
        let file = directory.appendingPathComponent("BeautyBox.sqlite")
        let manager = FileManager.default
        if !manager.fileExists(atPath: file.path) {
            if directory != root { throw BackupError.invalidDatabase }
            let media = directory.appendingPathComponent("Media", isDirectory: true)
            if manager.fileExists(atPath: media.path), try !manager.contentsOfDirectory(atPath: media.path).isEmpty {
                throw BackupError.invalidDatabase
            }
        }
        return try BeautyBoxDatabase.open(atPath: file.path, migrations: migrations)
    }

    private func dataset(_ id: String) throws -> URL {
        if id == Self.base { return root }
        guard UUID(uuidString: id)?.uuidString.lowercased() == id else { throw BackupError.unsafePath }
        return versions.appendingPathComponent(id, isDirectory: true)
    }

    private func selection() throws -> Selection {
        guard FileManager.default.fileExists(atPath: stateURL.path) else { return Selection(active: Self.base, previous: nil) }
        return try JSONDecoder().decode(Selection.self, from: Data(contentsOf: stateURL))
    }

    private func pendingGeneration() throws -> String? {
        guard FileManager.default.fileExists(atPath: pendingURL.path) else { return nil }
        return try JSONDecoder().decode(String.self, from: Data(contentsOf: pendingURL))
    }

    private func writePending(_ id: String) throws {
        _ = try dataset(id)
        try JSONEncoder().encode(id).write(to: pendingURL, options: .atomic)
    }
}
