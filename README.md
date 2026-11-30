# 妆匣 BeautyBox（V3.1）

**妆匣 BeautyBox** 是一款面向个人的 **本地优先、无账号、可自主备份** 的 iPhone 原生美妆资产管理与妆容记录应用，帮助用户管理拥有的美妆产品、购买/开封/到期信息、妆容照片、实际使用的产品实例与持妆体验。

> 核心原则：无注册登录墙、数据默认保存在本机 App 私有空间、核心功能完全离线可用、iCloud 备份默认关闭且仅由用户主动触发、订阅到期不锁定或删除已有数据。

---

## 开发与交接

当前状态及接手入口见 [待办清单](docs/BeautyBox_当前待办与决策清单.md)，产品以 [V3.1 规格](docs/BeautyBox_产品需求规格说明书_V3.0.md) 为准，依赖顺序见 [路线图](docs/BeautyBox_新版开发路线图_V3.0.md)。下方 V2 文档用于查阅历史。

Linux 加载 Swift 环境后从仓库运行 `bash scripts/test-all.sh`。GitHub 的 BeautyBox native checks 工作流在公开仓库的集成分支推送时使用标准 Linux 和 macOS runner 回归并启动模拟器。手动运行时请先核对额度。

## 核心功能概览

- **首页**：持有件数、累计购买金额、临期提醒、分类分布、最近妆容与快捷新增。
- **妆匣**：产品主档案（`Product`）与实际持有实例（`ProductItem`）分离管理，支持多瓶/多批次独立记录购买信息、开封日期、PAO、系统推算与人工确认到期日、剩余量与归档。
- **妆容与持妆**：记录妆容照片、耗时、风格/场景与自评，关联真实使用的 `ProductItem` 并保留历史快照；支持刚完成及 2/4/6/8 小时或自定义时间点的持妆照片与主观表现追踪。
- **日常**：产品使用日志、早晚/每周/自定义护肤流程与主观肌肤日记（仅作个人记录，不构成医疗诊断）。
- **数据管理与分享**：支持本地自动保存、`.beautyboxbackup` 一致性备份与安全点恢复（iCloud 默认关闭）、JSON/CSV 与照片 ZIP 导出（对免费用户开放），以及脱敏字段可控的分享图片生成。
- **会员订阅**：基于 StoreKit 2 提供购买、恢复购买与状态管理，无需自建账号。

---

## 文档目录索引

| 文件 | 说明 |
| --- | --- |
| [`AGENTS.md`](./AGENTS.md) | 妆匣 BeautyBox 长期开发规则（核心原则、数据/隐私规则、开发纪律、环境限制与汇报规范） |
| [`docs/adr/0001-architecture-decisions.md`](./docs/adr/0001-architecture-decisions.md) | ADR-0001：正式技术架构、iCloud 备份包方案、分享边界、数据库补充、多币种口径与汇报规范决策 |
| [`docs/01_产品需求设计_V2.0.docx`](./docs/01_%E4%BA%A7%E5%93%81%E9%9C%80%E6%B1%82%E8%AE%BE%E8%AE%A1_V2.0.docx) | V2.0 产品定位、架构决策、业务规则、隐私权限、iCloud 与非目标验收标准 |
| [`docs/02_数据库设计_V2.0.docx`](./docs/02_%E6%95%B0%E6%8D%AE%E5%BA%93%E8%AE%BE%E8%AE%A1_V2.0.docx) | SQLite 表结构、ER 关系、约束索引、`.beautyboxbackup` 备份格式与迁移策略 |
| [`docs/03_界面原型说明_V2.0.docx`](./docs/03_%E7%95%8C%E9%9D%A2%E5%8E%9F%E5%9E%8B%E8%AF%B4%E6%98%8E_V2.0.docx) | 五 Tab 信息架构、关键页面字段、弹窗与异常状态、原型验收路径 |
| [`docs/04_开发计划与AI指令_V2.0.docx`](./docs/04_%E5%BC%80%E5%8F%91%E8%AE%A1%E5%88%92%E4%B8%8EAI%E6%8C%87%E4%BB%A4_V2.0.docx) | 设备工作流、技术建议、TASK 00–17 分阶段任务、M0–M5 里程碑与待确认事项 |

---

## 开发环境与工作流说明

- **目标平台与技术栈**：iOS 原生（Swift + SwiftUI，Feature 模块化 + MVVM + Repository），本地数据库确定采用 SQLite + GRDB，内购使用 StoreKit 2，V1 采用用户主动导出/恢复 `.beautyboxbackup` 备份包与图片分享方案。
- **当前前期开发阶段（Windows / Linux + iPhone）**：
  - 可在本机完成：需求与 ADR 固化、浏览器可点击原型（供 iPhone Safari 测试）、SQLite Schema 与迁移脚本设计、自动化逻辑与数据校验测试、Swift 源码编写。
  - **环境限制**：Windows / Linux 环境无 Apple Xcode、iOS Simulator 与代码签名工具链，无法在本机执行 iOS 工程编译、Archive 打包、StoreKit 沙盒及 iCloud 实测。
- **后期构建与发布阶段（Mac / Xcode）**：
  - 原生工程构建、模拟器与真机调试、iCloud Drive / StoreKit 2 沙盒实测、TestFlight 分发与 App Store 上架均需在 Mac / Xcode 环境中完成。

### 恢复开发与备份巡检

从 GitHub 克隆后检出 `codex/native-core`，先查看待办清单顶部，再加载 Swift Linux 环境并运行 `bash scripts/test-all.sh`。App 工程在 `ios/BeautyBox.xcodeproj`，共享方案为 `BeautyBox`。SwiftPM 使用 GRDB 7.12.0（Swift 6.1 或更新），Linux 验证使用 Swift 6.4.3。Mac 使用支持该工具链的 Xcode，签名时需要自己的 Apple 开发团队和设备授权。

`bash scripts/check-git-backup-status.sh --json` 生成实时 Git 巡检记录。默认读取本地记录的远端引用，主动联网核对使用 `git ls-remote --heads origin`。巡检只列工作区与变更状态，不上传内容。Linux 用户级 `beautybox-git-check.timer` 每 30 分钟调用巡检；用 `systemctl --user list-timers beautybox-git-check.timer` 查看，用 `journalctl --user -u beautybox-git-check.service` 读日志。用 `systemctl --user disable --now beautybox-git-check.timer` 停止，用 `systemctl --user enable --now beautybox-git-check.timer` 恢复。换电脑时在检出目录运行 `bash scripts/install-git-check-timer.sh`；服务依赖用户 systemd 会话。

恢复代理前先确认上个写入者已释放 worktree。需要暂停 ee 调度时，在待办记录标记已暂停，并创建其本地状态目录中的 `paused` 文件。状态目录为 `${XDG_STATE_HOME:-~/.local/state}/beautybox/<Git common dir 的 SHA-256 前 16 位>`。解除该文件后由接手代理显式启动下一个任务；当前已启动的单次调用按自身超时结束。脚本限制同一仓库并发 ee 调用并拦截递归入口。交接以最近 Git 提交及测试记录为准。
