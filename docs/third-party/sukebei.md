# Sukebei · 公开资源索引

[供应商目录及公共参数](README.md#资源检索公共参数) · [站点](https://sukebei.nyaa.si/) · 2026-12-24

基址 `https://sukebei.nyaa.si`。只用独立匿名 GET，不携带 Bus 或 DB 会话。[请求定义](../../lib/features/resource_search/resource_search_repository.dart) · [响应解析](../../lib/features/resource_search/resource_search_parser.dart)

## S1 GET `/?q={q}&f=0&c=2_2`

检索限定分类的列表。q 取查询词，`f=0` 为客户端固定过滤值，`c=2_2` 为项目使用的视频子类。后页仅接受原查询下的 `p={当前页+1}`，首页省略。其他枚举未经本次验证。

按[当前解析器](../../lib/features/resource_search/resource_search_parser.dart)读取 `table.torrent-list tbody tr`。分类链接明确给出 c 时必须匹配 2_2。无片段的 `/view/…` 链接提供标题和标识，磁力取同一行完整 href，第 4、5、6 列分别为大小、日期、做种数，最后一项可缺。没有详情、RSS 或种子下载请求。`No results found` 是解析器使用的空提示。

**本次连接受阻。** 使用固定 HTTPS 地址时，Dart/Dio 返回 HandshakeException，命令行客户端在 TLS 建连阶段断开，浏览器返回 ERR_CONNECTION_CLOSED，未取得业务响应。以上取值和结构来自[既有协议说明](../resource-search.md)与当前适配器，本次不能确认分类有效、真实后页或空结果样式。复验时只需核对首屏表头、分类链接和站点给出的后页，不把连接失败计为空。
