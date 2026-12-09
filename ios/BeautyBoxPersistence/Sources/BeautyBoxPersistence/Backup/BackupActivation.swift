import Foundation
import GRDB

public struct StagedBackup: Sendable {
    public let generation: String
    public let manifest: BackupManifest
}

public struct BackupRecoveryOption: Identifiable, Sendable {
    public let id: String
    public let modifiedAt: Date?
    public let productCount: Int
    public let lookCount: Int
    public let photoCount: Int

    public var isOriginal: Bool { id == "base" }
}

public struct BackupRecoveryRequired: LocalizedError, Sendable {
    public let options: [BackupRecoveryOption]

    public var errorDescription: String? {
        options.isEmpty
            ? "找不到可安全打开的本机资料。现有文件已保留。"
            : "无法确定要打开哪份资料。请选择一份已通过检查的本机资料。"
    }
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
        do {
            return try openSelectedDataset(migrations: migrations)
        } catch {
            let options = try recoveryOptions(migrations: migrations)
            if !options.isEmpty || error is BackupRecoveryRequired {
                throw BackupRecoveryRequired(options: options)
            }
            throw error
        }
    }

    /// Only called after the user explicitly picks a verified local copy.
    public func selectRecoveryOption(id: String, migrations: [SQLMigrationStep]) throws {
        _ = try recoveryOption(id: id, migrations: migrations)
        // A previously queued restore must not replace the user's recovery choice.
        if FileManager.default.fileExists(atPath: pendingURL.path) {
            try FileManager.default.removeItem(at: pendingURL)
        }
        try saveSelection(Selection(active: id, previous: nil))
    }

    private func openSelectedDataset(migrations: [SQLMigrationStep]) throws
        -> (database: BeautyBoxDatabase, directory: URL, notice: String?) {
        let hadSelection = FileManager.default.fileExists(atPath: stateURL.path)
        let current: Selection
        do {
            current = try selection()
        } catch {
            throw BackupRecoveryRequired(options: [])
        }
        let incoming: String?
        do {
            incoming = try pendingGeneration()
        } catch {
            if !hadSelection, try !recoveryGenerations().isEmpty {
                throw BackupRecoveryRequired(options: [])
            }
            try? FileManager.default.removeItem(at: pendingURL)
            return try reopen(current.active, migrations: migrations, notice: "无法读取待恢复记录，仍在使用原数据。")
        }
        if !hadSelection {
            let generations = try recoveryGenerations()
            // A fresh library may have a single staged first restore. More than
            // one copy, or an unreferenced copy, does not identify the active data.
            if !generations.isEmpty, generations != incoming.map({ [$0] }) {
                throw BackupRecoveryRequired(options: [])
            }
        }
        if let incoming, incoming != current.active {
            do {
                let directory = try dataset(incoming)
                let sqlite = try existingDatabase(in: directory)
                let candidate = try BeautyBoxDatabase.open(atPath: sqlite.path, migrations: migrations)
                try candidate.read { db in
                    guard try String.fetchAll(db, sql: "PRAGMA integrity_check") == ["ok"],
                          try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil else { throw BackupError.invalidDatabase }
                    try BackupService.verifyRegisteredMedia(in: db, directory: directory.appendingPathComponent("Media"))
                }
                let next = Selection(active: incoming, previous: current.active)
                try saveSelection(next)
                try? FileManager.default.removeItem(at: pendingURL)
                return (candidate, directory, "已恢复备份，原数据已保留为本机安全点。")
            } catch {
                try? FileManager.default.removeItem(at: pendingURL)
                let original = try reopen(current.active, migrations: migrations, notice: "备份未能启用，仍在使用恢复前的数据。")
                if !hadSelection { try saveSelection(current) }
                return original
            }
        }
        try? FileManager.default.removeItem(at: pendingURL)
        let opened = try reopen(current.active, migrations: migrations, notice: nil)
        if !hadSelection { try saveSelection(current) }
        return opened
    }

    private func recoveryGenerations() throws -> [String] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: versions.path) else { return [] }
        let rootValues = try versions.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink == false else { throw BackupError.unsafePath }
        return try manager.contentsOfDirectory(atPath: versions.path).filter { id in
            UUID(uuidString: id)?.uuidString.lowercased() == id
        }
    }

    private func recoveryOptions(migrations: [SQLMigrationStep]) throws -> [BackupRecoveryOption] {
        let generations = try recoveryGenerations()
        return ([Self.base] + generations).compactMap { try? recoveryOption(id: $0, migrations: migrations) }
            .sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }
    }

    private func recoveryOption(id: String, migrations: [SQLMigrationStep]) throws -> BackupRecoveryOption {
        let directory = try dataset(id)
        let file = try existingDatabase(in: directory)
        var config = Configuration()
        config.readonly = true
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(path: file.path, configuration: config)
        defer { try? queue.close() }
        let modifiedAt = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return try queue.read { db in
            let version = try Int.fetchOne(db, sql: "PRAGMA user_version")
            guard let version, version > 0, migrations.contains(where: { $0.version == version }),
                  try String.fetchAll(db, sql: "PRAGMA integrity_check") == ["ok"],
                  try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil else { throw BackupError.invalidDatabase }
            for step in migrations where step.version <= version {
                guard try String.fetchOne(db, sql: "SELECT checksum_sha256 FROM schema_migrations WHERE version = ?",
                                          arguments: [step.version]) == step.checksumSHA256 else {
                    throw BackupError.invalidDatabase
                }
            }
            try BackupService.verifyRegisteredMedia(in: db, directory: directory.appendingPathComponent("Media"))
            return try BackupRecoveryOption(
                id: id, modifiedAt: modifiedAt,
                productCount: Int.fetchOne(db, sql: "SELECT count(*) FROM products WHERE deleted_at IS NULL") ?? 0,
                lookCount: Int.fetchOne(db, sql: "SELECT count(*) FROM looks WHERE deleted_at IS NULL") ?? 0,
                photoCount: Int.fetchOne(db, sql: "SELECT count(*) FROM media_assets") ?? 0
            )
        }
    }

    private func existingDatabase(in directory: URL) throws -> URL {
        let folder = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let file = directory.appendingPathComponent("BeautyBox.sqlite")
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard folder.isDirectory == true, folder.isSymbolicLink == false,
              values.isRegularFile == true, values.isSymbolicLink == false else { throw BackupError.invalidDatabase }
        return file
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
            if try !recoveryGenerations().isEmpty { throw BackupRecoveryRequired(options: []) }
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

    private func saveSelection(_ selection: Selection) throws {
        try JSONEncoder().encode(selection).write(to: stateURL, options: .atomic)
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
