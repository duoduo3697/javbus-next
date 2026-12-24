# 安装包发布

官方源码和 APK 统一位于 [duoduo3697/javbus-next](https://github.com/duoduo3697/javbus-next)。当前采用本机签名与人工发布，不在普通 PR 或 CI 中存放发布密钥。

## CI 检查与调试产物

普通分支、PR 与 `main` 继续执行格式、分析、测试、Android 构建及原生库压缩检查，不上传 APK 构建附件，避免占用 Actions 附件存储额度。需要调试安装包时在本地构建；正式安装包仍通过 GitHub Releases 发布。依赖缓存保持现有配置。

## 一次性签名准备

正式签名是后续覆盖更新的身份，应长期保留。密钥和密码只放仓库外，并由维护者另存一份离线备份；只留本机副本不算完成备份。不要上传到 Issue、PR、Release、CI 附件或源码仓库。

尚无正式密钥时，可使用 JDK 的 `keytool` 创建，交互输入强密码，不把真实密码放在命令或 shell 历史中：

```sh
keytool -genkeypair -keystore /private/path/jnext-release.p12 \
  -storetype PKCS12 -alias jnext -keyalg RSA -keysize 4096 \
  -sigalg SHA256withRSA -validity 10000 -dname "CN=JNext"
```

将 [签名配置示例](../android/key.properties.example) 复制为 `android/key.properties`，填入仓库外密钥的绝对路径、别名和密码。PKCS12 使用相同的密钥库密码与私钥密码。限制配置与密钥的文件权限；两者均已被 Git 忽略。`release` 缺失签名配置时必须构建失败，`debug` 构建继续使用开发签名。

## 版本与构建

1. 从最新 `main` 建立分支，更新 `pubspec.yaml` 的版本与构建号。保持包名 `io.github.jnext`，versionCode 必须递增。
2. 执行 [贡献指南](../CONTRIBUTING.md) 中的格式、分析、测试和 debug 构建检查，通过 PR 与 `verify` 检查后 Squash 合并。
3. 从已合并且工作区干净的 `main` 构建普通入口。构建配置按 Flutter 的 `--target-platform` 过滤依赖库 ABI，避免单架构包造成兼容性误判；debug 沿用所选目标，`--split-per-abi` 沿用 Flutter 的拆包行为。首个正式包选择 ARM64，使用以下命令，不包含诊断入口：

```sh
flutter pub get --enforce-lockfile
flutter build apk -t lib/main.dart --release --target-platform android-arm64
```

4. 用 Android SDK 的 `apksigner verify --verbose --print-certs` 检查最终 APK，确认正式证书 SHA-256；用 `aapt dump badging` 核对 `io.github.jnext`、版本、最低 API 24 和 `arm64-v8a`。包名、版本和证书有一项不符都不能发布。
5. 将 APK 命名为 `jnext-<version>-android-arm64.apk`，以此最终文件名生成 `SHA256SUMS.txt`，并在同目录执行 `shasum -a 256 -c SHA256SUMS.txt`。另外保留公开证书指纹、构建环境和源码提交，私钥不随附件分发。

```sh
shasum -a 256 jnext-0.1.3-android-arm64.apk > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
```

历史测试包使用不同签名。不得为验证正式包而卸载、清数据或覆盖既有测试安装；全新安装使用独立空白设备。正式签名之间的升级另以同签名且 versionCode 递增的包验证。签名变更不能承诺无损迁移。

## 原生库压缩约束

Android APK 必须使用 `android/app/build.gradle.kts` 中的 `packaging.jniLibs.useLegacyPackaging = true`，由 Gradle 压缩所有 `.so` 并让安装器解压加载；不手工重打包已签名 APK，不在 Manifest 单独覆盖 `extractNativeLibs`。此约束适用于当前直接分发的 APK；若引入 AAB，须另外检查生成的 APK，不能据此推断 AAB 的行为。

构建后逐项确认 ZIP 中 `lib/` 下所有 `.so` 的 `compress_type` 为 `ZIP_DEFLATED`，并确认合并 Manifest 的 `extractNativeLibs="true"`。继续执行正式签名、ABI、版本及 SHA-256 检查。修改压缩配置后，用同签名普通包保留数据覆盖安装，验证冷启动、真实会话恢复和本地播放器库加载／公开样本播放；设备与解码限制如实记录。

压缩减小下载文件，但安装时会额外解压原生库，安装占用不能按 APK 大小推算；分别记录 APK 字节数与设备上的 APK／原生库占用。机制见 [Android 原生库打包说明](https://developer.android.com/guide/topics/manifest/application-element#extractNativeLibs)。

## Release 草稿与发布

1. 在本仓库 Releases 创建草稿，标签使用 `v<version>`，目标选择对应的已合并提交。
2. 附上最终 APK 与 `SHA256SUMS.txt`。说明功能、Android 7.0／ARM64 要求、首次激活、已知限制、历史测试签名无法直接覆盖及公开证书 SHA-256。真实已验收与尚待验证分别写明。
3. 由维护者审阅具体草稿、附件校验与签名备份后确认公开发布。App 只读取[最新正式版本 G1](third-party/github.md#g1-最新版本)；标记为预发布的测试版不会进入 App 更新入口。
4. 发布后匿名核对 [G1](third-party/github.md#g1-最新版本) 的标签、附件名、长度与 digest，匿名下载附件并与本地 SHA-256 对比；在适用设备检查下载与安装链路，明确未完成项。

不替换已发布版本的附件，修正包应提高版本并新建 Release。官方发布包应保留仓库外副本，便于恢复和核对。

签名配置参考 [Flutter Android 发布指南](https://docs.flutter.dev/deployment/android) 与 [Android 应用签名说明](https://developer.android.com/studio/publish/app-signing)。

## iOS 本机 IPA 与 AltStore

本机测试包已验证经 AltStore 重签名安装和启动，官方 IPA 和更新源的公开可用性以同一仓库的正式 Release 为准。源码 Bundle Identifier 保持 `io.github.jnext`；AltStore 安装时可能附加用户团队标识，不把个人标识写回工程。

1. 在 macOS 使用固定 Flutter SDK、完整 Xcode 与 CocoaPods，运行 `flutter pub get --enforce-lockfile` 和 `flutter build ios --release --no-codesign --no-pub`。核对输出的 `Runner.app` 为 iPhoneOS ARM64，最低 iOS 15.0。
2. 将待交付 App 放到仓库外独占临时目录的 `Payload/Runner.app`。对其中每个 `Frameworks/*.framework` 先执行 `codesign --force --sign - --timestamp=none <framework>`，再对外层 App 执行同一命令。最后用 `codesign --verify --deep --strict <app>` 校验。ad-hoc 签名用于让重签名工具正确读取二进制；安装时仍需 AltStore 使用用户 Apple ID 生成有效设备签名和描述文件。
3. 将 `Payload` 打为标准 ZIP 并使用 `.ipa` 扩展名。`Payload` 下仅保留真正的 App 目录，排除 `._*`、`__MACOSX` 与 `.DS_Store`，不把 macOS 资源叉作为普通文件打入。完全未签名的主程序或内嵌框架曾触发 AltStore 的 `ldid.cpp(1461)` 断言，因此不能省略上一步。
4. 校验 ZIP CRC、目录结构、包名、版本及全部 Mach-O 的真机平台和架构，生成最终 IPA 的 SHA-256，保留构建提交与校验清单。用户在 AltStore 导入 IPA，并在设备上自行完成 Apple ID、开发者信任及开发者模式操作；凭据不进入源码、命令历史、日志或安装包。
5. 安装后核对实际包名、版本及启动结果。AltStore 重签名会改变二进制和安装包，交付 IPA 的哈希不能冒充设备上重签名包的哈希。覆盖更新保留相同签名身份和应用数据；首次安装通过不等同续签或覆盖更新已验收。

2026-12-22 已在 iPhone 16 Pro／iOS 27.2 上用 AltStore 2.3.4 安装普通 Release `0.1.110+111` 并启动。真机 ZIP 导出、登录后业务、音频及后台播放、备份与长期续签仍未验收。公开发行继续遵循上节的维护者确认流程，安装测试不代表已经发布。

## Android 与 iOS 联合发行

准备版本 `0.1.118+119`，版本以 `pubspec.yaml` 为准。每个正式 Release 的具体版本标签中同时提供：

- `jnext-<version>-android-arm64.apk`：保持现有正式证书并提高 versionCode。
- `jnext-<version>-ios-arm64.ipa`：原始 Bundle Identifier 保持 `io.github.jnext`，由所用安装渠道完成设备签名。
- `altstore.json`：由实际 IPA 生成，指向本次具体标签，后续保留旧版本记录。
- `SHA256SUMS.txt`：包含以上三个附件的最终 SHA-256。

源模板、生成流程及导入方法见 [AltStore 更新源](altstore.md)。固定源地址见 [GitHub G3](third-party/github.md#外部分发)；每次正式发行必须一起上传源与 IPA，不能发布缺少这些附件的 Android 单平台 latest。普通 CI 仅验证配置和构建，不上传测试安装包。

公开仓库本身不等于 Release 已发布。先上传草稿并核对版本、签名、字节数和校验值，维护者确认后再发布，然后验证匿名下载和保留数据更新。源配置只适用于选择 AltStore 的用户，应用内 iOS 更新提示保持渠道中立。
