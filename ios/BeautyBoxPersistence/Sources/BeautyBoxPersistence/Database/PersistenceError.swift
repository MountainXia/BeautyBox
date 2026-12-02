import Foundation

/// 持久化层、Migration 校验及 Repository 操作错误。
public enum PersistenceError: Error, Equatable, Sendable, LocalizedError {
    case foreignKeysNotEnabled
    case downgradeNotAllowed(currentVersion: Int, maxSupportedVersion: Int)
    case nonSequentialMigrationVersion(expected: Int, actual: Int)
    case checksumMismatch(version: Int, migrationKey: String, expected: String, actual: String)
    case migrationExecutionFailed(version: Int, migrationKey: String, message: String)
    case sqlScriptNotFound(String)
    case recordNotFound(entity: String, id: String)
    case categoryDisallowsDirectProduct(categoryId: String, categoryName: String)
    case invalidStoredValue(table: String, column: String, value: String)
    case deleteRestricted(entity: String, id: String, reason: String)
    case itemProductMismatch(itemId: String, productId: String)
    case alreadyInTrash(entity: String, id: String)
    case notInTrash(entity: String, id: String)
    case parentInTrashRequiresConfirmation(itemId: String, parentProductId: String)
    case cannotRestoreOrphanItem(itemId: String, parentProductId: String)
    case invalidLookRating(field: String, value: Int)
    case invalidLookDuration(Int)
    case cannotLinkTrashedItem(itemId: String)
    case cannotLinkUnavailableItem(itemId: String)
    case invalidTimestampFormat(String)
    case computedExpiryChanged
    case itemDoesNotBelongToLensCategory
    case trashEntryChanged
    case trashEntryExpired

    public var errorDescription: String? {
        switch self {
        case .foreignKeysNotEnabled:
            return "SQLite 外键约束未能成功启用（PRAGMA foreign_keys != 1）"
        case .downgradeNotAllowed(let current, let maxSupported):
            return "禁止数据库降级：当前库版本 v\(current) 高于应用支持上限 v\(maxSupported)"
        case .nonSequentialMigrationVersion(let expected, let actual):
            return "迁移版本号不连续：期望 v\(expected)，实际为 v\(actual)"
        case .checksumMismatch(let version, let key, let expected, let actual):
            return "Migration v\(version) (\(key)) SHA-256 校验和不匹配（期望 \(expected)，实际 \(actual)）"
        case .migrationExecutionFailed(let version, let key, let message):
            return "Migration v\(version) (\(key)) 执行失败并已回滚：\(message)"
        case .sqlScriptNotFound(let path):
            return "未找到 SQLite 脚本文件：\(path)"
        case .recordNotFound(let entity, let id):
            return "未找到 \(entity) 记录（id=\(id)）"
        case .categoryDisallowsDirectProduct(let id, let name):
            return "分类「\(name)」(\(id)) 不允许直接挂载产品，请选择允许直选的二级或三级叶子分类"
        case .invalidStoredValue(let table, let column, let value):
            return "数据库字段值无效（\(table).\(column)=\(value)）"
        case .deleteRestricted(let entity, let id, let reason):
            return "无法删除 \(entity)(\(id))：\(reason)"
        case .itemProductMismatch(let itemId, let productId):
            return "实物 \(itemId) 不属于此产品 \(productId)"
        case .alreadyInTrash(let entity, let id):
            return "记录已在回收站中（\(entity).\(id)）"
        case .notInTrash(let entity, let id):
            return "记录不在回收站中，无法恢复（\(entity).\(id)）"
        case .parentInTrashRequiresConfirmation(let itemId, let parentId):
            return "实物(\(itemId))所属产品(\(parentId))当前也在回收站中，需确认连同恢复父产品后再恢复"
        case .cannotRestoreOrphanItem(let itemId, let parentId):
            return "所属产品(\(parentId))已彻底销毁，禁止将实物(\(itemId))恢复为无父孤儿记录"
        case .invalidLookRating(let field, let value):
            return "妆容评分 \(field) 必须为 1...5 的整数或留空，实际为：\(value)"
        case .invalidLookDuration(let value):
            return "妆容耗时不能为负数：\(value)"
        case .cannotLinkTrashedItem(let itemId):
            return "不能将已进入回收站的实物(\(itemId))关联到妆容记录"
        case .cannotLinkUnavailableItem:
            return "所选实物已用完或归档。请返回选件页面重新选择。"
        case .invalidTimestampFormat(let raw):
            return "时间戳格式无效（需 ISO-8601）：\(raw)"
        case .computedExpiryChanged:
            return "系统推算到期日已变更，请关闭后重新打开确认页面。"
        case .itemDoesNotBelongToLensCategory:
            return "当前产品分类不支持记录美瞳单盒信息。"
        case .trashEntryChanged:
            return "回收站记录已变更，请刷新并重新选择。"
        case .trashEntryExpired:
            return "这条记录的 7 天恢复期已结束。"
        }
    }
}
