import SwiftUI
import BeautyBoxPersistence

struct RoutineView: View {
    let inventory: InventoryModel
    @State private var templates: [RoutineTemplate] = []
    @State private var history: [RoutineExecution] = []
    @State private var adding = false
    @State private var running: RoutineTemplate?
    @State private var failure: String?

    init(inventory: InventoryModel) { self.inventory = inventory }

    var body: some View {
        List {
            if let failure { Text(failure).foregroundStyle(.red) }
            Section("流程模板") {
                if templates.isEmpty { Text("还没有护肤流程").foregroundStyle(.secondary) }
                ForEach(templates) { template in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(template.name).font(.headline)
                        Text(([template.period.title] + template.steps.map(\.name)).joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("记录执行") { running = template }
                            .buttonStyle(.borderless).accessibilityIdentifier("runRoutine")
                    }
                }
            }
            Section("执行历史") {
                if history.isEmpty { Text("还没有执行记录").foregroundStyle(.secondary) }
                ForEach(history) { execution in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(execution.name).font(.headline)
                        if let date = ISO8601DateFormatter().date(from: execution.performedAt) {
                            Text(date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
                        }
                        ForEach(execution.steps) { step in
                            Label(step.name, systemImage: step.completed ? "checkmark.circle.fill" : "circle")
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(step.name)
                                .accessibilityValue(step.completed ? "已完成" : "未完成")
                                .accessibilityIdentifier("routineExecutionStep")
                            if !step.productNames.isEmpty {
                                Text(step.productNames.joined(separator: "、")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if let notes = execution.notes { Text(notes) }
                    }
                }
            }
        }
        .navigationTitle("护肤流程")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Label("新建护肤流程", systemImage: "plus") }
                    .accessibilityIdentifier("newRoutine")
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $adding) { RoutineEditor(inventory: inventory) { await reload() } }
        .sheet(item: $running) { template in
            RoutineExecutionEditor(template: template, database: inventory.services.database) { await reload() }
        }
    }

    private func reload() async {
        let database = inventory.services.database
        do {
            let loaded = try await Task.detached {
                let repository = GRDBRoutineRepository(database: database)
                return (try repository.templates(), try repository.history())
            }.value
            (templates, history) = loaded
            failure = nil
        } catch { failure = error.localizedDescription }
    }
}

private struct RoutineEditor: View {
    private struct Step: Identifiable {
        let id = UUID()
        var name = ""
        var itemIDs: [String] = []
    }

    let inventory: InventoryModel
    let didSave: () async -> Void
    @State private var name = ""
    @State private var period = RoutinePeriod.custom
    @State private var steps = [Step()]
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("流程名称", text: $name).accessibilityIdentifier("routineName")
                Picker("周期", selection: $period) {
                    ForEach(RoutinePeriod.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Section("步骤") {
                    ForEach($steps) { $step in
                        TextField("步骤名称", text: $step.name)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("routineStepName")
                        NavigationLink {
                            LookItemPicker(entries: inventory.entries, alreadyLinked: [], selection: $step.itemIDs)
                        } label: {
                            LabeledContent("关联实物", value: step.itemIDs.isEmpty ? "选填" : "\(step.itemIDs.count) 件")
                        }
                        if steps.count > 1 {
                            Button("移除这一步", role: .destructive) {
                                let id = step.id
                                steps.removeAll { $0.id == id }
                            }
                        }
                    }
                    Button("添加步骤", systemImage: "plus") { steps.append(Step()) }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle("新建护肤流程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("saveRoutine")
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func save() {
        let (title, cycle, database) = (name, period, inventory.services.database)
        let inputs = steps.map { RoutineStepInput(name: $0.name, itemIDs: $0.itemIDs) }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await Task.detached { try GRDBRoutineRepository(database: database).create(name: title, period: cycle, steps: inputs) }.value
                await didSave()
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct RoutineExecutionEditor: View {
    let template: RoutineTemplate
    let database: BeautyBoxDatabase
    let didSave: () async -> Void
    @State private var date = Date()
    @State private var completed: Set<String>
    @State private var notes = ""
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    init(template: RoutineTemplate, database: BeautyBoxDatabase, didSave: @escaping () async -> Void) {
        self.template = template
        self.database = database
        self.didSave = didSave
        _completed = State(initialValue: Set(template.steps.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("执行日期", selection: $date, displayedComponents: .date)
                    .environment(\.calendar, LocalCalendarDate.calendar)
                ForEach(template.steps) { step in
                    Toggle(isOn: Binding(get: { completed.contains(step.id) }, set: { checked in
                        if checked { completed.insert(step.id) }
                        else { completed.remove(step.id) }
                    })) {
                        VStack(alignment: .leading) {
                            Text(step.name)
                            if !step.productNames.isEmpty { Text(step.productNames.joined(separator: "、")).font(.caption) }
                        }
                    }
                }
                TextField("私人备注", text: $notes, axis: .vertical)
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle(template.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(saving).accessibilityIdentifier("saveRoutineExecution")
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func save() {
        let (database, id, when, selected, notes) = (self.database, template.id, date, completed, self.notes)
        saving = true
        Task {
            defer { saving = false }
            do {
                try await Task.detached {
                    try GRDBRoutineRepository(database: database).record(routineID: id, on: when, completedStepIDs: selected, notes: notes)
                }.value
                await didSave()
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
