# 妆匣网页试用版

构建入口为 `node scripts/build-web-trial.mjs <新的输出目录>`。构建原样保留站点根目录的冻结原型，在 `web-trial/` 下生成独立试用入口。GitHub Pages 工作流从获准的 `test/task02-prototype` 分支部署整站。功能源码在 `codex/web-trial`。

试用版复用冻结原型的页面、业务规则与照片处理。首次启动为空库，记录、诊断日志和图片使用独立的浏览器存储名称。Service Worker 只控制试用路径、只缓存打包的静态资源，更新时等上一版本关闭后再激活。完整备份和恢复待后续实现，当前 JSON、CSV 导出只包含文字和结构化记录。

iPhone 验收用 Safari 打开 `https://mountainxia.github.io/BeautyBox/web-trial/`，点分享、添加到主屏幕。用主屏幕图标首次联网打开，新增一条测试产品并添加照片。关闭、开启飞行模式、重新打开，检查文字与照片。
