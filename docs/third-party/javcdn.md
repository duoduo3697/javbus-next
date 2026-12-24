# JavCDN · 论坛图片

[供应商目录](README.md) · 2026-12-24 · [论坛内容解析](../../lib/features/forum/forum_content_parser.dart) · [媒体传输](../../lib/features/library/javbus_client.dart)

**J1 GET** `https://forum.javcdn.cc/{原始图片路径}`。从帖子正文、签名、图片属性或已验证的地址取得完整 URL，路径与查询串均由来源提供，不拼接 UID、帖子编号、图床 ID 或尺寸。随原帖 Referer，不能给外站发送登录 Cookie。响应遵循 [Bus P23](javbus.md#图片和头像) 的媒体限制。

**登录实测** 从站点实际帖子的图片属性取得该域 HTTPS 地址，使用当前项目媒体客户端和原主题 Referer 成功读取非空图片。

**历史实测** [失效图记录](../forum-image-status-validation.md)显示该域名曾返回与 [Imgur 占位图](imgur.md) 相同的 503 字节内容。匹配已知域名和内容指纹才报告失效。本次未特意寻找失效图片。
