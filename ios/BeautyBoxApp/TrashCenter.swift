import SwiftUI
import BeautyBoxPersistence

struct TrashCenter: View {
    let inventory: InventoryModel
    @State private var entries: [TrashEntry] = []
    @State private var selected: Set<TrashEntry> = []
    @State private var confirmation: Confirmation?
    @State private var loading = true
    @State private var working = false
    @State private var message: String?

    init(inventory: InventoryModel) { self.inventory = inventory }

    private enum Confirmation: Identifiable {
        case purge([TrashEntry], clearing: Bool)
        case restoreParents([TrashEntry])

        var id: String {
            switch self {
            case .purge(_, let clearing): clearing ? "clear" : "purge"
            case .restoreParents: "restoreParents"
            }
        }
    }

    var body: some View {
        List {
            if let message { Text(message).foregroundStyle(.secondary) }
            if loading { ProgressView("正在加载回收站") }
            if entries.isEmpty, !loading, message == nil {
                ContentUnavailableView("回收站为空", systemImage: "trash")
            }
            if !entries.isEmpty {
                Section("选择条目") {
                    ForEach(entries, id: \.self) { entry in
                        Button { toggle(entry) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(entry.title).font(.headline)
                                    Text(summary(for: entry)).foregroundStyle(.secondary).font(.subheadline)
                                }
                                Spacer()
                                if selected.contains(entry) { Image(systemName: "checkmark.circle.fill").accessibilityHidden(true) }
                            }
                        }
                        .buttonStyle(.borderless)
                        .accessibilityAddTraits(selected.contains(entry) ? .isSelected : [])
                        .accessibilityIdentifier("trashEntry")
                        .accessibilityLabel(entry.title)
                        .accessibilityValue(summary(for: entry))
                    }
                }
                Section {
                    Button(selected.count > 1 ? "恢复选中的 \(selected.count) 项" : "恢复选中项") {
                        let batch = entries.filter { selected.contains($0) }
                        Task { await restore(batch) }
                    }
                    .disabled(selected.isEmpty)
                    .accessibilityIdentifier("restoreTrashSelection")
                    Button("彻底删除选中项", role: .destructive) {
                        confirmation = .purge(entries.filter { selected.contains($0) }, clearing: false)
                    }
                    .disabled(selected.isEmpty)
                    .accessibilityIdentifier("purgeTrashSelection")
                    Button("清空回收站", role: .destructive) {
                        confirmation = .purge(entries, clearing: true)
                    }
                    .accessibilityIdentifier("clearTrash")
                }
            }
        }
        .disabled(working)
        .navigationTitle("7 天回收站")
        .task(id: inventory.trashRevision) { await reload() }
        .refreshable { await reload() }
        .alert(item: $confirmation) { confirmation in
            switch confirmation {
            case .restoreParents(let batch):
                Alert(title: Text("连同父产品一起恢复？"),
                      message: Text("所选实物的所属产品也在回收站。此操作会恢复必要的产品主档和所选条目。"),
                      primaryButton: .default(Text("连同恢复")) { Task { await restore(batch, restoreParents: true) } },
                      secondaryButton: .cancel(Text("取消")))
            case .purge(let batch, let clearing):
                Alert(title: Text(clearing ? "确认清空回收站？" : "确认彻底删除？"),
                      message: Text("将永久删除这 \(batch.count) 项。整款产品会连同名下实物删除。此操作无法撤销，历史妆容的产品快照仍会保留。"),
                      primaryButton: .destructive(Text(clearing ? "确认清空" : "确认彻底删除")) { Task { await purge(batch) } },
                      secondaryButton: .cancel(Text("取消")))
            }
        }
    }

    private func summary(for entry: TrashEntry) -> String {
        let kind: String
        switch entry.kind {
        case .product: kind = "产品 · \(entry.cascadedChildCount) 件随同移入"
        case .productItem: kind = "单件实物"
        case .look: kind = "妆容"
        }
        return kind + " · 保留至 " + String(entry.trashExpiresAt.prefix(10))
    }

    private func toggle(_ entry: TrashEntry) {
        if selected.contains(entry) { selected.remove(entry) }
        else { selected.insert(entry) }
    }

    private func reload() async {
        let database = inventory.services.database
        do {
            entries = try await Task.detached { try GRDBTrashRepository(database: database).listTopLevelTrashedEntries() }.value
            selected.formIntersection(entries)
        } catch { message = error.localizedDescription }
        loading = false
    }

    private func restore(_ batch: [TrashEntry], restoreParents: Bool = false) async {
        guard !batch.isEmpty, !working else { return }
        working = true
        defer { working = false }
        message = nil
        let database = inventory.services.database
        do {
            try await Task.detached {
                try GRDBTrashRepository(database: database).restoreBatch(batch, restoreTrashedParents: restoreParents)
            }.value
            await syncViews()
        } catch PersistenceError.parentInTrashRequiresConfirmation {
            confirmation = .restoreParents(batch)
        } catch {
            message = error.localizedDescription
            await reload()
        }
    }

    private func purge(_ batch: [TrashEntry]) async {
        guard !batch.isEmpty, !working else { return }
        working = true
        defer { working = false }
        message = nil
        let database = inventory.services.database
        do {
            try await Task.detached { try GRDBTrashRepository(database: database).purgeBatch(batch) }.value
        } catch {
            message = error.localizedDescription
            await reload()
            return
        }
        do { try await inventory.services.media.reconcile() }
        catch { message = "记录已删除，照片整理会在下次打开时重试。" }
        await syncViews()
    }

    private func syncViews() async {
        await reload()
        inventory.trashDidChange()
        do { try await inventory.reload() }
        catch { message = "操作已完成，妆匣刷新失败，请重新打开应用。" }
    }
}
