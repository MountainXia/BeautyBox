import Foundation
import GRDB

public enum RoutinePeriod: String, CaseIterable, Hashable, Sendable {
    case morning, evening, weekly, custom

    public var title: String {
        switch self {
        case .morning: "早间"
        case .evening: "晚间"
        case .weekly: "每周"
        case .custom: "自定义"
        }
    }
}

public struct RoutineStepInput: Sendable {
    public let name: String
    public let itemIDs: [String]

    public init(name: String, itemIDs: [String] = []) {
        self.name = name
        self.itemIDs = itemIDs
    }
}

public struct RoutineStep: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let productNames: [String]
}

public struct RoutineTemplate: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let period: RoutinePeriod
    public let steps: [RoutineStep]
}

public struct RoutineLoggedStep: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let completed: Bool
    public let productNames: [String]
}

public struct RoutineExecution: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let performedAt: String
    public let steps: [RoutineLoggedStep]
    public let notes: String?
}

public struct GRDBRoutineRepository: Sendable {
    let database: BeautyBoxDatabase

    public init(database: BeautyBoxDatabase) { self.database = database }

    public func create(name: String, period: RoutinePeriod, steps: [RoutineStepInput]) throws {
        guard let title = GRDBDailyRepository.clean(name), !steps.isEmpty else { throw DailyRecordError.emptyRoutine }
        let id = UUID().uuidString.lowercased()
        let now = BeautyBoxMigrator.utcNowISO8601()
        try database.write { db in
            try db.execute(sql: """
                INSERT INTO routines (id, name, period_type, created_at, updated_at) VALUES (?, ?, ?, ?, ?);
                """, arguments: [id, title, period.rawValue, now, now])
            for (order, step) in steps.enumerated() {
                guard let name = GRDBDailyRepository.clean(step.name) else { throw DailyRecordError.emptyRoutine }
                let stepID = UUID().uuidString.lowercased()
                try db.execute(sql: """
                    INSERT INTO routine_steps (id, routine_id, name, sort_order, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?);
                    """, arguments: [stepID, id, name, order, now, now])
                var seen = Set<String>()
                for (index, itemID) in step.itemIDs.filter({ seen.insert($0).inserted }).enumerated() {
                    let (_, product) = try GRDBDailyRepository.availableItem(id: itemID, in: db)
                    let aggregate = try GRDBProductRepository.assembleAggregate(in: db, productRecord: product)
                    let path = try GRDBLookRepository.buildCategoryPathSnapshot(in: db, leafCategory: aggregate.category)
                    try db.execute(sql: """
                        INSERT INTO routine_step_products
                            (id, routine_step_id, product_item_id, product_name_snapshot, brand_name_snapshot,
                             shade_snapshot, category_snapshot, sort_order)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                        """, arguments: [UUID().uuidString.lowercased(), stepID, itemID, aggregate.product.name,
                                         aggregate.brand?.name, aggregate.product.shade, path, index])
                }
            }
        }
    }

    public func templates() throws -> [RoutineTemplate] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM routines WHERE archived_at IS NULL ORDER BY sort_order, rowid;").map { row in
                let id: String = row["id"]
                let period: String = row["period_type"]
                let steps = try Self.steps(for: id, in: db).map { step in
                    let stepID: String = step["id"]
                    return RoutineStep(id: stepID, name: step["name"], productNames: try String.fetchAll(db, sql: """
                        SELECT product_name_snapshot FROM routine_step_products
                        WHERE routine_step_id = ? ORDER BY sort_order, rowid;
                        """, arguments: [stepID]))
                }
                return RoutineTemplate(id: id, name: row["name"], period: RoutinePeriod(rawValue: period) ?? .custom, steps: steps)
            }
        }
    }

    public func record(routineID: String, on date: Date, completedStepIDs: Set<String>, notes: String? = nil) throws {
        try database.write { db in
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM routines WHERE id = ? AND archived_at IS NULL)",
                                    arguments: [routineID]) == true else { throw DailyRecordError.staleRoutine }
            let steps = try Self.steps(for: routineID, in: db)
            let stepIDs = Set(steps.map { $0["id"] as String })
            guard !steps.isEmpty, completedStepIDs.isSubset(of: stepIDs) else { throw DailyRecordError.staleRoutine }
            let execution = UUID().uuidString.lowercased()
            try db.execute(sql: """
                INSERT INTO routine_logs (id, routine_id, performed_at, completed, notes_private)
                VALUES (?, ?, ?, ?, ?);
                """, arguments: [execution, routineID, BeautyBoxMigrator.utcNowISO8601(date),
                                 completedStepIDs == stepIDs, GRDBDailyRepository.clean(notes)])
            for step in steps {
                let stepID: String = step["id"]
                let name: String = step["name"]
                let done = completedStepIDs.contains(stepID)
                // 第一行保存步骤名称。后续行保存每件原始产品快照，即使产品链接日后失效。
                try db.execute(sql: """
                    INSERT INTO routine_log_items (id, routine_log_id, routine_step_id, product_name_snapshot, completed)
                    VALUES (?, ?, ?, ?, ?);
                    """, arguments: [UUID().uuidString.lowercased(), execution, stepID, name, done])
                try db.execute(sql: """
                    INSERT INTO routine_log_items
                        (id, routine_log_id, routine_step_id, product_item_id, product_name_snapshot,
                         brand_name_snapshot, shade_snapshot, category_snapshot, completed)
                    SELECT lower(hex(randomblob(16))), ?, ?, product_item_id, product_name_snapshot,
                           brand_name_snapshot, shade_snapshot, category_snapshot, ?
                    FROM routine_step_products WHERE routine_step_id = ? ORDER BY sort_order, rowid;
                    """, arguments: [execution, stepID, done, stepID])
            }
        }
    }

    public func history() throws -> [RoutineExecution] {
        try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT l.*, r.name FROM routine_logs l JOIN routines r ON r.id = l.routine_id
                ORDER BY l.performed_at DESC, l.rowid DESC;
                """).map { row in
                    let id: String = row["id"]
                    let items = try Row.fetchAll(db, sql: "SELECT * FROM routine_log_items WHERE routine_log_id = ? ORDER BY rowid;",
                                                 arguments: [id])
                    var steps: [RoutineLoggedStep] = []
                    var indexByStep: [String: Int] = [:]
                    for item in items {
                        let itemID: String = item["id"]
                        let stepID: String? = item["routine_step_id"]
                        let name: String = item["product_name_snapshot"]
                        if let key = stepID, let index = indexByStep[key] {
                            let step = steps[index]
                            steps[index] = RoutineLoggedStep(id: step.id, name: step.name, completed: step.completed,
                                                             productNames: step.productNames + [name])
                        } else {
                            if let key = stepID { indexByStep[key] = steps.count }
                            steps.append(RoutineLoggedStep(id: itemID, name: name, completed: item["completed"], productNames: []))
                        }
                    }
                    return RoutineExecution(id: id, name: row["name"], performedAt: row["performed_at"], steps: steps, notes: row["notes_private"])
                }
        }
    }

    private static func steps(for routineID: String, in db: Database) throws -> [Row] {
        try Row.fetchAll(db, sql: "SELECT * FROM routine_steps WHERE routine_id = ? ORDER BY sort_order, rowid;",
                         arguments: [routineID])
    }
}
