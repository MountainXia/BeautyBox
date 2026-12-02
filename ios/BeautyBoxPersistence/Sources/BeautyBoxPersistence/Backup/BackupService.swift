import Foundation
import GRDB
import ZIPFoundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public struct BackupManifest: Codable, Equatable, Sendable {
    public let backupFormatVersion: Int
    public let schemaVersion: Int
    public let createdAt: String
    public let appVersion: String
    public let databaseSHA256: String
    public let mediaCount: Int
    public let totalBytes: Int64

    enum CodingKeys: String, CodingKey {
        case backupFormatVersion = "backup_format_version", schemaVersion = "schema_version"
        case createdAt = "created_at", appVersion = "app_version", databaseSHA256 = "database_sha256"
        case mediaCount = "media_count", totalBytes = "total_bytes"
    }
}

public enum BackupError: Error, LocalizedError {
    case unsupportedVersion, invalidArchive, invalidDatabase, unsafePath, insufficientSpace

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion: "备份版本与此版本的妆匣不兼容。"
        case .invalidArchive: "备份文件缺项、存在重复文件或完整性校验失败。"
        case .invalidDatabase: "备份里的数据库未通过完整性或结构校验。"
        case .unsafePath: "备份包含不安全的文件路径。"
        case .insufficientSpace: "本机存储空间不足，无法完成操作。"
        }
    }
}

public enum DataExportFormat: Sendable { case json, csvZIP, photoZIP }

public struct BackupService: Sendable {
    let database: BeautyBoxDatabase
    let mediaDirectory: URL
    let appVersion: String
    private static let databaseFile = "database.sqlite"
    private static let manifestFile = "manifest.json"
    private static let checksumsFile = "checksums.json"

    public init(database: BeautyBoxDatabase, mediaDirectory: URL, appVersion: String) {
        self.database = database
        self.mediaDirectory = mediaDirectory
        self.appVersion = appVersion
    }

    public func estimatedBackupBytes() throws -> Int64 {
        try database.read { db in
            let pageSize = try Int64.fetchOne(db, sql: "PRAGMA page_size") ?? 0
            let pages = try Int64.fetchOne(db, sql: "PRAGMA page_count") ?? 0
            let size = pageSize.multipliedReportingOverflow(by: pages)
            guard !size.overflow else { throw BackupError.insufficientSpace }
            return try Self.mediaPaths(in: db, thumbnails: true).reduce(size.partialValue) { current, path in
                let file = try Self.checkedMediaURL(path, from: mediaDirectory)
                return try Self.add(current, Self.byteSize(file))
            }
        }
    }

    public func create(at output: URL) throws -> BackupManifest {
        try Self.withWorkspace(beside: output) { work in
            let snapshot = work.appendingPathComponent(Self.databaseFile)
            let media = work.appendingPathComponent("Media")
            try FileManager.default.createDirectory(at: media, withIntermediateDirectories: false)
            do {
                let destination = try DatabaseQueue(path: snapshot.path)
                try database.dbQueue.inDatabase { source in
                    try destination.inDatabase { try source.backup(to: $0) }
                    try Self.copyMedia(paths: Self.mediaPaths(in: source, thumbnails: true), from: mediaDirectory, to: media)
                }
                try destination.close()
            }
            let files = try Self.files(in: media).map { "Media/" + $0 }
            var checksums: [String: String] = [:]
            var size: Int64 = 0
            try Self.validateDistinct(files)
            for path in [Self.databaseFile] + files {
                let file = work.appendingPathComponent(path)
                checksums[path] = try Self.digest(file)
                size = try Self.add(size, Self.byteSize(file))
            }
            guard let databaseHash = checksums[Self.databaseFile] else { throw BackupError.invalidArchive }
            let manifest = BackupManifest(backupFormatVersion: 1, schemaVersion: 1, createdAt: BeautyBoxMigrator.utcNowISO8601(),
                                          appVersion: appVersion, databaseSHA256: databaseHash, mediaCount: files.count, totalBytes: size)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(manifest)
            try data.write(to: work.appendingPathComponent(Self.manifestFile))
            checksums[Self.manifestFile] = SHA256Hasher.hexDigest(data: data)
            try encoder.encode(checksums).write(to: work.appendingPathComponent(Self.checksumsFile))
            let archive = work.appendingPathComponent("backup.zip")
            let paths = [Self.manifestFile, Self.checksumsFile, Self.databaseFile] + files
            try Self.writeArchive(archive, from: work, paths: paths)
            let verifiedArchive = try Archive(url: archive, accessMode: .read)
            guard Array(verifiedArchive).map(\.path) == paths else { throw BackupError.invalidArchive }
            for entry in verifiedArchive {
                let crc = try verifiedArchive.extract(entry) { _ in }
                guard crc == entry.checksum else { throw BackupError.invalidArchive }
            }
            try FileManager.default.moveItem(at: archive, to: output)
            return manifest
        }
    }

