# Android 发布

官方源码和 APK 统一位于 [duoduo3697/javbus-next](https://github.com/duoduo3697/javbus-next)。当前采用本机签名与人工发布，不在普通 PR 或 CI 中存放发布密钥。

## CI 调试产物保留

普通分支推送与 PR 继续执行格式、分析、测试、Android 构建及原生库压缩检查；仅 `main` 分支的 push 上传 `jnext-android-debug`，保留 3 天。调试附件属于 GitHub Actions 产物，不作为正式 Release 分发。缩短保留期仅影响之后的新产物，已有旧附件需单独清理。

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
3. 由维护者审阅具体草稿、附件校验与签名备份后确认公开发布。App 只读取非草稿、非预发布的 `releases/latest`；标记为预发布的测试版不会进入 App 更新入口。
4. 发布后匿名核对 `releases/latest` 的标签、附件名、长度与 digest，匿名下载附件并与本地 SHA-256 对比；在适用设备检查下载与安装链路，明确未完成项。

不替换已发布版本的附件，修正包应提高版本并新建 Release。官方发布包应保留仓库外副本，便于恢复和核对。

签名配置参考 [Flutter Android 发布指南](https://docs.flutter.dev/deployment/android) 与 [Android 应用签名说明](https://developer.android.com/studio/publish/app-signing)。
