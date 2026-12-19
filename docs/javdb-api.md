# JavDB Dart 协议层

## 每周推荐读取（2026-12-18）

新增 `weeklyRecommendations(period: -1 或真实期号)` 与 `recommendationPeriods(page, limit)`，分别请求 `/api/v1/movies/recommend` 和 `/api/v1/movies/recommend_periods`。前者单期完整返回，不发送影片分页、分区、排序或资源参数；后者用于往期目录分页。沿用现有设备签名与补充会话，只读，不增加依赖或服务端。推荐行缺失类型时，适配层通过现有影片详情确认已支持范围；日期、缓存与验证边界见[每周推荐](weekly-recommendations.md)。下文早期接口计数保留为对应日期的历史记录。

## V2 设备鉴权迁移（2026-12-15）

普通入口 `0.1.93+94` 按维护者要求删除旧 MD5 `jdsignature`，不保留降级请求。默认 API 使用官方 APK 内置的 `apidd.spthgb.com`，仅另允许同包确认的 `apidd.czssdgz.com`；不自动换域，不跟随重定向。

首次业务请求前使用独立匿名通道 POST `/api/v2/devices`，JSON 声明 Android、official 和当前协议版本。初始化使用官方 V2 bootstrap HMAC-SHA256；成功取得设备 ID、设备密钥与服务器时钟后，业务请求使用 `X-JD-Device`、`X-JD-Ts`、`X-JD-Nonce`、`X-JD-Sign`。规范串包含 JD2、方法、路径、原始编码查询、请求体摘要、时间、随机数与设备 ID；表单摘要对应实际 URL 编码，multipart 按真实协议使用 UNSIGNED。设备密钥字符串按 UTF-8 用于 HMAC，不按十六进制或 Base64 解码。

登录专用表单仍需 `device_uuid`、`device_name`、`device_model` 和 `system_version`，不能用 V2 设备鉴权头替代。`login()` 显式启用受保护的登录设备参数；UUID 继续使用原安全会话内的稳定设备标识，型号与系统信息复用现有 `PlatformActions.systemInfo()`，名称标明 JNext。仅登录提交时读取，不增加启动请求；普通列表与设备初始化不附带这些表单字段。纯 Dart 登录调用需注入 `authDeviceInfo` 提供这三个描述字段，普通应用由 `SupplementSession` 注入；不会回到硬编码 Pixel 型号。账号在设备信息读取期间变化或信息缺失时，停止提交。

设备凭据以 `javdb.device.v2.<host>` 独立保存在 FlutterSecureStorage，属于安装设备，账号 Token 继续使用原 `javdb.session.v1`。退出账号不删除设备凭据，不清理收藏、草稿、激活或旧账号记录。并发首次请求共用初始化；设备失效只清除设备凭据，下一次显式请求才重新初始化，不自动重发业务请求。时间偏差仅修正之后的签名，不重放当前读写。旧账号 Token 不迁移、不导出，是否有效以新协议读取账号接口为准。

