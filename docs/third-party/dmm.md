# DMM · 影片预览图片

[供应商目录](README.md) · 2026-12-24 · [主站详情解析](../../lib/features/library/javbus_parser.dart) · [图片客户端](../../lib/shared/widgets/catalog_image_provider.dart)

**M1 GET** `https://awsimgsrc.dmm.co.jp/{原始图片路径}`。实测样本路径前缀为 `/pics_dig/digital/video/`。完整原图地址来自 [Bus B17](javbus.md#影片与演员) 的 `a.sample-box[href]`，缩略图使用对应 img 地址。路径与查询参数均由页面给出，无自填商品号、页码或固定尺寸参数。

使用原详情页 Referer，不发送站点 Cookie。按 [P23](javbus.md#图片和头像) 限制每次重定向与响应体积。`pics.dmm.com` 和 `pics.dmm.co.jp` 上包含 `/now_printing/` 的路径是已知占位图，即使能解码也不能当作原图。

**实测** 公开影片页提供 awsimgsrc 地址，浏览器可加载该预览。2026-11-28 原生读取验证确认图片可解码。占位跳转为[历史样本](../remaining-integration-status.md)，这次没有覆盖所有跳转和防盗链条件。
