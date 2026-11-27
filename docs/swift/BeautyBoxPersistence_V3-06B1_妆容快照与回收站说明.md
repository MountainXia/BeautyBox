# 妆匣 BeautyBox — `BeautyBoxPersistence`（V3-06B1）妆容快照、7 天回收站与媒体引用边界说明

- **版本基线**：`V3.1-Frozen`（严格对齐 [ADR-0002 M3/M7](file:///home/xianggujiang/projects/BeautyBox/docs/adr/0002-m1-to-m10-product-decisions.md)、[0001_schema_v1.sql](file:///home/xianggujiang/projects/BeautyBox/database/migrations/0001_schema_v1.sql) 与 [beautybox_db.py](file:///home/xianggujiang/projects/BeautyBox/database/python/beautybox_db.py)）
- **所属模块**：[ios/BeautyBoxPersistence](file:///home/xianggujiang/projects/BeautyBox/ios/BeautyBoxPersistence/Package.swift)
- **前置参考**：[V3-06A 持久化层说明](file:///home/xianggujiang/projects/BeautyBox/docs/swift/BeautyBoxPersistence_V3-06A_持久化层说明.md)

---

## 一、`V3-06B1` 新增记录与事务仓储

| 组件 | 覆盖表与契约 | 核心数据安全语义 | 对应测试 |
| --- | --- | --- | --- |
| [LookRecord.swift](file:///home/xianggujiang/projects/BeautyBox/ios/BeautyBoxPersistence/Sources/BeautyBoxPersistence/Records/LookRecord.swift) & [LookRepository.swift](file:///home/xianggujiang/projects/BeautyBox/ios/BeautyBoxPersistence/Sources/BeautyBoxPersistence/Repositories/LookRepository.swift) | `looks`、`look_product_items` | 四项选填评分（`NULL` 或 `1...5` 整数，拒绝 0/越界）；单事务建档关联实际 `ProductItem` 并冻结 5 项历史快照（名称、品牌、色号、完整分类路径、规格及左右眼美瞳度数）；禁止关联已入回收站实物；再编辑保留原有绑定快照；父产品改名或彻底删除（外键 `SET NULL`）后历史快照仍完整可读。 | [LookSnapshotTests.swift](file:///home/xianggujiang/projects/BeautyBox/ios/BeautyBoxPersistence/Tests/BeautyBoxPersistenceTests/LookSnapshotTests.swift) |
| [MediaReferenceModels.swift](file:///home/xianggujiang/projects/BeautyBox/ios/BeautyBoxPersistence/Sources/BeautyBoxPersistence/Records/MediaReferenceModels.swift) & [TrashAndMediaReferenceRepository.swift](file:///home/xianggujiang/projects/BeautyBox/ios/BeautyBoxPersistence/Sources/BeautyBoxPersistence/Repositories/TrashAndMediaReferenceRepository.swift) | `products`、`product_items`、`looks`、`product_usage_logs`、`media_assets`、`app_settings` | 完整 7 天回收站（`direct` / `cascade_with_product`、`delete_batch_id` 批次隔离、顶层去重展示、原 UUID 不并档恢复、防误复活早先单删子件、孤儿及待确认父产品恢复拦截、7 天期限精确判断）；彻删严格按外键安全序并在提交前检验 5 处全库图片引用归零后原子写入 `pending_media_cleanup_queue`（与 Python 兼容）。 | [TrashAndMediaReferenceTests.swift](file:///home/xianggujiang/projects/BeautyBox/ios/BeautyBoxPersistence/Tests/BeautyBoxPersistenceTests/TrashAndMediaReferenceTests.swift) |

---

## 二、明确推迟至 `V3-06B2` 的边界（本轮严禁提前实施）
1. 真实 iOS 沙盒 `MediaStore`（图片落盘、压缩/缩略图、物理文件删除执行器、重试写回 `pending_media_cleanup_queue` 与启动孤儿文件对账）。
2. 日常/持妆/护肤/配置表持久层（`wear_reviews`、`product_usage_logs`、`skin_diaries`、`skin_diary_photos`、`routines`、`routine_steps`、`routine_step_products`、`routine_logs`、`routine_log_items`、`app_settings` 通用读写、`backup_manifests`）。
3. 任何 SwiftUI 页面与真机/模拟器集成（归属 Phase 3 及 Mac/Xcode 验证）。