协议来源为 [官方 1.9.44 发布包](https://github.com/bdvajstudio/javdb/releases/tag/v1.9.44) 的请求观测与独立重实现；原有业务端点的 MIT 来源保持如下。不复制官方二进制、源码或图片入库，不新增依赖、数据库、后台任务或服务端。初始化是额外的公共传输操作，不计入原有 34 个业务方法／路径组合。

独立真实匿名验证：设备初始化、启动、演员推荐与图形验证码读取成功；其余需要账号的目录、搜索和榜单在匿名请求下明确返回鉴权要求。普通包随后完成真实登录、新会话下 15 项只读接口及冷启动恢复验证；范围和未验收项以[接入状态](remaining-integration-status.md)为准。


迁移位置：`lib/features/javdb/`。以 [javdb-cli](https://github.com/FlanChanXwO/javdb-cli/tree/2ffca5888b021e06833a813ef4cff3b4bc65b57f) 的 MIT 协议实现为来源，改写为 Dart，复用项目已有 Dio、FlutterSecureStorage 与 crypto；不运行 Go、CLI 子进程或独立服务端。第三方许可随应用资源保留于 [许可文件](../assets/licenses/javdb-cli-LICENSE.txt)。

该模块可独立调用；2026-12-12 已经由补充资源适配层接入现有列表、详情、搜索及独立账号恢复，后续接入发现与普通影片想看，当前范围见 [接入说明](supplement-resources.md) 和 [发现与影片收藏](discovery-and-favorites.md)。CLI 的命令行、磁盘目录、批量抓取、反向搜图及自动域名发现不属于 33 个接口迁移。不会把网站播放排行解释为在线播放能力。播放排行的历史 FC2 参数返回普通影片，因此页面展示实际全站榜，不承诺分区；最新验证边界见 [接入状态](remaining-integration-status.md)。

## 调用与返回

`JavdbClient` 负责 V2 设备初始化、签名、超时和响应信封；`JavdbApi` 提供下表各操作；`JavdbImages` 通过独立无账号通道下载并解包封面。列表每次读取一页，页码从 1 开始，不自动翻页或轮询。返回 `data` 内的 Map，保留分页与未知字段；`movie()` 解出 `data.movie`，明确的列表方法返回 Map 列表。实体详情保留 `data` 内实体包装，片单详情保留 `list` 和权限字段。

```dart
final client = JavdbClient(
  deviceUuid: JavdbClient.newDeviceUuid(),
  deviceStore: const SecureJavdbDeviceStore(),
);
final api = JavdbApi(client);
try {
  final data = await api.browse(page: 1); // 默认 FC2
  final movies = javdbItems(data, 'movies');
  // 由 Repository 将 movies 映射到业务状态。
} finally {
  client.close();
}
```

调用方导入 `javdb_client.dart`、`javdb_api.dart` 和 `javdb_models.dart`。需要登录时，先 `loginCaptcha()` 展示返回的 GIF，再把同一个 challenge 与用户输入交给 `login()`；验证码一次使用，刷新、过期、切换会话后失效。登录成功会装入当前 Client，并返回 `JavdbSession`。调用方可用 `SecureJavdbSessionStore.write(session.encode())` 保存，恢复时根据其中的设备标识创建 Client，再 `replaceSession(session)`。密码和验证码不持久化；该存储使用独立的 `javdb.session.v1` 键，不能替代原站登录存储。

默认 FC2 分区值为 3，普通 AV 与 FC2 共用接口，通过分区参数区分；当前枚举包含参考 CLI 的四类及新增动漫分类 `4`，不等于站点只有五个分类。动漫分类 `4`，2026-12-12 已只读核验其分类列表；动漫参数用于三类排行的返回不能作为可用动漫榜单，详见 [动漫分区核验](discovery-and-favorites.md#动漫分区只读核验2026-12-12)。账号收藏、浏览记录和个人片单是站点全局数据，不能宣称其天然只含 FC2；演员月榜按数字分区查询，当前仅开放已验证的有码 `type=0`。详情及磁力通过站点稳定 ID 查询；`resolveMovie()` 将 `FC2-PPV-数字` 规范为 `FC2-数字`，只接受唯一精确番号结果，不选择模糊搜索首项。

## 35 个方法／路径组合（原迁移 33 个，新增演员收藏与演员推荐）

下列 `{kind}` 只表示表中明确列举的值；同路径的查询参数和片单 add/remove 不重复计数。合计 28 GET、5 POST、1 DELETE。

| Dart 操作 | 方法与路径 | 数量 |
| --- | --- | ---: |
| `startup` / `user` | GET `/api/v1/startup`、`/api/v1/users` | 2 |
| `loginCaptcha` / `login` | POST `/api/v1/auth/captcha`、`/api/v1/sessions` | 2 |
| `search` / `tags` | GET `/api/v2/search`、`/api/v2/tags` | 2 |
| `browse` / `entityMovies` | GET `/api/v1/movies/tags` | 1 |
| `movie` | GET `/api/v4/movies/{id}` | 1 |
| `magnets` / `comments` | GET `/api/v1/movies/{id}/magnets`、`/reviews` | 2 |
| `entity` | GET `/api/v1/{kind}/{id}`，kind 为 actors、series、makers、directors、codes | 5 |
| `actorRecommendations` | GET `/api/v1/actors/recommend` | 1 |
| 三类排行 | GET `/api/v1/rankings`、`/rankings/actors`、`/rankings/playback` | 3 |
| `top250` | GET `/api/v1/movies/top` | 1 |
| `collected` | GET `/api/v1/users/collected_{kind}`，kind 同上五类 | 5 |
| `collectActor` | POST `/api/v1/actors/{id}/collect_actions`，multipart `name=collect/uncollect` | 1 |
| `reviewMovies` / `recentViewed` | GET `/api/v2/users/review_movies`、`/api/v1/users/recent_viewed` | 2 |
| `markMovie` / `deleteReview` | POST `/api/v1/movies/{id}/reviews`；DELETE `/api/v1/movies/{id}/reviews/{reviewId}` | 2 |
| 片单读取 | GET `/api/v1/lists`、`/lists/{id}`、`/lists/related`、`/lists/simple` | 4 |
| `addToList` / `removeFromList` | POST `/api/v1/lists/{id}/movie_actions` | 1 |

2026-12-15 演员接口实测修正：`/api/v1/rankings/actors` 的 `type` 为数字分区，不是周期；当前演员月榜仅开放已验证的 `type=0`。`daily/weekly/monthly/yearly` 和无效字符串均返回同一列表，`type=0` 增加 `period` 同样不区分周期，不能据 HTTP 200 宣称日／周／年榜可用。`/api/v1/actors/recommend` 返回 `new_actors`、`monthly_actors`、`recommend_actors` 三组；当次为 9／9／26 位，完整月榜为 94 位。推荐月排名的 9 位都在完整列表中，但不是前九位；选择公式未知，不能当作完整榜单预览。数量不写死，显示名“推荐”不改变原协议字段。产品实现见[演员浏览](actor-browse.md)。

## 失败与维护边界

2026-12-12 分类筛选目录核验：复用模拟器现有会话只读请求 `/api/v2/tags?type=3` 和 `type=4`。两者基本组均返回可播放、可下载（磁力）、含字幕、单体影片、含预览图五项；均返回年份、月份和四档时长（45 分钟以内、45–90、90–120、120 分钟以上）。FC2 另有一组 55 个标签；动漫另有主题 26、角色 42、行为 30、体型 8、服装 15、其他 2 个标签。数量是当次快照，UI 应按真实目录动态显示。这证明原生目录提供这些条件，不等同每个条件及组合的实际效果均已验证。排序不在该目录响应中；发行日期正倒序、磁力更新、评分、热度来自原生菜单的协议记录，仍需逐项实网回验。未变更有码、演员、类型页面，未接入新的产品筛选项。

HTTP 200 仍检查 `success`；已知 JWT 拒绝返回 `JavdbAuthRequired`，格式异常和服务端拒绝抛出 `JavdbFailure`，不伪造空列表。请求不自动重试，写入超时／结果不明由调用方先只读核对；成功回执也不等于写后回验。切换会话取消并丢弃旧请求，避免旧账号响应回流。客户端不记录原始请求、服务器消息、密码或 Token。

API 主机限定上述官方 APK 已核实的两个 HTTPS 域名，不跟随重定向，不自动切镜像。图片仅允许已核实的两个 CDN，单独解包普通图片或首字节 XOR 载荷，不携带账号 Token；图片缺失仍按失败处理，缩略图回退和具体格式的平台渲染由后续页面接入处理。

签名、版本字段、镜像和图片包装均为第三方非官方协议，站点变更后需要重新核实。`crypto 3.0.8` 作为既有直接依赖用于 V2 的 SHA-256 与 HMAC 签名，旧 MD5 请求签名已删除，锁定版本不变；不新增原生插件、数据库、后台任务或缓存。模块本身使用 Dart/Dio，可在 Android/iOS 编译；安全存储复用已有插件，平台设备行为仍需分别验收。

## 验证记录

2026-12-11：14 项新增虚构夹具回归通过，包含全部 33 个方法／路径、签名固定向量、FC2 筛选、精确番号解析、登录验证码一次性及刷新竞态、会话切换、错误脱敏、无重试写入、独立安全存储和图片解包。测试不包含真实账号响应。

格式、静态分析及 Android debug 构建通过；全量降低并发复跑 671 项通过，2 项激活正向测试因未提供仓库外口令跳过。首次默认并发运行仅既有图片收藏异步等待用例失败，未修改其业务代码。本轮没有安装设备包。

使用本次 Dart 模块真实只读验证：恢复会话有效；FC2 列表两页各 20 条、无重叠且均为 FC2；5 类标签、60 条周榜；单样本 PPV 番号精确搜索与详情一致、3 条磁力；封面解包成功。原调研实现的 33 接口实网结果不等同本次 Dart 全部实网通过：本次未重新进行真实登录提交、收藏／评论／片单写入，也未进行页面或设备验收。

2026-12-12 筛选实现：FC2 与动漫目录均已接入共用面板，排除可播放及时长，月份正确写入七段编码的第七段；仅月份查询也可提交。具体产品规则及复用边界见[片源库分区与筛选](supplement-browse.md)，逐项实网验证以接入状态为准。上述“未接入新筛选项”为此前调研状态。

2026-12-12 统一搜索：补充搜索按 movie_type=0／3／4 接入同一结果列表，各路独立分页。实网响应不含 type，不能从全部搜索结果可靠区分动漫；通过明确分区保留分类上下文。实现与验收见[影片统一搜索](unified-search.md)。
