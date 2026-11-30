# 妆匣 BeautyBox 当前待办与决策清单（V3.1 正式冻结版）

- **版本**：V3.1-Persistence-V306B1-Verified（2026-11-27 `V3-06B1` 同步）
- **决策口径来源**：[docs/adr/0002-m1-to-m10-product-decisions.md](file:///home/xianggujiang/projects/BeautyBox/docs/adr/0002-m1-to-m10-product-decisions.md)
- **当前状态摘要**：**`UD-01`～`UD-04` 全部已由用户正式确认（待决策清零）**；**`V3-03` 目录隔离、`V3-04` SQLite Schema V1（20/20）、`V3-05` `BeautyBoxCore`（15/15）、`V3-06A` GRDB 基础持久层及 `V3-06B1` 妆容快照/7 天回收站/媒体引用队列（12/12）均已通过本机验收**；尚未启动 `V3-06B2`（真实 `MediaStore` 文件删除/日常表仓储）与 SwiftUI 编码，iOS 工程集成仍**需 Mac/Xcode 实测**。

---

## 当前交接 · 原生核心产品管理批次

基线 df99978，集成分支 codex/native-core。原工作区保留给 ee，禁止读取或传输个人测试文档。当前执行顺序以本节为准。下方原任务队列保留 B1 验收时的记录。

| 任务 | 负责方 / 文件范围 | 验收 |
|---|---|---|
| 协作与质控 | Codex / scripts、工作流、开发文档 | 全量 Linux 回归与冻结检查。ee 登录后执行一次结构化只读审查并校验返回。 |
| A/C | Codex / iOS App、Xcode 工程 | 五 Tab 启动，Bundle 建库，首页、列表、详情和表单读写同一私有数据库。 |
| B | Codex 后备实施 / 产品仓储和测试 | 主档与实物原子写入、失败回滚、历史数据保留。 |
| D | Codex 后备实施 / 媒体仓储和测试 | 替换失败补偿、共享引用保护、重启对账。 |
| E | Codex 集成、用户设备配合 | 离线新增、编辑、添加照片、结束进程、重启读回。 |

本机已安装官方 agy 1.5.20。初次无文件探针要求 Google 登录，套餐与额外费用待本人核实。Google 交叉审查与 Apple 平台验证需分别记录实际结果。

## 一、已确认与冻结生效事项（全部锁定，停止反复讨论）

### 1.1 历史原则与核心规则（`已确认`）
1. **核心体验与隐私底线**：「简单为主，精细可选」、纯本地无账号无登录、沙盒私有存储、离线可用、自愿 iCloud 备份、导出/恢复零付费墙。
2. **TASK02.1 浏览器原型正式冻结**：提交 `f6752ac` / 标签 `v0.2-task02.1-frozen`，原型保持只读。
3. **M6 有效期不猜测与 `min()` 双约束**：禁按分类硬猜效期；已开封后双侧均有数据时取 `min(未开封截止日, 开封+PAO)`。
4. **M7 妆容四项评分全部选填**：允许 0～4 项留空存真 `NULL`，绝不记 0 分且排除在均分外。

### 1.2 本轮用户正式拍板落地（原 `UD-01`～`UD-04` 已全部转为 `已确认`）
5. **`UD-01` 三级分类体系与五类迁移字典（`已确认`）**：经过校准拆正（`护足霜`/`颈霜`、`底油/亮油/封层` + `指缘油/护甲精华`、`定型喷雾`/`发蜡/发泥`/`弹力素`、`指甲剪/死皮剪/搓条`/`美甲光疗灯`、`化妆棉/棉签`/`吸油面纸`）、名称修正（`爽肤水/保湿水`）、去除单子级膨胀后的 **9 一级 + 45 二级 + 93 三级（147 节点）** 正式冻结，含五类准确旧版映射与 `replacement_cycle_code` 单源周期。
6. **`UD-02` 美瞳主档与单盒 `ProductItem` 粒度（`已确认`）**：同款同系列共用 `Product`；**单条 `ProductItem` 严格对应 1 盒独立包装实物**，仅存自身单一 `lens_power` 与 `lens_eye_side`（`left`/`right`/`both`/`unspecified`），不强填专业参数、不同盒不误合并；左右眼成对展示由 UI/上层关联实现。
7. **`UD-03` 7 天本地软删除回收站（`已确认`）**：正式启用完整 7 天回收站架构——区分 `direct` / `cascade_with_product` 作用域与批次恢复（不误复活旧删子件）、保持原 UUID 且绝不自动合并、保历史妆容快照、7 天到期及主动彻删均走单事务安全顺序，照片仅在全库有效引用全部归零后删磁盘，包含父级已删等完整异常兜底。
8. **`UD-04` 首页多币种展示（`已确认`）**：首页弱化一行展示自选主币种，其余币种入多币种明细弹窗，底层独立存算且禁无授权汇率换算；具体 UI 排版随迭代优化，不阻塞建表。

### 1.3 已随基线统一冻结的推荐工程方案（`推荐定稿` 冻结生效）
9. **M1 `is_custom_name` 命名保护**：`品牌+叶子品类(+色号)` 建议名，不拼规格数量，恢复全量透传。
10. **M2/M9 生命周期四态与 `idle` 证据分流兼容**：核心四态 `unrecorded/unopened/in_use/finished`；废弃 **`idle`** 严格按开封/使用证据分流（有证据迁 `in_use`，无证据迁 `unrecorded + pending_idle_review` 待人工核对并全留迁移日志）；独立红色确认重置保留生产/保质期原始参数与历史关联；弹窗取消零部分保存。
11. **M5 规格与数量分离**：规格（`ml/g/片/支/枚/其他`）归主档；数量=活跃单件计数；减件禁盲删有日期/关联实物。
12. **M6 四层日期模型与工具豁免**：`raw_input / system_computed / user_confirmed / display_result` 解耦；强校 `opened_date >= mfg`；工具器械豁免刺眼告警。
13. **M7 整数 1～5 星级与单选预设风格/场景**：多氛围关键词走 `tags`；再编辑保原图与关联。
14. **M10 混合分层属性模型**：核心列 + `product_lens_profiles` + 版本化低频 JSON（严禁 EAV）。

---

## 二、待用户决策事项

**当前待用户决策数量：0 项。**
（注：唯一留存的运行时数据迁移待处理场景为**老旧数据中无任何开封/使用证据的 `idle` 或缺失二级的未知旧分类记录**——该类记录已纳入 `V3-04` 迁移器的自动待确认清单机制，在用户导入旧数据时于 App 内就地核对，不再阻塞 V3.1 产品基线冻结与 SQLite 建表。）

---

## 三、当前进度与下一步可执行队列

1. **`V3-03` 与 `V3-04`（已完成并最终补强通过）**：已于独立目录 `database/` 落地 `0001_schema_v1.sql`（22 张表 + 3 个完整性触发器）、`0001_categories_v1.sql`（147 节点分类种子）、事务校验和 Migration 与 20/20 通过的 `test_schema_v1.py`（原型 `prototype/` 保持只读冻结）。
2. **`V3-05`（已完成本机 Linux Swift 6.4.3 编译与单测；iOS 真机/模拟器集成需 Mac 实测）**：已落地 [ios/BeautyBoxCore](file:///home/xianggujiang/projects/BeautyBox/ios/BeautyBoxCore/Package.swift) 与 [BeautyBoxCore_V3-05_领域核心说明.md](file:///home/xianggujiang/projects/BeautyBox/docs/swift/BeautyBoxCore_V3-05_领域核心说明.md)。
3. **`V3-06A` 与 `V3-06B1`（已完成本机 Linux GRDB 7.12.0 编译与真实 SQLite 12/12 测试；iOS 集成需 Mac 实测）**：已落地 [ios/BeautyBoxPersistence](file:///home/xianggujiang/projects/BeautyBox/ios/BeautyBoxPersistence/Package.swift)、[V3-06A 说明](file:///home/xianggujiang/projects/BeautyBox/docs/swift/BeautyBoxPersistence_V3-06A_持久化层说明.md) 与 [V3-06B1 说明](file:///home/xianggujiang/projects/BeautyBox/docs/swift/BeautyBoxPersistence_V3-06B1_妆容快照与回收站说明.md)。
4. **`V3-06B2`（未开始 — 下一目标，真实沙盒删图需 Mac/Xcode 实测）**：`MediaStore` 沙盒图片文件读写/压缩/物理删图重试执行器/孤儿对账及日常表（`wear_reviews`/`product_usage_logs`/`skin_diaries`/`routines`）Repository。
5. **`V3-07`～`V3-20`（未开始）**：SwiftUI 五 Tab 原生页面、备份导出、白名单图片分享、StoreKit 2 订阅及 Mac/Xcode 真机发布。

---

## 四、暂缓与已废弃清单（严格隔离范围）

### 4.1 明确暂缓（`暂缓` — V1 不做）
1. 外链分享后端服务与好友评分（原 `TASK 16` 架构评估另案处理，V1 只做纯本地白名单图片分享）。
2. 通用用户自定义分类树编辑器（V1 先稳定内置 9+45+93 预设树，基于 `is_system=0` 预留未来扩展）。
3. 扫码识条码/批号自动联网校验库（V1 纯离线优先）。
4. 多设备 CloudKit 实时并发同步（V1 先落实自愿 `.beautyboxbackup` 备份与安全恢复）。
5. StoreKit 2 免费额度数值与月/年/买断具体定价（保持配置化，`V3-17` 阶段再定）。

### 4.2 明确废弃（`已废弃` — 禁止使用）
1. `product_items.status = 'idle'`（闲置）：已废弃，强制按证据分流迁移并留存迁移日志。
2. **单盒 `ProductItem` 同时携带 `left_eye_power` + `right_eye_power` 的旧方案**：已废弃，改为单盒 `lens_power` + `lens_eye_side`。
3. `products.cover_asset_id` 冗余列：已废除，以 `product_photos.is_cover = 1` 为唯一封面真相源。
4. 原 V2.0“仅 6 大类 24 小类”及“仅靠单列 `deleted_at` 实现回收站”的简陋口径。
5. “按分类硬猜未开封/PAO”及“日抛/月抛分类与属性双写”。
