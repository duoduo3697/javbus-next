# SoKitty · 公开资源索引

[供应商目录及公共参数](README.md#资源检索公共参数) · [站点](https://w1.sokitty.me/) · 2026-12-24

基址 `https://w1.sokitty.me`。只用独立匿名 GET，不携带 Bus 或 DB 会话。[请求定义](../../lib/features/resource_search/resource_search_repository.dart) · [响应解析](../../lib/features/resource_search/resource_search_parser.dart)

## K1 GET `/search?key={q}&match={mode}`

搜索。key 取查询词。`match=and` 用于要求同时匹配，扩大查询用 `match=`，空值仍保留键。首屏不传页码。后页读取链接 `page={正整数}` 或页面 `searchPage(n)` 的相邻页号，保留 key 和 match。

以 `input[name=key]` 识别页面，只读取 `.search-panel a.list-title[href^="/bt/"]`。footer 的 info-item 第 1、3 项取大小、日期，文件名取 `li.list-file > span:first-child`。只有表单没有卡片时，未能确认明确空结果。广告跳转与其他 POST 均不属于接口。

## K2 GET `/bt/{hash}`

详情路径来自 K1，hash 为 40 位十六进制，Referer 用该结果页。取 `#detail-magnet-panel #magnet` 的文本，校验其中的 BTIH 与路径 hash 忽略大小写后相同。错配或缺失不返回资源。

**实测** 普通模式和空 match 模式均返回搜索面板。普通模式出现 searchPage(2)，按 page=2 读取成功，样本两页各 15 个不同路径且无交集。单条详情定位到磁力文本，未下载资源。
