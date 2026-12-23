# AltStore Classic 更新源

AltStore 是可选的 iOS 安装与更新渠道。应用内的 iOS 更新检查只提示新版本，使用者按自己的安装渠道更新。

## 发布与文件归属

源码、APK、IPA 和更新源统一使用 `duoduo3697/javbus-next`。`distribution/altstore-source.template.json` 保存源名称、App 信息与图标地址；`tool/release_bundle.py` 从实际 IPA 生成版本、构建号、最低系统、字节数、SHA-256 和权限说明。模板和脚本随项目版本管理，生成的 `altstore.json` 随同一 Release 的 APK、IPA 与 `SHA256SUMS.txt` 发布。

正式发布后，固定导入地址为：

```text
https://github.com/duoduo3697/javbus-next/releases/latest/download/altstore.json
```

源中的 IPA 地址固定到具体版本标签，旧版本条目不改写。每个正式 Release 都必须带上源 JSON 和可用 IPA；只有 Android 附件的 Release 会使上述 latest 地址不可用。草稿、私有仓库和尚未公开的附件不能计为匿名下载通过。

## 导入与更新

1. 使用 AltStore Classic，在底部 Sources 点“＋”，粘贴上述地址并核对源信息后添加。
2. 在源或 Browse 中找到 JNext。源中的原始 Bundle Identifier 固定为 `io.github.jnext`，不填写个人团队后缀。
3. 后续版本仍使用同一源地址。检查更新后，在 JNext 对应的更新入口安装新版，不必重复添加源。

“更新”下载新版本；“Refresh All”主要重新签名续期，不代表已更新 App 版本。重签名沿用用户当前 AltStore 的 Apple ID 和连接方式，凭据只在其原有界面填写。其他渠道安装的用户按对应渠道更新。

首次接入需实际核对旧安装能否被源识别，更新后版本、首次安装记录和原数据是否保留。不同签名身份的安装不能直接当作无损迁移，不为测试卸载、清数据或退出账号。发布源、下载成功、安装成功、保留数据更新与长期续签分别记录，不能互相替代。

## 生成源与发布检查

按[发布指南](releasing.md)构建 Android 正式签名包和 iPhoneOS Release。将上一正式版的 `altstore.json` 保存为仓库外独占输出目录中的 `previous-altstore.json`，再执行以下命令。

```sh
python3 tool/release_bundle.py ios \
  --app build/ios/iphoneos/Runner.app --output "$JNEXT_RELEASE_DIR"
python3 tool/release_bundle.py source \
  --ipa "$JNEXT_RELEASE_DIR/jnext-0.1.116-ios-arm64.ipa" \
  --previous "$JNEXT_RELEASE_DIR/previous-altstore.json" \
  --metadata "$JNEXT_RELEASE_DIR/ios-metadata.json" \
  --date "2026-12-23T00:00:00Z" --notes "版本更新说明" \
  --output "$JNEXT_RELEASE_DIR/altstore.json"
```

`JNEXT_RELEASE_DIR` 必须先设为本次仓库外输出目录。命令中的版本、日期和说明须与具体发行一致；日期使用 `YYYY-MM-DD` 或不带小数秒的 UTC 时间，以兼容 AltStore 的解析器。后续发行将已公开的上一份源保存到本机并用 `--previous <文件>` 传入，保留原条目；语义版本和构建号都必须递增。

IPA 准备步骤使用 Apple `codesign` 为主程序与内嵌框架加 ad-hoc 签名，并校验真机 ARM64、CRC 和标准目录。设备签名由用户选择的安装渠道完成。此脚本不需要 Apple 凭据，不发布文件，不新增应用依赖。

维护者审阅具体 Release 草稿、附件和校验结果后才公开发布。发布后须用无 Authorization、无站点 Cookie 的请求核对：

- `releases/latest` 指向预期的正式版本，APK、IPA 和源 JSON 均能匿名下载。
- 下载后的字节数、SHA-256 与发布前一致，APK 签名、包名、ABI 和递增版本正确。
- 源的版本／构建号、最低系统、大小、SHA-256 和隐私用途说明与该 IPA 完全一致。
- Android App 手动检查能发现新版、前台下载并交系统保留数据更新；iOS 按选用渠道完成更新，AltStore 用户另外验证源导入和新版识别。

源格式及导入机制见 [AltStore 源配置](https://faq.altstore.io/developers/make-a-source)与[更新版本](https://faq.altstore.io/developers/updating-apps)。
