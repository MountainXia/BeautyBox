import SwiftUI
import UniformTypeIdentifiers
import UIKit
import BeautyBoxPersistence

struct DataToolsView: View {
    let services: AppStorageServices
    @State private var picker: DataFilePicker.Request?
    @State private var confirmation: RestoreConfirmation?
    @State private var exportedFile: URL?
    @State private var busy = false
    @State private var visible = false
    @State private var restoreScheduled = false
    @State private var safetyAvailable = false
    @State private var message: String?

    private enum RestoreConfirmation: Identifiable {
        case backup(StagedBackup)
        case safetyPoint
        var id: String {
            switch self {
            case .backup(let backup): backup.generation
            case .safetyPoint: "safety-point"
            }
        }
    }

    init(services: AppStorageServices) { self.services = services }

    var body: some View {
        Form {
            Section("本机备份") {
                Button("生成备份文件") { prepareExport(nil) }
                    .accessibilityIdentifier("makeLocalBackup")
                Button("从备份文件恢复") { picker = .open }
                    .disabled(restoreScheduled)
                    .accessibilityIdentifier("importLocalBackup")
                Text("完整备份包含库存、日记、私人备注和照片。请保存在你信任的位置。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if safetyAvailable {
                    Button("恢复上一次本机安全点") { confirmation = .safetyPoint }
                        .disabled(restoreScheduled)
                }
            }
            CloudBackupControls(backup: services.backup) { prepareExport(nil) }
            Section("导出资料") {
                Button("导出 JSON") { prepareExport(.json) }
                    .accessibilityIdentifier("exportDataJSON")
                Button("导出 CSV 表格 ZIP") { prepareExport(.csvZIP) }
                Button("导出照片 ZIP") { prepareExport(.photoZIP) }
                Text("JSON 和 CSV 包含文字记录及私人备注。照片 ZIP 包含保存过的照片。保存后，请留意文件接收方和共享权限。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if busy { ProgressView("正在处理文件") }
            if let message { Text(message).accessibilityIdentifier("dataToolsStatus") }
        }
        .disabled(busy)
        .navigationTitle("备份、恢复与导出")
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task { safetyAvailable = (try? services.activation.hasSafetyPoint()) ?? false }
        .sheet(item: $picker, onDismiss: cleanTemporaryFile) { request in
            DataFilePicker(request: request) { url in
                picker = nil
                if case .open = request, let url { inspect(url) }
            }.interactiveDismissDisabled()
        }
        .alert(item: $confirmation) { confirmation in
            switch confirmation {
            case .backup(let backup):
                Alert(title: Text("下次打开时恢复这份备份？"),
                      message: Text("备份创建于 \(String(backup.manifest.createdAt.prefix(10)))，大小 \(ByteCountFormatter.string(fromByteCount: backup.manifest.totalBytes, countStyle: .file))。当前资料会保留为本机安全点。"),
                      primaryButton: .destructive(Text("确认恢复")) { schedule(confirmation) },
                      secondaryButton: .cancel(Text("取消")) { try? services.activation.discard(backup) })
            case .safetyPoint:
                Alert(title: Text("下次打开时恢复安全点？"),
                      message: Text("当前资料会保留为新的本机安全点。"),
                      primaryButton: .destructive(Text("确认恢复")) { schedule(confirmation) },
                      secondaryButton: .cancel(Text("取消")))
            }
        }
    }

    private func schedule(_ confirmation: RestoreConfirmation) {
        do {
            switch confirmation {
            case .backup(let backup): try services.activation.schedule(backup)
            case .safetyPoint: try services.activation.scheduleSafetyPoint()
            }
            restoreScheduled = true
            message = "已安排恢复。请从 App 切换器关闭妆匣，再重新打开。"
        } catch { message = error.localizedDescription }
    }

    private func inspect(_ input: URL) {
        busy = true
        message = nil
        let activation = services.activation
        let migrations = services.migrations
        Task {
            defer { busy = false }
            do {
                let staged = try await Task.detached {
                    let access = input.startAccessingSecurityScopedResource()
                    defer { if access { input.stopAccessingSecurityScopedResource() } }
                    return try activation.prepare(input, migrations: migrations)
                }.value
                confirmation = .backup(staged)
            } catch { message = error.localizedDescription }
        }
    }

    private func prepareExport(_ format: DataExportFormat?) {
        busy = true
        message = nil
        let service = services.backup
        let transfers = services.transfers
        Task {
            defer { busy = false }
            do {
                let file = try await Task.detached {
                    let name: String
                    switch format {
                    case .none: name = "BeautyBox.beautyboxbackup"
                    case .json: name = "BeautyBox.json"
                    case .csvZIP: name = "BeautyBox-CSV.zip"
                    case .photoZIP: name = "BeautyBox-Photos.zip"
                    }
                    let output = try transfers.createFileURL(named: name)
                    do {
                        if let format { try service.export(format, to: output) }
                        else { _ = try service.create(at: output) }
                        return output
                    } catch {
                        try? transfers.discardFile(at: output)
                        throw error
                    }
                }.value
                guard visible else {
                    try? transfers.discardFile(at: file)
                    return
                }
                exportedFile = file
                picker = .save(file)
            } catch { message = error.localizedDescription }
        }
    }

    private func cleanTemporaryFile() {
        if let file = exportedFile {
            try? services.transfers.discardFile(at: file)
            exportedFile = nil
        }
    }
}

private struct CloudBackupControls: View {
    let backup: BackupService
    let export: () -> Void
    @AppStorage("beautybox.iCloudBackupEnabled") private var enabled = false
    @State private var estimating = false
    @State private var confirmation = false
    @State private var size = ""
    @State private var failure: String?

    var body: some View {
        Section("iCloud Drive") {
            Toggle("显示 iCloud Drive 备份入口", isOn: Binding(get: { enabled }, set: setEnabled))
                .disabled(estimating || confirmation)
                .accessibilityIdentifier("enableCloudBackup")
            if estimating { ProgressView("正在估算备份大小") }
            if confirmation {
                Text("完整备份包括照片、妆容、库存和私人备注，压缩前约 \(size)。只有你生成文件并在系统界面选择 iCloud Drive 时，备份才会交给 Apple 的文件同步服务。")
                    .font(.footnote)
                    .accessibilityIdentifier("cloudConsentDetails")
                Button("启用 iCloud Drive 备份入口") {
                    enabled = true
                    confirmation = false
                }
                .accessibilityIdentifier("confirmCloudBackup")
                Button("取消启用") { confirmation = false }
                    .accessibilityIdentifier("cancelCloudBackup")
            }
            if enabled {
                Button("生成备份并选择 iCloud Drive") { export() }
                    .accessibilityIdentifier("makeCloudBackup")
                Text("在系统界面选择 iCloud Drive。之后文件的同步由 Apple 管理。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("cloudConsentError")
            }
        }
    }

    private func setEnabled(_ requested: Bool) {
        if !requested { enabled = false; return }
        estimating = true
        failure = nil
        Task {
            defer { estimating = false }
            do {
                let bytes = try await Task.detached { try backup.estimatedBackupBytes() }.value
                size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                confirmation = true
            } catch { failure = "无法估算完整备份大小。请先检查本机照片和资料。" }
        }
    }
}

/// The OS owns the selected destination and copies the prepared file on explicit user action.
struct DataFilePicker: UIViewControllerRepresentable {
    enum Request: Identifiable {
        case open, save(URL)
        var id: String {
            switch self {
            case .open: "open"
            case .save(let url): url.absoluteString
            }
        }
    }

    let request: Request
    let finished: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker: UIDocumentPickerViewController
        switch request {
        case .open:
            picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
        case .save(let file):
            picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        }
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finished: (URL?) -> Void
        init(finished: @escaping (URL?) -> Void) { self.finished = finished }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finished(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finished(nil) }
    }
}
