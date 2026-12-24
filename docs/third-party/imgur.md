# Imgur · 论坛外链图片

[供应商目录](README.md) · 2026-12-24 · [失效图判定](../../lib/features/forum/forum_image_status.dart) · [历史样本](../forum-image-status-validation.md)

**I1 GET** `https://i.imgur.com/{原始图片路径}`。从论坛正文、签名的图片属性或站内上传响应取得完整 URL，保留路径、扩展名和查询参数。无固定账号参数。使用 [P23](javbus.md#图片和头像) 的独立外站图片读取规则，Referer 来自原站，不带站点 Cookie。发帖上传使用 [Bus F29](javbus.md#发帖和互动)，客户端不向 Imgur API 上传文件。

**实测** 公开[失效占位图片](https://i.imgur.com/removed.png)返回 HTTP 200、image/png、161×81、503 字节，重新计算 FNV-1a32 为 `808841344`。此 URL 只用于核验，应用不为每张图另发请求。只有匹配已知主机、长度和完整内容指纹才标为原图失效。其他响应仍按实际图片或读取失败处理。
