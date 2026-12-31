# JavDB · 设备、账号和资料库

[供应商目录](README.md) · 2026-12-24 · [业务 API](../../lib/features/javdb/javdb_api.dart) · [传输](../../lib/features/javdb/javdb_client.dart) · [字段约束](../../lib/features/javdb/javdb_models.dart) · [会话](../../lib/features/javdb/supplement_session.dart)

按 HTTP 方法和路径计，包含 **37 个业务组合**（31 GET、5 POST、1 DELETE），另有设备注册与图片下载。实体详情和用户收藏各展开五种路径。两个筛选格式共用同一地址，片单增删也共用一个 POST。接口层保留的能力不代表应用已开放。

## 源码定位

| 接口编号 | JavdbApi 中的对应方法 |
| --- | --- |
| D00–D04 | 设备初始化在 JavdbClient。其余依次为 `startup`、`loginCaptcha`、`login`、`user` |
| D05–D11 | `search`、`tags`、`browse` 与 `entityMovies`（同为 D07）、`movie`、`magnets`、`comments`、`entity` |
| D12–D18 | `movieRankings`、`actorRankings`、`playbackRankings`、`top250`、`actorRecommendations`、`weeklyRecommendations`、`recommendationPeriods` |
| D19–D24 | `collected`、`collectActor`、`reviewMovies`、`recentViewed`、`markMovie`、`deleteReview` |
| D25–D30 | `myLists`、`list`、`relatedLists`、`simpleLists`、`addToList` 与 `removeFromList`（同为 D29）。D30 由 JavdbImages.fetch 处理 |

## 请求约定

- 基址 `https://apidd.spthgb.com`，可配置 `https://apidd.czssdgz.com`。本次只测前者。仅 HTTPS 443，不切换主机或跟随重定向。`https://javdb.com/v/{id}`、`/actors/{id}` 是网页标识。
- 除设备初始化和图片外，每次带 `app_channel=official`、`app_version=official`、`app_version_number=1.9.44`、`platform=android`，由客户端填充。GET、DELETE 放查询串，普通 POST 放 URL 编码表单，标 M 的 POST 放 multipart。语言 `zh-TW`。版本取 [JavdbV2Signing.version](../../lib/features/javdb/javdb_device_auth.dart)。
- 设备头 `X-JD-Device`、`X-JD-Ts`、`X-JD-Nonce`、`X-JD-Sign` 由已有客户端按本次设备、校时、随机数和最终请求生成。账号头 `Authorization: Bearer {token}` 取登录响应，仅在有会话且非匿名时带。登录、验证码不带账号头。设备与账号独立，密钥、验证码和原始响应不进入文档。
- 返回 JSON 顶层 `success` 须为 true、1、字符串 1 或不区分大小写的 true。下表字段均相对 `data`。HTTP 401 或 `action` 为 JWTVerificationError、Unauthorized、LoginRequired、TokenInvalid、TokenExpired 表示需登录。DeviceExpired 处理设备失效，ClockSkew 参考 `data.server_time` 调整后续请求时间。未知写入结果只读核对，不重放。
- **实测**使用项目 Dart 客户端和仅驻留内存的设备凭据。此次登录测试由桌面环境提供设备信息，未在手机上安装或运行应用。D00–D03 覆盖设备和真实登录，D01、D04–D19、D21–D22、D25–D28 的所有 GET 路径均已在登录态读取并核对返回结构，D30 另用独立无账号通道。**匿名拒绝**指对照请求返回 HTTP 200 和 `JWTVerificationError`。**历史**引用既有实网证据，**代码**只指当前适配层约束。未注明的可选参数组合没有逐值实测。

## 设备和身份

| 编号与请求 | 作用、字段及来源 | 结果与证据 |
| --- | --- | --- |
| D00 POST `/api/v2/devices` | 匿名设备注册，JSON 只含上述 platform、app_version、app_version_number，初始化头由客户端生成 | 实测取得 `device_id`、`device_secret` 和时钟信息。生产设备记录按主机隔离，初始化使用已有 V2 设备鉴权实现 |
| D01 GET `/api/v1/startup` | 启动信息，无业务参数 | 实测有 `user`、`web_image_prefix` 等。不能用启动成功证明账号有效 |
| D02 POST `/api/v1/auth/captcha` | 获取登录挑战，无业务参数 | 实测 `captcha_type=image`、`captcha_key`、正秒数 `expires_in`、Base64 GIF `image`。换图、到期、换设备或会话后旧挑战无效 |
| D03 POST M `/api/v1/sessions` | 账号登录。`username`、`password` 和 `captcha` 来自输入，账号和答案去两端空白，`captcha_key` 来自 D02。同一安装环境生成的 `device_uuid` 为 16–64 位字母、数字或连字符。`device_name`、`device_model`、`system_version` 由平台信息提供，各非空且 ≤512 字符 | 实测登录通过。取 `token` 或 `access_token`，与设备 UUID 绑定。挑战仅消费一次 |
| D04 GET `/api/v1/users` | 确认当前身份，无业务参数 | 匿名拒绝。实测以 `user.id` 正整数确定用户。退出清理本地会话，没有单独的退出请求 |

