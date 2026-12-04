# Security policy / 安全说明

## Supported versions / 支持范围

Security fixes target the latest official Android release and the current `main` branch. Older releases, historical test builds and third-party builds are not separately maintained. iOS installation packages are not currently distributed.

安全修复面向最新官方 Android 版本及当前 `main` 分支；旧版本、历史测试包与第三方构建不单独维护。当前不分发 iOS 安装包。

## Report privately / 私密报告

Use [GitHub private vulnerability reporting](https://github.com/duoduo3697/javbus-next/security/advisories/new). Please do not disclose exploit details in public issues or pull requests before a fix is available.

请通过 GitHub 的私密漏洞报告入口提交，在修复前不要在公开 Issue 或 PR 中披露利用细节。

Include the affected version or commit, impact, reproduction steps and a minimal proof of concept using synthetic data. Never send real passwords, session cookies, private messages, signing keys or unredacted personal data. Test only accounts and devices you own or are authorized to use; avoid destructive tests and contacting other users.

请提供受影响版本或提交、影响、复现步骤及使用虚构数据的最小示例。不要发送真实密码、会话 Cookie、私信、签名私钥或未脱敏个人信息；只在自有或获得授权的账号与设备上测试，不进行破坏性操作或联系其他用户。

Reports are reviewed on a best-effort basis; there is no guaranteed response time or bug bounty. Ordinary bugs and feature requests belong in [Issues](https://github.com/duoduo3697/javbus-next/issues). Vulnerabilities in third-party websites should be reported to their operators.

维护者会尽力处理，但不承诺响应时限或漏洞赏金。普通问题与功能建议请使用 Issues；第三方网站的漏洞应向网站运营方报告。

## Trust boundaries / 能力边界

The first-use activation screen is a local access gate, not a server-side authentication or age-verification service. A modified client can bypass local checks. Website permissions and account security remain controlled by the website.

首次激活属于本地入口限制，不是服务端身份认证或年龄验证；修改客户端可能绕过本地检查。网站权限与账号安全仍由网站控制。

Download official APKs only from [this repository's Releases](https://github.com/duoduo3697/javbus-next/releases), verify their SHA-256 checksums and follow the [installation guide](docs/installation.md). A checksum verifies file integrity; retain the trusted signing identity when updating.

官方 APK 仅从本仓库 Releases 下载，核对 SHA-256，并遵循安装说明。校验和用于检查文件完整性，覆盖升级还需保持可信的签名身份。