    /// Validates the archive in a new private directory. The active database is never opened for writing.
    public static func prepareRestore(from archiveURL: URL, to directory: URL,
                                      migrations: [SQLMigrationStep]) throws -> BackupManifest {
        return try prepareRestore(from: archiveURL, to: directory, migrations: migrations) { directory in
            try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity.map(Int64.init)
        }
    }

    static func prepareRestore(from archiveURL: URL, to directory: URL, migrations: [SQLMigrationStep],
                               availableCapacity: (URL) throws -> Int64?) throws -> BackupManifest {
        let manager = FileManager.default
        do {
            _ = try manager.attributesOfItem(atPath: directory.path)
            throw BackupError.invalidArchive
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {}
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        var ready = false
        defer { if !ready { try? manager.removeItem(at: directory) } }
        let archive = try Archive(url: archiveURL, accessMode: .read)
        let entries = Array(archive)
        let files = entries.filter { $0.type == .file }
        let content = files.map(\.path)
        let directoryPaths = entries.filter { $0.type == .directory }.map { $0.path.hasSuffix("/") ? String($0.path.dropLast()) : $0.path }
        guard entries.count == files.count + directoryPaths.count else { throw BackupError.unsafePath }
        try validateDistinct(content + directoryPaths)
        let roots: Set<String> = [databaseFile, manifestFile, checksumsFile]
        guard roots.isSubset(of: Set(content)),
              content.allSatisfy({ roots.contains($0) || $0.hasPrefix("Media/") }),
              directoryPaths.allSatisfy({ $0 == "Media" || $0.hasPrefix("Media/") }) else { throw BackupError.invalidArchive }

        let manifestData = try smallEntry(manifestFile, archive: archive, entries: files, maximum: 64 * 1024)
        let manifest = try JSONDecoder().decode(BackupManifest.self, from: manifestData)
        guard manifest.backupFormatVersion == 1, manifest.schemaVersion == 1 else { throw BackupError.unsupportedVersion }
        let checksumsData = try smallEntry(checksumsFile, archive: archive, entries: files, maximum: 32 * 1024 * 1024)
        let checksums = try JSONDecoder().decode([String: String].self, from: checksumsData)
        guard Set(checksums.keys) == Set(content).subtracting([checksumsFile]),
              checksums[manifestFile] == SHA256Hasher.hexDigest(data: manifestData),
              checksums[databaseFile] == manifest.databaseSHA256 else { throw BackupError.invalidArchive }
        let payloads = files.filter { $0.path != manifestFile && $0.path != checksumsFile }
        let total = try payloads.reduce(Int64(0)) { total, entry in
            guard let size = Int64(exactly: entry.uncompressedSize) else { throw BackupError.insufficientSpace }
            return try add(total, size)
        }
        guard total == manifest.totalBytes, payloads.count - 1 == manifest.mediaCount else { throw BackupError.invalidArchive }
        if let free = try availableCapacity(directory), try add(total, 4 * 1024 * 1024) > free {
            throw BackupError.insufficientSpace
        }

        let media = directory.appendingPathComponent("Media")
        try manager.createDirectory(at: media, withIntermediateDirectories: false)
        for entry in payloads {
            let file = directory.appendingPathComponent(entry.path == databaseFile ? "BeautyBox.sqlite" : entry.path)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard manager.createFile(atPath: file.path, contents: nil) else { throw BackupError.invalidArchive }
            let output = try FileHandle(forWritingTo: file)
            defer { try? output.close() }
            var length: UInt64 = 0
            let crc = try archive.extract(entry) { chunk in
                let sum = length.addingReportingOverflow(UInt64(chunk.count))
                guard !sum.overflow, sum.partialValue <= entry.uncompressedSize else { throw BackupError.invalidArchive }
                try output.write(contentsOf: chunk)
                length = sum.partialValue
            }
            guard crc == entry.checksum, length == entry.uncompressedSize, checksums[entry.path] == (try digest(file)) else {
                throw BackupError.invalidArchive
            }
        }
        let sqlite = directory.appendingPathComponent("BeautyBox.sqlite")
        var config = Configuration()
        config.readonly = true
        config.foreignKeysEnabled = true
        let imported = try DatabaseQueue(path: sqlite.path, configuration: config)
        let reference = try BeautyBoxDatabase.openInMemory(migrations: migrations)
        let expected = try reference.read { try schema($0) }
        try imported.read { db in
            guard try schema(db) == expected,
                  try String.fetchAll(db, sql: "PRAGMA integrity_check") == ["ok"],
                  try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil else { throw BackupError.invalidDatabase }
            let registered = Set(try mediaPaths(in: db, thumbnails: true))
            guard registered == Set(content.filter { $0.hasPrefix("Media/") }.map { String($0.dropFirst(6)) }) else {
                throw BackupError.invalidArchive
            }
        }
        try imported.close()
        // Reuse the version/checksum verifier from application boot against the isolated copy.
        let verified = try BeautyBoxDatabase.open(atPath: sqlite.path, migrations: migrations)
        try verified.dbQueue.close()
        ready = true
        return manifest
    }

    public func export(_ format: DataExportFormat, to output: URL) throws {
        try Self.withWorkspace(beside: output) { work in
            switch format {
            case .photoZIP:
                let names = try database.dbQueue.inDatabase { source in
                    let paths = try Self.mediaPaths(in: source, thumbnails: false)
                    try Self.copyMedia(paths: paths, from: mediaDirectory, to: work)
                    return paths
                }
                let archive = work.appendingPathComponent("photos.zip")
                try Self.writeArchive(archive, from: work, paths: names)
                try FileManager.default.moveItem(at: archive, to: output)
            case .json, .csvZIP:
                try database.read { db in
                    let tables = try String.fetchAll(db, sql: """
                        SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name;
                        """)
                    var json: [String: [[String: Any]]] = [:]
                    for table in tables {
                        let escaped = table.replacingOccurrences(of: "\"", with: "\"\"")
                        let columns = try db.columns(in: table).map(\.name)
                        let rows = try Row.fetchAll(db, sql: "SELECT * FROM \"\(escaped)\";")
                        if format == .json {
                            json[table] = rows.map { row in
                                Dictionary(uniqueKeysWithValues: columns.map { ($0, Self.jsonValue(row[$0] as DatabaseValue)) })
                            }
                        } else {
                            try Self.validatePath(table)
                            let lines = [columns.map(Self.csvQuote).joined(separator: ",")] + rows.map { row in
                                columns.map { Self.csvValue(row[$0] as DatabaseValue) }.joined(separator: ",")
                            }
                            try (lines.joined(separator: "\r\n") + "\r\n").write(
                                to: work.appendingPathComponent(table + ".csv"), atomically: false, encoding: .utf8)
                        }
                    }
                    if format == .json {
                        let file = work.appendingPathComponent("export.json")
                        try JSONSerialization.data(withJSONObject: ["schema_version": 1, "tables": json], options: [.sortedKeys]).write(to: file)
                        try FileManager.default.moveItem(at: file, to: output)
                    } else {
                        let archive = work.appendingPathComponent("tables.zip")
                        try Self.writeArchive(archive, from: work, paths: tables.map { $0 + ".csv" })
                        try FileManager.default.moveItem(at: archive, to: output)
                    }
                }
            }
        }
    }

    private static func schema(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: """
            SELECT type || char(10) || name || char(10) || sql FROM sqlite_schema
            WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY type, name;
            """)
    }