[鉴权协议来源与历史验证](#协议来源与迁移记录) · [登录后只读样本](../remaining-integration-status.md) · [补充账号边界](../supplement-resources.md)

## 公共参数字典

| 符号或字段 | 可传值 | 获取方式与限制 |
| --- | --- | --- |
| `P` | `page`、`limit` 正整数，默认 1、20 | 调用方按真实分页传入。标“仅 page”的路径不发 limit。未验证服务器上限 |
| `zone` | `0` 有码、`1` 无码、`2` 欧美、`3` FC2、`4` 动漫 | `JavdbZone.index`。可选分区的通用接口默认 3，在线浏览仅开放 0 和 3。可空字段省略与传 0 含义不同 |
| `id` | 非空 ASCII 字母、数字、下划线、连字符 | 对应列表或详情对象的 `id`，不传展示番号、本地前缀或分区后缀。演员跨区收藏取同一 actor.id |
| `kind` | `actors`、`series`、`makers`、`directors`、`codes` | 分别是演员、系列、制作商、导演和番号前缀。实体筛选字母顺序对应 `a/s/m/d/c` |
| `flags` | `m` 磁力、`c` 字幕、`s` 单体、`i` 预览图、`p` 可播放、`k` LTX 破解可播放、`l` LTX 破解磁链。`v` 仅协议校验允许，语义待核 | 从当前分区或实体可用筛选项选取，逗号拼接。普通目录 m/c/s/i，有码另有 k。演员 p/k/s/m/l/c，其他实体 m/c。见 [BrowseFilter](../../lib/features/javdb/browse_filter.dart) |
| `tags` | 同分区标签 ID，逗号分隔，无选项为空串 | D06 的标签或实体返回的筛选目录，逐个按 id 校验，不传中文名称 |
| `sort_by`、`order_by` | `release` 发行、`update` 磁力更新、`score` 评分、`hit` 热度、`want_watch_count` 想看数、`watched_count` 看过数。`asc` 升序或 `desc` 降序 | D07 默认 release/desc，最早发行用 release/asc。后两种人数排序用于演员。片单和搜索另见对应行 |
| `period` | 排行取 `daily/weekly/monthly`，默认 weekly | 来源为周期筛选。每周推荐的 period 为整数期号，不能混用 |
| `status` | `want_watch` 想看、`watched` 看过 | 源自观看记录或明确操作。应用的影片收藏只操作纯想看记录 |

## 搜索、目录和详情

| 编号与请求 | 作用、字段及来源 | 结果与证据 |
| --- | --- | --- |
| D05 GET `/api/v2/search` | `q` 非空关键词，影片将 FC2-PPV-数字规范为 FC2-数字。`type=movie` 默认，可传 actor、maker、director、series、code、list。P，可选 `movie_type=zone`、`movie_sort_by`、`movie_filter_by`。后两者为可选字符串，现有磁力筛选传 `magnets`，排序全集未证实 | 匿名影片查询被拒。登录实测七种 type 分别返回 movies、actors、makers、directors、series、codes、lists。影片取 `movies[].id/number`，精确匹配要求唯一 ID。`resolveMovie` 是本地匹配，纯数字在 FC2 模式补 FC2- |
| D06 GET `/api/v2/tags` | `type=zone`，读取该分区筛选目录 | 匿名拒绝。实测 0、3 两区 `tags[]` 分组中有标签、年份、月份等，按返回选项取值 |
| D07 GET `/api/v1/movies/tags` | 影片浏览或实体作品。P、sort_by、order_by、filter_by，实体另带 filter_by_tags。两种格式见下 | 匿名拒绝。实测两区目录、五类实体作品返回 movies、has_collected、current_page。分开传 m/c/s/i/k/v 均返回列表，不据此推定过滤效果 |
| D08 GET `/api/v4/movies/{id}` | 影片详情，id 来自搜索、推荐或列表 | 匿名拒绝。实测取 `movie`，其中 `id`、`number`、`type`、`review`、关联对象、封面与预览用于识别。review 可空 |
| D09 GET `/api/v1/movies/{id}/magnets` | 影片资源，id 同 D08 | 匿名拒绝。实测有数据和空数组两种 `magnets[]`，`hash` 为 40 位十六进制或 32 位 Base32，另读 name、size、created_at |
| D10 GET `/api/v1/movies/{id}/reviews` | 影片评论，id 同 D08，P | 实测从推荐取得影片 ID，返回 `reviews[]`，客户端过滤 null 项。仅协议层 |
| D11 GET `/api/v1/{kind}/{id}` | 取对应实体详情。ID 来自推荐、搜索、影片 actors[].id、maker_id、series_id、director_id 或该类收藏 | 实测 actors 返回 `actor`、`has_collected`、`tags`、`filter_tags`。按[解析器](../../lib/features/javdb/supplement_catalog_parser.dart)读取 filter_tags 可用条件及 tags[].videos_count 分类计数。单体分类 28 与基本条件 s 合并时提交 s。收藏态只认布尔值或数值 0/1。登录实测另四类均有 share_info、has_collected 及对应 series、maker、director、code 对象 |

**D08 并发读取（2026-12-27）**　[补充目录](../../lib/features/javdb/supplement_catalog.dart)按账号、会话版本和影片 ID 合并正在进行的分类、详情与普通想看状态读取。各入口仍校验所需字段，成功或失败后均移除共享请求。D23、D24 写入前后的 D08 核对各自发起新请求。较早的详情响应仍可提供影片资料，不能覆盖新核对的想看状态。见[离线并发回归](../../test/supplement_test.dart)。

**D11 演员收藏状态（2026-12-26）**　多个按钮共享同一演员的查询，最多并行读取 3 位演员的状态。排队期间最后一个监听者离开且[状态提供者](../../lib/features/javdb/supplement_favorite_status.dart)已释放时，跳过尚未开始的读取。已发出的读取可完成，仍须校验账号和演员 ID。D20 提交及其前后核对独立执行。见[离线队列回归](../../test/db_actor_favorites_test.dart)。

### D07 的两种格式

- 分类浏览传 `filter_by={zone}:t:{flags}:{tags}:{year}::{month}`。年份可空或 1900–9999，月份可空或 1–12，从目录选择。空段也保留。例如 `3:t:m,c::::5`，表示 FC2、磁力、字幕、五月。
- 实体作品无标志时传 `filter_by={zone}:{字母}:{id}`，有标志时传 `{zone}:{字母}:{id}:{flags}::`。两者都传 `filter_by_tags={tags}`，即使为空也保留。虚构示例 `0:a:DemoActor:m,c::`。编码前组装，查询组件只编码一次。

## 发现与排行

| 编号与请求 | 用途与参数 | 结果与证据 |
| --- | --- | --- |
| D12 GET `/api/v1/rankings` | 影片排行，`type=zone`、`period` 为周期 | 匿名拒绝。实测取 `movies[]`，不传 P |
| D13 GET `/api/v1/rankings/actors` | 演员月榜，固定 `type=0`，无周期 | 匿名拒绝。实测取 `actors[]`。曾验证传周期不能区分榜单 |
| D14 GET `/api/v1/rankings/playback` | 播放排行，`filter_by=zone`、`period` 为周期。产品传 0 | 匿名拒绝。实测取 `movies[]`。其他分区值未证实有独立效果 |
| D15 GET `/api/v1/movies/top` | Top 250。`type/type_value` 取 `year/年份`（1900–9999，优先）、`video_type/zone` 或 `all/all`。P、`start_rank` 从 1 开始、`ignore_watched=true/false` 默认 false | 匿名拒绝。实测取 movies、current_page。应用每页 20，末页 10，起始排名为此前页数 ×20+1 |
| D16 GET `/api/v1/actors/recommend` | 演员推荐，无业务参数 | 实测 `new_actors/monthly_actors/recommend_actors` 三组，提供 id、avatar_url、name 等。月排名子集与 D13 分开 |
| D17 GET `/api/v1/movies/recommend` | 每周推荐，`period=-1` 最新，或 D18 的正整数期号 | 实测最新与指定期均返回 `period` 和 `movies[]`，样本有 id、number、cover_url，缺 type。单期无 P |
| D18 GET `/api/v1/movies/recommend_periods` | 往期目录，P，应用 limit=3 | 实测默认分页和 limit=3 均返回 `periods[]` 和 `current_page`。期号与创建时间取目录，详见[每周推荐](../weekly-recommendations.md) |

## 个人记录与片单

| 编号与请求 | 作用、字段及来源 | 结果与证据 |
| --- | --- | --- |
| D19 GET `/api/v1/users/collected_{kind}` | 当前账号分类型收藏，仅 page。kind 取字典五个复数值，应用取 actors | 五类匿名均拒绝，登录后均成功解析。解出与 kind 同名的数组。账号记录不按浏览分区拆分 |
| D20 POST M `/api/v1/actors/{id}/collect_actions` | 演员收藏。`name=collect` 添加，`name=uncollect` 取消。路径取 D11 的 actor.id | [早期参数线索](https://github.com/ANDonekey/javapi/blob/master/JavDB%20API/authenticated.md#post-apiv1actorsscollect_actions)与[历史实网双向验证](../remaining-integration-status.md#补充演员收藏取消模拟器实网回归2026-12-13)。核对同一演员 `has_collected`，本次仅验证登录态详情布尔字段和收藏列表，未写 |
| D21 GET `/api/v2/users/review_movies` | 账号影片列表，status、仅 page | 匿名拒绝。实测取 `movies[]`，应用选 want_watch |
| D22 GET `/api/v1/users/recent_viewed` | 站点最近浏览，无业务参数 | 匿名拒绝。实测取 `movies[]`，与应用本地历史独立 |
| D23 POST `/api/v1/movies/{id}/reviews` | 写观看记录。`status`、`score` 整数 0–5 默认 0、`content` 文字默认空。应用传 want_watch、0、空串 | 代码。核对 D08 的 review.status。已有评分、非空评论或看过记录时停止 |
| D24 DELETE `/api/v1/movies/{id}/reviews/{reviewId}` | 删除纯想看。id 为影片 ID，reviewId 为该片 review.id 正整数字符串，只有公共查询参数 | 代码。核对 D08 的目标记录状态，不能拿影片 ID 替代记录 ID |
| D25 GET `/api/v1/lists` | 我的片单，P、`sort_by=created` 默认，适配层接受字符串，其他排序待核 | 匿名拒绝。登录实测 lists、current_page |
| D26 GET `/api/v1/lists/{id}` | 片单详情，ID 取 D25、D27 或 D28 的片单 | 实测 `list`、`is_creator`、`has_collected`、`share_info` |
| D27 GET `/api/v1/lists/related` | 关联片单，`movie_id` 来自影片对象，P | 实测 `lists[]`、`current_page`，列表提供片单 id |
| D28 GET `/api/v1/lists/simple` | 影片相关的精简片单选择，`movie_id` 同上 | 匿名拒绝。实测取 `lists[]` |
| D29 POST `/api/v1/lists/{id}/movie_actions` | 操作指定片单，路径取片单 id，`movie_id` 取影片 id，`name=add/remove` 取操作意图 | 仅协议层，未提交。响应信封不能单独证明成员变更，需核对有权读取的片单 |

## 图片

**D30 GET** `https://tp.mllsh.com/{原路径}` 或 `https://c0.jdbstatic.com/{原路径}`。封面、预览和头像使用响应里的完整地址与原查询串。独立客户端仅发公开图片请求，Referer 为 `https://javdb.com/`，无凭据和设备头，不跟随跳转。HTTP 200 且 ≤16 MiB，接受已识别的原图或站点包装图。实测 D16 的一个头像由[图片客户端](../../lib/features/javdb/javdb_images.dart)解包成功，未分别验证两个域的全部格式。

**D30 接收限制（2026-12-26）**　客户端在收到响应头后检查声明的长度，再逐块累计实际字节数。任一超过 16 MiB 即中止该图请求。缺少长度时仍检查实际字节数。上限包含包装字节，恰好达到上限的合法图片仍可读取。[离线回归](../../test/javdb_test.dart)覆盖分块超限、边界值和取消隔离。

**D30 图片离屏（2026-12-28）**　沿用[资料库公开图片的读取与取消规则](javbus.md#图片和头像)。最后一个读者释放后，中止对应图片请求。两处 CDN 仍使用独立公开通道、固定 Referer 和原有长度上限。[离线页面回归](../../test/catalog_image_lifecycle_test.dart)在 HTTP 请求层检查两个域名的取消及重新进入，未重新验证实站。

**D30 图片调度（2026-12-28）**　两个 CDN 的公开图片与 P23 资料库图片共用[下载名额和排队规则](javbus.md#图片和头像)。磁盘命中直接返回。队列不改变请求头、域名限制、解包和响应判据。本次通过虚构站点混合来源测试，未重新验证实站。

[实体与写入适配](../../lib/features/javdb/supplement_catalog.dart) · [演员历史回归](../../test/db_actor_favorites_test.dart) · [第三方协议许可](../../assets/licenses/javdb-cli-LICENSE.txt)

## 协议来源与迁移记录

业务端点参考 [javdb-cli 的 MIT 实现](https://github.com/FlanChanXwO/javdb-cli/tree/2ffca5888b021e06833a813ef4cff3b4bc65b57f)，由项目改写为 Dart，随应用保留[许可文件](../../assets/licenses/javdb-cli-LICENSE.txt)。未引入 CLI、批量抓取、反向搜图或自动域名发现。D20 的公开资料只作为参数线索，客户端独立实现。V2 设备鉴权依据[官方 1.9.44 发布包](https://github.com/bdvajstudio/javdb/releases/tag/v1.9.44)的请求观测独立实现，未纳入官方二进制、源码或图片。

### 设备与账号生命周期

2026-12-15 起普通入口 `0.1.93+94` 使用 V2，不再回退 MD5。设备初始化与业务签名复用 crypto 的 HMAC-SHA256。业务签名以 JD2、方法、路径、实际编码的查询串、请求体摘要、时间、随机数与设备 ID 为输入。表单按实际编码取摘要，multipart 使用 UNSIGNED。设备密钥按 UTF-8 使用。

并发首次请求共用一次初始化。设备凭据由 FlutterSecureStorage 按 `javdb.device.v2.<host>` 隔离，账号会话使用 `javdb.session.v1`。退出保留设备记录，设备失效仅清除设备凭据，下一次显式请求再初始化。账号切换丢弃旧请求。D03 由 SupplementSession 注入 `authDeviceInfo`，仅提交时读取平台信息，缺失或账号已变则停止。恢复会话时按存储的设备标识创建 Client，用 `replaceSession` 装入会话，以 D04 确认有效性。

`JavdbApi` 通常保留 data 内的分页、实体包装与未知字段，`movie()` 提取 data.movie。明确的列表方法返回 Map 列表。已知身份拒绝报告 `JavdbAuthRequired`，响应异常或业务拒绝报告 `JavdbFailure`。以下示例假设已导入 javdb_client.dart、javdb_api.dart、javdb_models.dart 与 javdb_session_store.dart，并持有已验证的 JavdbSession session。

```dart
final client = JavdbClient(
  deviceUuid: session.deviceUuid,
  deviceStore: const SecureJavdbDeviceStore(),
);
client.replaceSession(session);
final api = JavdbApi(client);
try {
  final data = await api.browse(page: 1); // 默认 FC2
  final movies = javdbItems(data, 'movies');
  // 由 Repository 将 movies 映射到业务状态。
} finally {
  client.close();
}
```

### 历史验证

- 2026-12-11 初版覆盖当时 33 个方法与路径组合，14 项新增夹具回归通过。格式、分析及 Android debug 构建通过，首次默认并发出现图片收藏等待失败，降低并发复跑 671 项通过，2 项激活正向测试因缺外部口令跳过。Dart 只读实测恢复会话、两页 FC2 各 20 条且不重复、5 类标签、周榜 60 条、单个 PPV 搜索与详情一致、3 条磁力及封面解包。当时未验收登录提交、写入或设备界面。
- 2026-12-12 D06 的 FC2 和动漫均返回五个基本条件、年月及四档时长（45、90、120 分钟为分界）。FC2 另有 55 个标签，动漫的主题、角色、行为、体型、服装、其他分别为 26、42、30、8、15、2 个。数量仅代表样本，排序来自菜单，目录不证明所有组合生效。当天修正月份编码，接入[分区筛选](../supplement-browse.md)和[统一搜索](../unified-search.md)。当时 D05 的影片结果缺少类型，须保留分区上下文。动漫榜单的对照见[分区核验](../discovery-and-favorites.md#动漫分区只读核验2026-12-12)。
- 2026-12-15 匿名实测设备初始化、启动、演员推荐及验证码。普通包另验登录、15 项登录态只读请求及冷启动恢复。D13 传入日、周、月、年或无效字符串得到相同列表，补周期字段也未区分。D16 的月排名是完整月榜的子集，[样本位置](../actor-browse.md)不能推断选取公式。
- 2026-12-18 增加 D17、D18，期次、日期和缓存边界见[每周推荐](../weekly-recommendations.md)。后续验收见[接入状态](../remaining-integration-status.md)。
