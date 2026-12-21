# 字体来源

NotoEmoji.ttf 来自 Google Fonts 的 Noto Emoji，原文件未经修改，使用 SIL Open Font License 1.1。许可证随应用打包并在开源许可页展示。

- 上游仓库为 https://github.com/google/fonts
- 固定提交为 ba5b6e57f9ba58c967fbe54dafb5eaa12fcc77c9
- 原文件为 ofl/notoemoji/NotoEmoji[wght].ttf
- SHA-256 为 de6c18832938afc99caf132b39d6a30a19bac7f2e812e28db2535b4608d27551

用途为帖子标题的 emoji 字形后备。iOS 先检查系统彩色字体是否实际可用，可用时优先 Apple Color Emoji；系统缺字或不可用时依靠应用字体呈现原始符号。Android 使用系统原生字体回退。字体覆盖一般 emoji，后备字形采用单色。标题的中文仍沿用平台中文字体。未引入额外依赖、权限或网络字体加载。
