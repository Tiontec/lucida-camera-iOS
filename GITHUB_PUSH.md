# 推到 GitHub：检查 + 打包流程（两端同一份）

> 以后每次交付都照这个走。脚本是 `tools/release.py`，苹果、安卓各有一份，内容一样，会自己认是哪一端。

## 一次做完（推荐）
把苹果工程和安卓工程解压到同一个文件夹下，比如：
```
澄影/
  ios/        ← 苹果工程根目录（里面直接是 project.yml、Rebuild/ …）
  android/    ← 安卓工程根目录（里面直接是 app/、build.gradle …）
```
然后分别在两端各跑一次：
```
cd 澄影/ios     && python3 tools/release.py all ../android
cd 澄影/android && python3 tools/release.py all ../ios
```
它会依次做：
1. **版本号**：苹果 project.yml 和 AppSupport.swift 一致；安卓 versionName 和 versionCode 对得上（3.2.0 → 300200）。
2. **更新说明**：CHANGES.md 第一段、更新记录（content_src）最新一条、STATUS / PROGRESS 开头都是当前版本。
3. **生成文件**：重新跑 gen_content.py，确认 ContentData 和 content_src 一致（不一致就报错，先提交再继续）。
4. **静态检查**：苹果 swift_lint / swift_refs / swift_balance；安卓 java_refs。
5. **滤镜表 + 面板按钮**：读出两端的滤镜表和面板按钮，逐项比对（sid、名称、说明、全部数值；按钮 id、顺序、可用 / 占位）。
6. **打包**：生成 `LucidaRebuild-ios-<版本>.zip` / `lucida-rebuild-android-project-<版本>.zip`，放在工程目录的上一层，并检查压缩包**根目录就是工程根**（外面套一层文件夹会让 GitHub 构建失败）。

任何一项不通过都不会打包，并告诉你是哪一项。

## 只想检查 / 只想打包
```
python3 tools/release.py check          # 只检查
python3 tools/release.py pack           # 检查通过后打包
python3 tools/release.py cross ../android   # 只比对两端
```

## 推送
解压后把内容放进仓库根目录（不要多套一层），然后：
```
git add -A
git commit -m "ios 3.2.0"      # 安卓写 android 3.2.0
git push
```
- 推送后到仓库 **Actions** 页看「澄影重构版 iOS 自动打包 / 安卓自动打包」是否变绿，安装包在该次运行的 **Artifacts** 里（iOS 是未签名 IPA，安卓是 debug APK）。
- 只改 `.md` 的提交不会触发打包（工作流里忽略了 `**.md`）。
- iOS 想要已签名的包：在仓库 Secrets 里填 `IOS_CERT_P12_BASE64`、`IOS_CERT_PASSWORD`、`IOS_PROFILE_BASE64`，没填就只出未签名的。

## 脚本不会做的事
- 不会真的编译（没有 Xcode / Android SDK）；编译是否通过看 GitHub Actions 的结果，失败时把日志发回来。
- 不会替你 `git push`；推送仍然由你来做。
