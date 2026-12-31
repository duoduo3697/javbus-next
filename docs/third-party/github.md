# GitHub · 版本检查与附件分发

[供应商目录](README.md) · 2026-12-24 · [客户端](../../lib/features/update/app_update.dart) · [发布工具](../../tool/release_bundle.py) · [GitHub Releases API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)

固定仓库 `duoduo3697/javbus-next`。所有分发请求为公开 HTTPS GET，不带 GitHub 凭据、Bus Cookie、DB 令牌或登录态 Referer。Android 和 iOS 由用户触发检查，iOS 应用内仅提示新版。G3–G5 是分发渠道及发布核对使用的地址。

## G1 最新版本

`GET https://api.github.com/repos/duoduo3697/javbus-next/releases/latest`，请求头 `Accept: application/vnd.github+json`。路径 owner 和 repo 取固定仓库配置，无查询参数。404 表示当前没有可公开读取的正式版本，其他错误不可推断为已是最新版。

| 响应字段 | 来源和应用约束 |
| --- | --- |
| `tag_name` | 发布标签，`v` 可省略，三段十进制版本，可附 `+构建号`。本机版本来自平台 systemInfo。仅远端有构建号才继续比较构建号 |
| `draft/prerelease`、`name/body` | Android 附件解析拒绝草稿或预发布，版本名回退到标签，说明取 body |
| `assets[].name` | 仅 APK，排除含 armeabi、x86 的文件，优先 arm64，次选 universal |
| `browser_download_url` | 取所选附件原始地址，须位于 G2 固定仓库路径 |
| `size/digest` | size 为正整数字节且 ≤512 MiB。可选 digest 若提供须为 `sha256:` 加 64 位十六进制。下载长度、可用摘要和安装条件分别确认 |

## G2 正式版本附件

`GET https://github.com/duoduo3697/javbus-next/releases/download/{tag}/{asset}`。tag 与 asset 使用同一条发布记录，Android 直接使用 G1 的完整下载地址。重定向只允许 github.com、release-assets.githubusercontent.com、objects.githubusercontent.com 的 HTTPS 443，无用户信息和片段。保留服务器下发的临时查询字段，不复用临时地址。

续传时 `Range: bytes={offset}-` 来自与 URL、长度和摘要匹配的本地文件长度，有旧 ETag 才发 `If-Range`。200 从零开始，206 要核对 Content-Range 的起点、终点与总长，有 ETag 或 Content-Length 时校验一致性。最多 6 次请求，失败不静默安装。

Android 前台下载逐块写入文件。首块和达到目标长度的块立即通知界面，中间进度通知至少间隔 100 毫秒。切后台暂停或下载中断时报告已写入字节数，续传仍以实际文件长度为准。进度达到目标长度后仍须校验安装包。

## 外部分发

G3 固定导入地址，可直接复制到 AltStore。

```text
https://github.com/duoduo3697/javbus-next/releases/latest/download/altstore.json
```

| 编号与请求 | 参数来源 | 结果 |
| --- | --- | --- |
| G3 GET 上方固定导入地址 | 固定文件名，无分页。AltStore 从该公开源取 `apps[].versions[]` | 版本含 version、buildVersion、minOSVersion、downloadURL、size、sha256、date、localizedDescription。IPA 的 URL 由发布工具按 G2 路径生成 |
| G4 GET `https://github.com/duoduo3697/javbus-next/releases/download/{tag}/SHA256SUMS.txt` | 与对应附件同一发布标签 | 校验清单，按文件名匹配。应用内使用 G1 的 digest |
| G5 GET `https://raw.githubusercontent.com/duoduo3697/javbus-next/main/assets/branding/jnext-icon.png` | 源及应用的 iconURL，来自 G3 | PNG。由外部安装源消费 |

**实测** [公开元数据](https://api.github.com/repos/duoduo3697/javbus-next/releases/latest)返回 v0.1.117 及四个附件，APK、IPA 分别请求第一个字节均返回 206 和 1 字节。G3 与 G4 返回 200，源文件的 SHA-256 与清单一致，G5 返回 PNG。未完整下载、安装或测试中断续传。详见[发布指南](../releasing.md)与 [AltStore 源规范](../altstore.md)。