    private static func mediaPaths(in db: Database, thumbnails: Bool) throws -> [String] {
        try String.fetchAll(db, sql: thumbnails
            ? "SELECT relative_path FROM media_assets UNION SELECT thumbnail_path FROM media_assets WHERE thumbnail_path IS NOT NULL ORDER BY 1;"
            : "SELECT DISTINCT relative_path FROM media_assets ORDER BY 1;")
    }

    static func verifyRegisteredMedia(in db: Database, directory: URL) throws {
        for path in try mediaPaths(in: db, thumbnails: true) {
            _ = try checkedMediaURL(path, from: directory)
        }
    }

    private static func copyMedia(paths: [String], from source: URL, to target: URL) throws {
        try validateDistinct(paths)
        let manager = FileManager.default
        for path in paths {
            let file = try checkedMediaURL(path, from: source)
            let destination = target.appendingPathComponent(path)
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: file, to: destination)
        }
    }

    private static func checkedMediaURL(_ path: String, from source: URL) throws -> URL {
        try validatePath(path)
        var file = source
        let result = source.appendingPathComponent(path).path
        for part in [""] + path.components(separatedBy: "/") {
            if !part.isEmpty { file.appendPathComponent(part) }
            let type = try FileManager.default.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType
            guard type == (file.path == result ? .typeRegular : .typeDirectory) else { throw BackupError.unsafePath }
        }
        return file
    }

    private static func withWorkspace<T>(beside output: URL, _ body: (URL) throws -> T) throws -> T {
        let work = output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        return try body(work)
    }

    private static func files(in directory: URL) throws -> [String] {
        let manager = FileManager.default
        var paths: [String] = []
        func visit(_ url: URL, prefix: String) throws {
            for child in try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey]) {
                let path = prefix + child.lastPathComponent
                if try child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                    try visit(child, prefix: path + "/")
                } else { paths.append(path) }
            }
        }
        try visit(directory, prefix: "")
        return paths.sorted()
    }

    private static func writeArchive(_ url: URL, from root: URL, paths: [String]) throws {
        let archive = try Archive(url: url, accessMode: .create)
        for path in paths {
            try archive.addEntry(with: path, relativeTo: root, compressionMethod: .deflate)
        }
    }

    private static func validateDistinct(_ paths: [String]) throws {
        var seen = Set<String>()
        for path in paths {
            try validatePath(path)
            guard seen.insert(path.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw BackupError.invalidArchive
            }
        }
    }

    private static func validatePath(_ path: String) throws {
        guard !path.contains("\\"), !path.contains(":"), !path.utf8.contains(0),
              path.components(separatedBy: "/").allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw BackupError.unsafePath
        }
    }

    private static func smallEntry(_ path: String, archive: Archive, entries: [Entry], maximum: Int) throws -> Data {
        guard let entry = entries.first(where: { $0.path == path }), entry.uncompressedSize <= UInt64(maximum) else {
            throw BackupError.invalidArchive
        }
        var data = Data()
        let crc = try archive.extract(entry) { chunk in
            guard chunk.count <= maximum - data.count else { throw BackupError.invalidArchive }
            data.append(chunk)
        }
        guard crc == entry.checksum, UInt64(data.count) == entry.uncompressedSize else { throw BackupError.invalidArchive }
        return data
    }

    private static func digest(_ file: URL) throws -> String {
        #if canImport(CryptoKit)
        let stream = try FileHandle(forReadingFrom: file)
        defer { try? stream.close() }
        var hash = CryptoKit.SHA256()
        while let chunk = try stream.read(upToCount: 256 * 1024), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
        #else
        return SHA256Hasher.hexDigest(data: try Data(contentsOf: file, options: .mappedIfSafe))
        #endif
    }

    private static func byteSize(_ file: URL) throws -> Int64 {
        guard let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw BackupError.invalidArchive }
        return Int64(bytes)
    }

    private static func add(_ a: Int64, _ b: Int64) throws -> Int64 {
        let sum = a.addingReportingOverflow(b)
        guard !sum.overflow else { throw BackupError.insufficientSpace }
        return sum.partialValue
    }

    private static func jsonValue(_ value: DatabaseValue) -> Any {
        switch value.storage {
        case .null: NSNull()
        case .int64(let number): number
        case .double(let number): number
        case .string(let text): text
        case .blob(let data): data.base64EncodedString()
        }
    }

    private static func csvValue(_ value: DatabaseValue) -> String {
        if case .null = value.storage { return "" }
        if case .string(let text) = value.storage {
            let first = text.drop { $0 == " " }.first
            let literal = first.map { "=+-@\t\r\n".contains($0) } == true ? "'" + text : text
            return csvQuote(literal)
        }
        return csvQuote(String(describing: jsonValue(value)))
    }

    private static func csvQuote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
