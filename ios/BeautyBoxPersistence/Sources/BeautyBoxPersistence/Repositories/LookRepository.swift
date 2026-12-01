import Foundation
import BeautyBoxCore
import GRDB

/// 妆容关联实物输入项。
public struct LookItemLinkInput: Equatable, Sendable {
    public let productItemId: String
    public let stepKey: String?
    public let stepOrder: Int

    public init(productItemId: String, stepKey: String? = nil, stepOrder: Int = 0) {
        self.productItemId = productItemId
        self.stepKey = stepKey
        self.stepOrder = stepOrder
    }
}

/// 新增妆容记录入参。
public struct CreateLookInput: Sendable {
    public let id: String
    public let name: String
    public let lookDate: PureDate
    public let style: String?
    public let scene: String?
    public let startedAt: String?
    public let finishedAt: String?
    public let durationMinutes: Int?
    public let durationSource: String
    public let coverAssetId: String?
    public let ratings: LookRatings
    public let tags: [String]
    public let notesPrivate: String?
    public let linkedItems: [LookItemLinkInput]

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        lookDate: PureDate,
        style: String? = nil,
        scene: String? = nil,
        startedAt: String? = nil,
        finishedAt: String? = nil,
        durationMinutes: Int? = nil,
        durationSource: String? = nil,
        coverAssetId: String? = nil,
        ratings: LookRatings = try! LookRatings(),
        tags: [String] = [],
        notesPrivate: String? = nil,
        linkedItems: [LookItemLinkInput] = []
    ) {
        self.id = id
        self.name = name
        self.lookDate = lookDate
        self.style = style
        self.scene = scene
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.durationMinutes = durationMinutes
        self.durationSource = durationSource ?? (durationMinutes != nil ? "manual" : "unknown")
        self.coverAssetId = coverAssetId
        self.ratings = ratings
        self.tags = tags
        self.notesPrivate = notesPrivate
        self.linkedItems = linkedItems
    }
}

/// 更新妆容记录入参：当 `replaceLinkedItems == nil` 时严格保持既有历史关联及快照不变（M7 再编辑保护）。
public struct UpdateLookInput: Sendable {
    public let name: String
    public let lookDate: PureDate
    public let style: String?
    public let scene: String?
    public let startedAt: String?
    public let finishedAt: String?
    public let durationMinutes: Int?
    public let durationSource: String
    public let coverAssetId: String?
    public let ratings: LookRatings
    public let tags: [String]
    public let notesPrivate: String?
    public let replaceLinkedItems: [LookItemLinkInput]?
    public let preserveTimingAndCover: Bool

    public init(
        name: String,
        lookDate: PureDate,
        style: String? = nil,
        scene: String? = nil,
        startedAt: String? = nil,
        finishedAt: String? = nil,
        durationMinutes: Int? = nil,
        durationSource: String? = nil,
        coverAssetId: String? = nil,
        ratings: LookRatings = try! LookRatings(),
        tags: [String] = [],
        notesPrivate: String? = nil,
        replaceLinkedItems: [LookItemLinkInput]? = nil,
        preserveTimingAndCover: Bool = false
    ) {
        self.name = name
        self.lookDate = lookDate
        self.style = style
        self.scene = scene
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.durationMinutes = durationMinutes
        self.durationSource = durationSource ?? (durationMinutes != nil ? "manual" : "unknown")
        self.coverAssetId = coverAssetId
        self.ratings = ratings
        self.tags = tags
        self.notesPrivate = notesPrivate
        self.replaceLinkedItems = replaceLinkedItems
        self.preserveTimingAndCover = preserveTimingAndCover
    }
}

/// 妆容日记与不可变历史产品快照持久层契约（M7 / UD-03）。
public protocol LookRepository: Sendable {
    func createLook(_ input: CreateLookInput, nowISO: String) throws -> LookAggregate
    func fetchLook(id: String) throws -> LookAggregate?
    func listActiveLooks() throws -> [LookAggregate]
    func updateLook(id: String, input: UpdateLookInput, nowISO: String) throws -> LookAggregate
}

public final class GRDBLookRepository: LookRepository, Sendable {
    private let database: BeautyBoxDatabase

    public init(database: BeautyBoxDatabase) {
        self.database = database
    }

