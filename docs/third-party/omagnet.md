# ØMagnet · 公开资源索引

[供应商目录及公共参数](README.md#资源检索公共参数) · [站点](https://xn--mag-zna.net/) · 2026-12-24

基址 `https://xn--mag-zna.net`。只用独立匿名 GET，不携带 Bus 或 DB 会话。[请求定义](../../lib/features/resource_search/resource_search_repository.dart) · [响应解析](../../lib/features/resource_search/resource_search_parser.dart)

## O1 GET `/search?q={q}&sort=relevance`

搜索候选。q 取公共字典中的查询词，sort 固定为相关性 relevance。Referer 使用站点根地址。先识别 `form[action="/search"] input[name="q"]`，再从 `table.file-list tr` 的 `td.result-title a` 取标题与详情路径，`.result-meta > div` 取大小，`.result-date` 取日期。明确无结果文案为 `We couldn't find anything`。

**实测分页使用 `page`。** 样本链接为 `/search?q=video&sort=relevance&page=2`。跟随站点链接，前两页各有 50 个不同详情路径，两页无交集。这是该次样本量。共用解析器对本站读取 `page`，只接受同站、同路径、同一查询的相邻页，拒绝重复参数和未知字段。

## O2 GET `/!{id}`

从 O1 同站链接原样取路径。id 为非空 ASCII 字母和数字，前导感叹号属于路径。Referer 取对应搜索结果页，无额外账号参数。读取 `a[href^="magnet:?"]` 中第一个通过项目校验的完整地址，缺失时按详情解析失败处理。实测搜索与单条详情均返回 HTML 200，详情含磁力锚点。
