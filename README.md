# 澄影重构版 · iOS（4.3.0 · build 59）

原生界面，摄影风格转换调用本地 WebKit 离线模块。从澄影 11.6.0 的原生双摄系统提取而来，之后在它上面一步步加功能、加设置。

- Bundle ID：`com.lucida.rebuild.ios`
- 版本号规则：加设置 +0.0.1 · 加功能 +0.1.0 · 大更新 +1.0.0（满 10 进一，0.9.0 + 0.1.0 → 1.0.0）
- 打包：把本文件夹全部内容（含 `.github`）传到 GitHub，Actions → 「澄影重构版 iOS 自动打包」→ Run workflow，在 Artifacts 区分别下载未签名 IPA、完整工程 ZIP 或更新说明。IPA 需自行签名后安装。
- [4.3.0 更新说明与真机测试清单](CHANGES-4.3.0.md) · [GitHub Actions 构建记录](https://github.com/Tiontec/lucida-camera-iOS/actions/workflows/ios.yml)
- 本机：`brew install xcodegen && xcodegen generate && open LucidaRebuild.xcodeproj`

路线见 `PLAN.md`，当前进度见 `STATUS.md`。