    public func createLook(
        _ input: CreateLookInput,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601()
    ) throws -> LookAggregate {
        try validateDuration(input.durationMinutes)
        let tagsJson = try encodeTags(input.tags)

        return try database.write { db in
            let look = LookRecord(
                id: input.id,
                name: input.name.trimmingCharacters(in: .whitespacesAndNewlines),
                lookDate: input.lookDate.isoString,
                style: input.style?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmptyString,
                scene: input.scene?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmptyString,
                startedAt: input.startedAt,
                finishedAt: input.finishedAt,
                durationMinutes: input.durationMinutes,
                durationSource: input.durationSource,
                coverAssetId: input.coverAssetId,
                selfRating: input.ratings.selfRating,
                coordinationRating: input.ratings.coordinationRating,
                colorRating: input.ratings.colorRating,
                wearRating: input.ratings.wearRating,
                tagsJson: tagsJson,
                notesPrivate: input.notesPrivate,
                archivedAt: nil,
                deletedAt: nil,
                trashExpiresAt: nil,
                trashScope: nil,
                deleteBatchId: nil,
                createdAt: nowISO,
                updatedAt: nowISO
            )
            try look.insert(db)

            for link in input.linkedItems {
                let snapshotRow = try Self.buildSnapshotRecord(
                    in: db,
                    lookId: look.id,
                    link: link,
                    nowISO: nowISO
                )
                try snapshotRow.insert(db)
            }

            return try Self.assembleAggregate(in: db, look: look)
        }
    }

    public func fetchLook(id: String) throws -> LookAggregate? {
        try database.read { db in
            guard let look = try LookRecord.fetchOne(db, sql: "SELECT * FROM looks WHERE id = ?;", arguments: [id]) else {
                return nil
            }
            return try Self.assembleAggregate(in: db, look: look)
        }
    }

    public func listActiveLooks() throws -> [LookAggregate] {
        try database.read { db in
            let records = try LookRecord.fetchAll(
                db,
                sql: "SELECT * FROM looks WHERE deleted_at IS NULL ORDER BY look_date DESC, created_at DESC;"
            )
            return try records.map { try Self.assembleAggregate(in: db, look: $0) }
        }
    }

    public func updateLook(
        id: String,
        input: UpdateLookInput,
        nowISO: String = BeautyBoxMigrator.utcNowISO8601()
    ) throws -> LookAggregate {
        try validateDuration(input.durationMinutes)
        let tagsJson = try encodeTags(input.tags)

        return try database.write { db in
            guard var look = try LookRecord.fetchOne(db, sql: "SELECT * FROM looks WHERE id = ?;", arguments: [id]) else {
                throw PersistenceError.recordNotFound(entity: "looks", id: id)
            }
            guard look.deletedAt == nil else {
                throw PersistenceError.alreadyInTrash(entity: "looks", id: id)
            }

            look.name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
            look.lookDate = input.lookDate.isoString
            look.style = input.style?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmptyString
            look.scene = input.scene?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmptyString
            if !input.preserveTimingAndCover {
                look.startedAt = input.startedAt
                look.finishedAt = input.finishedAt
                look.durationMinutes = input.durationMinutes
                look.durationSource = input.durationSource
                look.coverAssetId = input.coverAssetId
            }
            look.selfRating = input.ratings.selfRating
            look.coordinationRating = input.ratings.coordinationRating
            look.colorRating = input.ratings.colorRating
            look.wearRating = input.ratings.wearRating
            look.tagsJson = tagsJson
            look.notesPrivate = input.notesPrivate
            look.updatedAt = nowISO

            try look.update(db)

            // 仅当调用方显式请求更新产品列表时才调整关联；否则 100% 保留原有绑定与不可变快照
            if let replacementLinks = input.replaceLinkedItems {
                let existingLinks = try LookProductItemRecord.fetchAll(
                    db,
                    sql: "SELECT * FROM look_product_items WHERE look_id = ?;",
                    arguments: [look.id]
                )
                let existingByItemId: [String: LookProductItemRecord] = Dictionary(
                    existingLinks.compactMap { rec in
                        rec.productItemId.map { ($0, rec) }
                    },
                    uniquingKeysWith: { first, _ in first }
                )

                try db.execute(sql: "DELETE FROM look_product_items WHERE look_id = ?;", arguments: [look.id])

                for link in replacementLinks {
                    if var preserved = existingByItemId[link.productItemId] {
                        // 对于原有关联项：绝不覆盖当时的历史快照，只同步步序与标识
                        preserved.stepKey = link.stepKey
                        preserved.stepOrder = link.stepOrder
                        try preserved.insert(db)
                    } else {
                        let newSnapshot = try Self.buildSnapshotRecord(
                            in: db,
                            lookId: look.id,
                            link: link,
                            nowISO: nowISO
                        )
                        try newSnapshot.insert(db)
                    }
                }
            }

            return try Self.assembleAggregate(in: db, look: look)
        }
    }

