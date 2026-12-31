# 贡献指南

JNext 使用 Flutter / Dart。产品边界见 [产品范围](docs/product-scope.md)，界面与业务规则见 [DESIGN.md](DESIGN.md)、[UI 规范](docs/ui-guidelines.md) 和 [开发规范](docs/development-guidelines.md)。当前实现及已知限制见 [接入状态](docs/remaining-integration-status.md)。

第三方网络接入请先查阅[供应商与接口目录](docs/third-party/README.md)。新增或调整请求时，同步维护对应供应商的 URL、参数来源、返回判据和最新实站验证范围。

## 环境与运行

使用 `.flutter-version` 指定的 Flutter 3.50.0 / Dart 3.14.0，以及 Android SDK 和兼容 JDK；CI 使用 Java 25。Android 最低为 API 24。iOS 构建需要 macOS 与 Xcode，目前尚未完成 iOS 验收。

全量 `flutter test` 需要带标准库 `sqlite3` 的 Python 3（Windows 调用 `python`，其他系统调用 `python3`）。[备份合并回归](test/local_backup_merge_test.dart)用独立内存库执行 sqflite 发出的 SQL。应用构建和运行无需 Python。

```sh
flutter pub get --enforce-lockfile
flutter run -t lib/main.dart -d <android-device-id>
```

普通入口包含 ZIP 首次激活，使用方式见 [安装说明](docs/installation.md)。演示 App 已移除；协议与界面回归使用 `test/` 下的虚构夹具和显式注入的测试替身。依赖版本以 `pubspec.lock` 为准，不随功能改动顺带升级依赖。

## 检查与 PR

```sh
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
flutter build apk --debug
```

激活的两项正向测试需要从仓库外通过环境变量 `JNEXT_ACTIVATION_TEST_CODE` 提供口令；未提供时明确跳过。不要将明文口令写入测试、CI 或说明。测试 ZIP 使用独立的虚构测试密码，仍随源码保留。

问题与建议使用仓库的 Issue 表单，可用中文或英文填写。安全漏洞按 [安全说明](SECURITY.md) 私密报告，不在公开 Issue 或 PR 中披露。

- 从最新 `main` 建立短分支并通过 PR 提交，默认 squash merge；自动化工作分支默认 `codex/<description>`。提交标题采用 `type(scope): summary`。
- 说明具体问题、行为变化、适用检查和未验证项。功能改动按风险覆盖测试，避免无关格式化或依赖升级。CI 结果必须对应本次提交。
- 在模拟器或真机上验证改动、修复和性能优化时，按[设备与会话交接](docs/development-guidelines.md#共享设备与登录会话交接)使用真实账号走完受影响的操作。优先复用有效登录态，缺少会话时使用[本机验证账号](docs/development-guidelines.md#本机验证账号)登录。Bus、DB 分别报告实际验证范围，未完成的链路标为未验收。
- UI 改动检查手机和平板、横竖屏与浅深主题，提供脱敏的实际渲染结果，注明构建、设备及字体缩放。Mock、真实读取、真实提交和完整验收分别报告。
- 纯文档改动检查链接、示例、差异和事实一致性，无代码变化不重复 Flutter 构建及全量测试。
- 真实站点写入仅在维护者授权的目标范围内进行，不为验收联系其他用户或修改账号凭据。使用自然、相关的论坛内容；不要公开账号资料或私人截图。

## 开发结束清理

每次开发／调试结束前，完成检查、设备恢复及安装包归档，再在本任务独占的工作目录执行 `flutter clean`，回收本次构建缓存与临时资源，并在交付中报告清理前后占用、磁盘可用空间及保留项。任务内连续构建可复用缓存，无需每条命令后清理。纯文档任务未产生构建缓存时只核对本次临时文件。

用完的本任务模拟器临时快照及导出副本、不再用于交付／恢复／明确回退的 APK 也必须每次清理，覆盖仓库外临时目录中的诊断包、旧包和重复副本；不能只清 `build/`。交付逐项报告快照与 APK 的删除或保留情况，无新增项也明确记录。

`flutter clean` 会删除 `build/` 和 `.dart_tool/`，待交付包及共享设备恢复包须先保存到仓库外。共享登录模拟器、用户数据、未提交源码及全局依赖缓存保留；存在其他任务共用同一目录时先协调，不能直接清理。具体命令、资源归属及异常交接见 [开发缓存与临时资源收尾](docs/development-guidelines.md#开发缓存与临时资源收尾)。

## 打包与分发

Android APK 必须压缩全部原生 `.so` 库，CI 检查实际 APK 的 ZIP 压缩方式。配置、安装验证及下载体积与安装占用的区别见[原生库压缩约束](docs/releasing.md#原生库压缩约束)。

```sh
flutter build apk -t lib/main.dart --release --target-platform android-arm64
```

输出为 `build/app/outputs/flutter-apk/app-release.apk`。构建前必须按 [发布指南](docs/releasing.md) 配置仓库外的正式签名与本地 `android/key.properties`；缺失时 release 构建失败，不回退到 debug 签名。debug 构建不需要发布密钥，自行编译不等同正式发布。

源码和安装包统一在 [javbus-next](https://github.com/duoduo3697/javbus-next) 管理，APK 与 SHA-256 校验文件附在该仓库的 [Releases](https://github.com/duoduo3697/javbus-next/releases)。App 匿名读取[该仓库的最新正式版本 G1](docs/third-party/github.md#g1-最新版本)，APK 下载地址也限定同一仓库；不内置 GitHub 令牌，不携带站点会话。

正式发布须经维护者审阅具体草稿和附件后确认，发布时核对匿名 API 和附件下载。当前可用性见 [安装说明](docs/installation.md)，完整步骤见 [发布指南](docs/releasing.md)。

覆盖更新保持包名 `io.github.jnext`、签名一致且 versionCode 递增。发布前核对版本、ABI、包长度与 SHA-256，发布后核对匿名访问、校验及安装。不要静默替换已验收版本的附件，也不以卸载、清数据或强制降级解决升级问题。私钥、签名文件和密码保存在仓库外。

## 许可与公开资料

贡献的项目自有代码遵循 [JNext 自定义源码许可](LICENSE)。第三方代码与素材保留各自适用的许可、版权和来源声明，早期已授出的权限不追溯撤回。

仓库只提交构建所需源码、资源、虚构测试夹具及公共协作规范。本地 AI 工具、个人开发上下文、诊断脚本、历史调研、抓包、日志和真实截图不进入版本控制；新增公开素材需确认来源与再分发权限。
