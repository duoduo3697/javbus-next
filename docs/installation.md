# 安装与升级

当前提供 Android 测试版本，最低系统要求为 Android 7.0 / API 24；iOS 暂未提供安装包。API 24 设备尚待验证，已记录的手机和平板设备验证范围见 [接入状态](remaining-integration-status.md)。

## 下载入口状态

官方入口为 [GitHub Releases](https://github.com/duoduo3697/javbus-next/releases)。

2026-12-04 起，当前源码中的更新检查与 APK 下载统一指向源码仓库 `duoduo3697/javbus-next` 的 Releases，不再使用独立下载仓库。

维护者已于 2026-12-04 公开重建源码仓库，本次匿名仓库 API 返回 HTTP 200。新仓库尚未发布正式 Release，匿名 `releases/latest` 返回 HTTP 404，当前没有可从新仓库下载安装的版本。发布安装包后需核对匿名 API、附件与安装链路；App 不内置 GitHub 凭据。

README 中的源码与 Issues 入口现可公开访问，提交 Issue 或 PR 仍需登录 GitHub。已经安装的旧包仍保留其构建时的更新源；源码配置变更不会自动更新旧包。

## Android 安装

1. 从官方 Releases 选择版本，阅读对应说明，下载 APK 与配套校验文件。
2. 按配套校验文件核对 APK 的 SHA-256。macOS 可使用 `shasum -a 256 <apk-path>`，Linux 可使用 `sha256sum <apk-path>`。
3. 在 Android 设备上打开 APK。系统询问时，仅向实际打开安装包的应用授予所需的安装权限。
4. 按系统安装界面的提示完成安装。

当前源码版本为 `0.1.1+2`，本地验证沿用 debug／测试签名，正式签名尚未固定。历史测试包不等于新仓库已有发布，实际可安装版本以可核对的 Release 附件为准。

## 升级与数据

- 在“我的 → 关于”手动检查更新；App 不会在启动或前后台切换时自动检查。
- App 内 APK 下载只在前台进行，切到后台暂停，返回前台后支持继续；下载完成后交由 Android 系统安装。
- 覆盖升级需要保持应用包名 `io.github.jnext`、签名一致并提高 versionCode。更换签名可能无法直接覆盖，不能承诺保留数据升级。
- 遇到签名或版本冲突时，保留当前安装与数据并反馈问题，不通过清除数据、卸载或强制降级解决。

测试更新与签名的验证范围见 [接入状态](remaining-integration-status.md)。本说明不表示新增版本或设备验收。

## 首次进入

当前 Android 源码包含 ZIP 解压入口，既有 Release 附件不随源码改动自动更新。点击居中的压缩包框选择 ZIP，普通包直接解压，加密包再输入密码；实际解压后选择保存位置，输出到新的子文件夹，重名追加序号。

在加密包的密码框中输入维护者单独提供的激活口令，可直接进入主体，无需口令能解开所选 ZIP。其他密码正常用于解压。成功激活后本机记住状态，退出账号、切换账号与清理缓存不重置；新安装和旧版首次升级到带入口的版本均需一次，原账号与本地数据保留。

支持常见 stored／deflate、传统 ZipCrypto 和 AES ZIP，输入限 32 MiB、解压后总量限 64 MiB、最多 256 项。范围及本地校验的能力边界见 [接入状态](remaining-integration-status.md)，构建与设备状态见 [接入状态](remaining-integration-status.md)。iOS 文件选择与导出仍待后续阶段。