    private func validateDuration(_ minutes: Int?) throws {
        if let m = minutes, m < 0 {
            throw PersistenceError.invalidLookDuration(m)
        }
    }

    private func encodeTags(_ tags: [String]) throws -> String? {
        let cleaned = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return nil }
        let data = try JSONEncoder().encode(cleaned)
        return String(data: data, encoding: .utf8)
    }

    private static func decodeTags(_ json: String?) -> [String] {
        guard let json, let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data)
        else {
            return []
        }
        return decoded
    }

    private static func buildSnapshotRecord(
        in db: Database,
        lookId: String,
        link: LookItemLinkInput,
        nowISO: String
    ) throws -> LookProductItemRecord {
        guard let itemRecord = try ProductItemRecord.fetchOne(
            db,
            sql: "SELECT * FROM product_items WHERE id = ?;",
            arguments: [link.productItemId]
        ) else {
            throw PersistenceError.recordNotFound(entity: "product_items", id: link.productItemId)
        }
        guard itemRecord.deletedAt == nil else {
            throw PersistenceError.cannotLinkTrashedItem(itemId: itemRecord.id)
        }
        guard let prodRecord = try ProductRecord.fetchOne(
            db,
            sql: "SELECT * FROM products WHERE id = ?;",
            arguments: [itemRecord.productId]
        ) else {
            throw PersistenceError.recordNotFound(entity: "products", id: itemRecord.productId)
        }

        let aggregate = try GRDBProductRepository.assembleAggregate(in: db, productRecord: prodRecord)
        let categoryPath = try buildCategoryPathSnapshot(in: db, leafCategory: aggregate.category)
        let domainItem = try itemRecord.toDomainItem()
        let specSnapshot = buildSpecSnapshot(product: aggregate.product, item: domainItem)

        return LookProductItemRecord(
            id: UUID().uuidString.lowercased(),
            lookId: lookId,
            productItemId: itemRecord.id,
            stepKey: link.stepKey,
            stepOrder: link.stepOrder,
            productNameSnapshot: aggregate.product.name,
            brandNameSnapshot: aggregate.brand?.name,
            shadeSnapshot: aggregate.product.shade,
            categorySnapshot: categoryPath,
            specSnapshot: specSnapshot,
            createdAt: nowISO
        )
    }

    private static func buildCategoryPathSnapshot(in db: Database, leafCategory: CategoryRecord) throws -> String {
        var names: [String] = [leafCategory.name]
        var currentParentId = leafCategory.parentId
        var guardDepth = 0
        while let parentId = currentParentId, guardDepth < 8 {
            guardDepth += 1
            guard let parent = try CategoryRecord.fetchOne(
                db,
                sql: "SELECT * FROM categories WHERE id = ?;",
                arguments: [parentId]
            ) else {
                break
            }
            names.insert(parent.name, at: 0)
            currentParentId = parent.parentId
        }
        return names.joined(separator: "/")
    }

    private static func buildSpecSnapshot(product: Product, item: ProductItem) -> String? {
        var parts: [String] = []
        if let power = item.lensPower {
            if let side = item.lensEyeSide, side != .unspecified {
                parts.append("\(power) (\(side.displayName))")
            } else {
                parts.append(power)
            }
        } else if let side = item.lensEyeSide, side != .unspecified {
            parts.append(side.displayName)
        }

        if let spec = product.spec {
            if let val = spec.value {
                parts.append("\(val.description)\(spec.unit.rawValue)")
            } else {
                parts.append(spec.unit.rawValue)
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func assembleAggregate(in db: Database, look: LookRecord) throws -> LookAggregate {
        let items = try LookProductItemRecord.fetchAll(
            db,
            sql: "SELECT * FROM look_product_items WHERE look_id = ? ORDER BY step_order ASC, created_at ASC;",
            arguments: [look.id]
        )
        return LookAggregate(
            look: look,
            linkedItems: items,
            tags: decodeTags(look.tagsJson)
        )
    }
}

private extension String {
    var nilIfEmptyString: String? {
        isEmpty ? nil : self
    }
}
