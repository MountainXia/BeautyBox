import Foundation
import Testing
@testable import BeautyBoxPersistence

@Test func transferCleanupOnlyRemovesOwnedTemporaryFolders() throws {
    let (directory, _) = try TestSupport.makeTempSQLitePath()
    defer { try? FileManager.default.removeItem(at: directory) }
    let transfers = TemporaryTransferFiles(in: directory)
    let export = try transfers.createFileURL(named: "test.beautyboxbackup")
    let preview = try transfers.createFileURL(named: "test.png")
    let exportedCopy = directory.appendingPathComponent("user-copy.beautyboxbackup")
    let bytes = Data([1, 2, 3])
    for file in [export, preview, exportedCopy] { try bytes.write(to: file) }

    try transfers.discardFile(at: export)
    #expect(!FileManager.default.fileExists(atPath: export.path))
    #expect(try Data(contentsOf: preview) == bytes)
    try transfers.discardFile(at: exportedCopy)

    let root = preview.deletingLastPathComponent().deletingLastPathComponent()
    let unrelated = root.appendingPathComponent("unrelated.txt")
    try bytes.write(to: unrelated)
    let link = root.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory)
    try TemporaryTransferFiles(in: directory).discardAbandonedFiles()
    #expect(!FileManager.default.fileExists(atPath: preview.path))
    #expect(try Data(contentsOf: exportedCopy) == bytes)
    #expect(try Data(contentsOf: unrelated) == bytes)
    #expect(try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
}
