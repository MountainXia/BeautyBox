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

### V3 当前交接 · 2026-11-30

原生可恢复基线 `47f3bd4` 已由远端核验。Linux CI 成功，Xcode 模拟器作业退出 65，需构建步骤明细定位。[CI 记录](https://github.com/MountainXia/BeautyBox/actions/runs/46369328325)。UI worktree 的两个提交已进入集成分支，Product 和 Media 的临时补丁已接收，两处原隔离目录保持干净。GitHub 运维检查点为 `ops/handoff-and-backup-check@b6572dd`。本轮安全检查点 `1fd7ddc` 完成同款美瞳效期重算，阻止缺库时误清照片和编辑时隐式清空美瞳资料。Linux Core 15、Persistence 18、SQLite 20、原型 9 通过。

| 任务 | 状态、负责人、前置和接手方法 |
|---|---|
| V3-OPS 恢复与巡检 | 最高优先级，Codex，集成 worktree 自 47f3bd4 继续。用户级 30 分钟定时器已启用并手动运行，系统日志可读。统一巡检脚本及集成分支最新提交作为本地恢复点。原工作区保留个人资料。公开远端新推送等待可见性确认。 |
| V3-EE 协作接力 | Codex 调用，ee 审查。官方 agy 1.5.20 无头探针通过，首次媒体审查超时，第二次响应格式校验失败。第三次使用 Gemini 3.8 Flash Low 完成真实 DisplayCurrencyRepository 审查并通过 JSON 校验，报告零发现，CLI 返回 11,980 tokens。独立写入和额度中断自动接力尚未实测；账号额度和计费余额暂无可靠程序化来源。常规业务优先交给 ee，独占 worktree 与已验证提交是接手前提。 |
| M1 首个安装版 | GitHub Xcode 模拟器构建已通过（7d9e5cb），App、测试目标和本地 Swift 包统一按 runner 架构编译。真机签名和设备安装待验证。 |
| M2 实物闭环 | 新增、编辑、列出、搜寻、金额和封面代码已接通。表单已支持分别填写生产日期、保质期、包装到期、开封日期与 PAO，本地事务回滚与重开测试通过。实物详情已接入开封、用完、恢复、退回未开封及独立重置。开封 PAO 与状态原子保存、无效参数回滚和确认门槛通过 Linux 回归。新增模拟器验收覆盖开封、取消标记已用完、确认标记及重启读回，已在 acee805 通过。用户确认到期日及重启读回已通过模拟器（c88519f）。三级分类筛选、搜索直达及美瞳周期筛选已通过模拟器（338df6b）。妆匣封面缩略图重启读回已通过模拟器（7589028）。同款新增及独立编辑多件实物已通过模拟器（a15164b）。美瞳单盒眼别、度数、批号及左右眼配对展示已通过模拟器（b09676f）。安全减量已通过模拟器（02c91de），下一项为 V3-11 妆容日记。XCUITest 已通过新增、编辑、系统照片导入和重启后读回色号与封面（de07f20）。iPhone 离线链路待真机验收。 |
| M3/M4 | M2 稳定后可接手。按下表和原路线图确认原生差距。 |

### 原生阶段检查点

2026-11-30。原生 Goals 已创建并保持活跃。ee 有一次 Gemini 4 Carbon Low 限时审查成功，后续相册审查要求重新认证。用户级 Git 巡检仍在运行，无自动 ee 开发接力进程。

Xcode 曾同时请求 x86_64 与 arm64，而 Swift Package 产物只有 arm64。CI 统一采用 runner 架构后，App 和 UI 测试均已成功编译。验收提交 `de07f20` 的 Linux 回归、包解析、Xcode 编译和完整 XCUITest 均通过。测试通过截图定位 CI 投放的合成照片，在系统 PhotosPicker 中实际选择，终止并重启 App 后再次核对产品色号与封面。

[通过的完整 CI](https://github.com/MountainXia/BeautyBox/actions/runs/46407453031) · [通过的 XCUITest 作业](https://github.com/MountainXia/BeautyBox/actions/runs/46407453031/job/141809373931)

2026-12-01 的产品生命周期检查点为 `acee805`。Linux 的 63 项回归和 Xcode 模拟器测试通过。测试执行开封、取消用完、确认用完、导入照片与重启后读回状态、色号和封面。恢复与重置已有 Core 与持久化规则覆盖，界面入口仍待单独设备验收。截图预览导出已从标准工作流移除，CI 只保留验收与失败诊断。[生命周期验收](https://github.com/MountainXia/BeautyBox/actions/runs/46559863244)

2026-12-01 已用 Xcode 构建适用于 iPhone 真机的 arm64 Release 自签包。产物验证了设备平台、冻结 V1 SQL 资源以及 IPA 压缩完整性，附 SHA-256 校验文件。不需要项目方上传 Apple 签名凭据。由用户在 Windows/Linux 使用自己的 Apple 账户完成七天自签与设备授权，安装和离线操作尚待真机验收。[真机包构建](https://github.com/MountainXia/BeautyBox/actions/runs/46563481079) · [IPA 与校验文件](https://github.com/MountainXia/BeautyBox/actions/runs/46563481079/artifacts/15446612393)

2026-12-01 的用户确认到期日检查点为 `c88519f`。产品详情支持手动填写或采纳系统推算。确认日期、确认时间和输入指纹在单次事务中写入现有 SQLite V1 字段。Linux 的 63 项回归通过，验证 PAO 修改后保留已确认的日期、提示复核，以及拒绝采纳已变化的推算结果。Xcode 编译及完整 XCUITest 通过，验收包含手动确认后重启读回日期，以及已有的新增、编辑、状态和照片流程。采纳推算已通过持久化自动化测试，界面采纳和真机安装仍待实机验收。[到期日验收](https://github.com/MountainXia/BeautyBox/actions/runs/46567690683)

2026-12-01 的 V3-09 妆匣筛选检查点为 `338df6b`。分类选择支持逐级浏览和搜索直达，父分类包含其下级产品。美瞳周期选项从当前分类范围内已保存的产品档案动态生成，使用既有 `replacement_cycle_code`。产品搜索与分类、周期条件可叠加。Linux 63 项回归、Xcode 编译和两条模拟器测试通过，新增测试用真实保存的口红、日抛和月抛记录验证父类包含子类、叶子类搜索直达、周期筛选和清除筛选。没有数据库迁移，仍待 iPhone 验收。[妆匣筛选验收](https://github.com/MountainXia/BeautyBox/actions/runs/46588708434)

2026-12-01 的 V3-09 列表缩略图检查点为 `7589028`。妆匣与首页提醒列表复用本地封面缩略图，导入或更换封面后刷新，无图或图片不可读时显示占位。Linux 63 项回归和两项模拟器测试通过，包含导入封面后重启并核对妆匣缩略图。没有数据库迁移。两张预览来自 CI 中的原生 App，使用合成测试数据。[妆匣筛选截图](testing/native-preview-7589028/inventory-filter.png) · [确认到期日截图](testing/native-preview-7589028/expiry-confirmation.png) · [标准 CI](https://github.com/MountainXia/BeautyBox/actions/runs/46592240723)

2026-12-01 的 V3-10 多件实物检查点为 `a15164b`。产品详情点加号会为同一主档新增一件未记录实物，沿用默认币种，以实际持有件数和品类单位更新详情。现有每件编辑入口分别保存各自的价格和日期。同秒新增以插入顺序排列。Linux 64 项回归、Xcode 编译及三项模拟器测试通过，覆盖给已开封且有价格的同款新增第二件、编辑第二件价格并重启核对两件的独立价格和状态。没有 SQLite 迁移。预览照片已转为像素一致的 PNG，以匹配现有检查脚本，先前固定提交的图片链接已复核可用。[多件实物验收](https://github.com/MountainXia/BeautyBox/actions/runs/46595482437)

2026-12-01 的 V3-10 美瞳单盒检查点为 `b09676f`。美瞳详情支持分别编辑每盒的眼别、选填度数和批号，并并排展示当前持有的左右眼度数。配对展示使用已有领域引擎，单盒始终各自存储。本地事务只更新目标盒的眼别、度数、批号和更新时间。Linux 65 项回归、Xcode 编译及三项模拟器测试通过，覆盖双度数拦截、非美瞳及回收站记录保护、两盒分别保存与重启后读回配对。没有 SQLite 迁移，待 iPhone 实测。[美瞳单盒验收](https://github.com/MountainXia/BeautyBox/actions/runs/46600149370)

2026-12-01 的 V3-10 安全减量检查点为 `02c91de`。快捷减量在同一事务中检查资料与历史引用，仅将最近新增的合格空白件移入 7 天回收站。没有合格空白件时须先明确选件并确认操作，使用中实物可选择标记为已用完。Linux 66 项回归与 GitHub 标准 CI 均通过，覆盖同秒空白件顺序、零元价格和日期保护、妆容/使用流水/日常关联保护、指定件移入回收站后的历史妆容快照与原 ID 恢复，以及模拟器上的选件、取消和移入回收站。没有 SQLite 迁移。回收站管理与恢复页面留待 V3-13。 [安全减量验收](https://github.com/MountainXia/BeautyBox/actions/runs/46604591777)

### 网页到原生对应

冻结 PRD/原型已定义下列体验，正式验收仍以 PRD 为准。集成提交的 Linux 回归验证了 Core 与数据库，原生列涉及的界面和设备能力均需 Mac/Xcode 实测。

| 功能 | 网页或冻结设计 | Swift / SQLite / Repository | iOS 剩余 |
|---|---|---|---|
| 首页、妆匣、搜索、产品及实物 | 原型已有 | 原子保存、筛选基础、币种统计及初始化已测试 | 五 Tab、首页及基础列表/详情/表单已编码，三级分类筛选和搜索直达已通过模拟器，封面缩略图和重启读回已通过模拟器，设备验收待做 |
| 生命周期、效期、美瞳 | 原型已有 | Core 状态与日期、单盒和周期规则已测试 | 状态动作已接入详情，开封、用完、取消和重启已通过模拟器，确认日期已接入详情，美瞳周期筛选、单盒编辑与左右眼配对展示已通过模拟器，减量保护已接入并通过模拟器 |
| 导入、封面 | 原型已有 | 文件事务、清理队列与共享引用保护已测试 | 已编码私有照片和缩略图，需 Xcode 验证系统选图与重启 |
| 妆容、快照、回收站 | 原型已有 | 妆容快照及删除恢复批次已测试 | 妆容编辑、关联和回收站界面，彻删和图像联动验收 |
| 日常、持妆 | 原型已有 | SQLite 已建表 | 完整 Repository 和界面 |
| 备份、恢复、导出、订阅 | 以冻结 PRD 和 ADR 为准 | 有备份结构约定，原生端到端服务待做 | 一致性备份、安全恢复、导出、可选 iCloud、StoreKit 2 |
| iPhone 与上架 | 已定义验收要求 | Linux 仅验证可移植层 | Xcode、签名、设备安装与真机隐私/权限、发布资料 |

M1 在拿到可用 Xcode 构建和签名后安排首轮安装。M2 包含一轮独立的数据保护审查与设备回归。M3 取决于妆容、持妆/日常和回收站三个开发验收批次，M4 再增加数据主权和商业化。Xcode 模拟器构建已通过，当前缺少 iPhone 签名和安装渠道。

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
