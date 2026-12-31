# JavBus · 资料库、论坛和个人账号

[供应商目录](README.md) · 2026-12-24 · [主站](https://www.javbus.com/) · [论坛](https://www.javbus.com/forum/) · [传输](../../lib/features/library/javbus_client.dart)

[登录](#登录与验证码) · [影片与演员](#影片与演员) · [演员收藏](#影片库收藏) · [论坛](#论坛读取) · [帖子收藏](#帖子收藏) · [发帖和互动](#发帖和互动) · [我的与账号](#我的与账号) · [消息](#消息) · [图片](#图片和头像)

## 通用约定

- 基址 `https://www.javbus.com`，下表以根路径开头。站点业务限定同主机 HTTPS 443、无 URL 用户信息。备用域名只用于[站内链接识别](../../lib/shared/data/site_links.dart)，不向其发送账号 Cookie。页面使用 `Accept-Language: zh-CN,zh;q=0.9`，有来源页的普通请求带 Referer 及 `X-Requested-With: XMLHttpRequest`。连接和接收超时分别为 12、15 秒。
- 默认 GET 返回 HTML，表单 POST 默认 URL 编码，上传另标 multipart。`{…}` 表示变量，`[ ]` 表示路径可省略部分。动态查询串从同站链接或表单 action 解析。示例中的省略号表示沿用当前链接的其余字段。页码从 1 起，后续只跟随同一业务上下文的有效下一页。HTTP 200 也可能是登录页、验证页、权限提示或 XML 包裹的错误。403 表示访问被拒，429 表示限流。404 需结合目标和站点提示判断。网页请求最多 6 次，POST 遇 307/308 时不重发。`/doc/driver-verify`、`#ageVerify` 与访问挑战都不作为空列表。
- 除注明公开外，账号操作需要当前账号对应的论坛或资料库会话。`uid` 用户、`fid` 版块、`tid` 主题、`pid` 楼层记录、`favid` 收藏记录各自独立。`pid` 不能用画面里的楼层序号代替。`formhash` 是当前表单提供的校验值，随账号和表单变化。
- **登录实测**使用项目原生客户端与解析器，论坛核实本人身份，资料库核实根会话及收藏菜单。**公开实测**为同日浏览器未登录样本。**表单**只说明读到控件，**历史**引用既有实站记录，**代码**只说明客户端支持。账号变更、读取即已读和其他业务写入本轮均未主动执行。表格中的示例值只代表已知取值。

**客户端会话保存（2026-12-26）**　页面、跳转和同站媒体仍按每次响应处理 Cookie。[会话仓库](../../lib/features/auth/auth_repository.dart)在串行写入时比较当前账号修订号与完整会话摘要。与安全存储中已读或已成功写入的内容一致时跳过写入。身份字段、Cookie 作用域、有效期或续期时钟变化均参与比较。写入失败后允许再次保存，退出或失效时清除记录。[离线回归](../../test/auth_test.dart)覆盖这些保存条件，B05 身份核对和登录成功判据不变。

**主站连接与并发读取（2026-12-27）**　[主会话](../../lib/features/auth/auth_repository.dart)独立持有 Dio 与连接池，空闲连接最多保留 12 秒，服务端可提前断开。登录挑战、退出核对使用的临时客户端和公共图片客户端仍各自独立。连接与接收超时、Cookie、重定向及响应判据不变，不增加请求重试。

[资料库](../../lib/features/library/javbus_repository.dart)对 B10–B17 的列表、目录和详情读取只合并尚未完成的相同 GET。仓库实例、目标 URI、资源范围、账号及其会话版本、收藏版本、缓存代次均须一致。各调用方仍独立解析内容和分页，成功或失败即移除共享项。B15 的演员资料和同范围首批作品可共享同页。B18 动态资源、独立取控件、提交与回验、论坛和个人业务均不走这条合并路径。未调整站点参数或副作用。

2026-12-27 Android 17 ARM64 手机模拟器在已登录状态下验证 B05、P02 手动刷新、B10 首页、B13 目录和 B15 演员资料及作品展示。连接复用按临时 Profile 记录核对，同时触发相同请求、账号切换、失败重试与 B17 动态参数缺失通过[离线回归](../../test/javbus_concurrent_reads_test.dart)覆盖。未进行真实写入、退出或失效测试。

**编号说明**　B 对应资料库与身份，F 对应论坛，P 对应个人业务和图片。同一路径可按业务语义分列，尤其是 B17 与 B21，编号不等于请求次数。

## 登录与验证码

[AuthRepository](../../lib/features/auth/auth_repository.dart) · [表单和身份解析](../../lib/features/auth/javbus_auth_parser.dart) · [历史接入与验收记录](../remaining-integration-status.md)

| 编号与请求 | 作用、参数和来源 | 结果与证据 |
| --- | --- | --- |
| B01 GET `/forum/member.php?mod=logging&action=login` | 申请登录表单，无账号参数。取 `form[id^=loginform]` 的 action、隐藏字段、安全问题选项与验证码声明 | 登录实测。action 带 mod、action、loginsubmit、loginhash，后两者取当次页面 |
| B02 GET `/forum/misc.php?mod=seccode&action=update` | 验证码更新。`idhash` 取 seccodejs 的 src 或 updateseccode 第一个参数，`modid` 取同一声明。登录为 `member::logging`，其他表单按原值。登录刷新附 `_` 为客户端微秒时间戳 | 实测脚本含图片相对路径。提取字符串，不执行脚本 |
| B03 GET `/forum/misc.php?mod=seccode&update={动态值}` | 读取验证码。保留 B02 中 img.src 的 idhash 等原查询字段，使用同一 Cookie 和表单 Referer | 实测 PNG，要求 image 类型、非空、≤1 MiB。刷新后仅用新图 |
| B04 POST `/forum/member.php?mod=logging&action=login&…&inajax=1` | 登录。沿用 B01 action。隐藏字段 `formhash` 必填，`referer/handlekey/seccodehash/seccodemodid` 按表单提供。`loginfield=username`、`username`、`password` 来自用户输入，`questionid` 取选项（无问题取 0），`answer` 为对应答案或空，`seccodeverify` 为当次识别结果，`cookietime=2592000`、`loginsubmit=true` | 实测成功。登录响应与验证后的身份分开判断，验证码错误不能当作密码错误 |
| B05 GET `/forum/` | 确认当前用户和未读提示，无参数。普通访问也可能返回访客页 | 登录实测。`discuz_uid`、个人空间链接与退出入口交叉核验，兼容 `#um`。仅查询红点不进入提醒分类 |
| B06 GET `/api/uc.php?time={time}&code={code}` | 建立或清理资料库会话。读取登录或退出响应里同站脚本 src，保留非空 time、code 及原参数。只认根路径，同站 HTTP 升级为 HTTPS，最多识别 64 条 | 登录实测取得根路径 `bus_auth`。论坛登录有效与资料库会话有效分别判断 |
| B07 GET `/member.php?mdl=logout` | **退出写入**。取本人资料库首页的原始退出链接及所附参数 | 历史。以根路径会话消失为准 |
| B08 GET `/forum/member.php?mod=logging&action=logout&formhash={值}` | **退出写入**。只使用 B05 中本人当次退出链接，保留附带参数 | 历史。需要重新确认为访客。仅清掉本机凭据不能证明网站退出 |

## 影片与演员

[请求构造](../../lib/features/library/javbus_repository.dart) · [HTML 解析](../../lib/features/library/javbus_parser.dart)

影片列表使用请求 Cookie `existmag=all`（全部）或 `mag`（有磁力），由范围选择决定。演员目录不附加该范围覆盖。列表读 `a.movie-box`，演员目录读 `a.avatar-box`。带分类时不同时拼关键词。单个分类或实体 ID 来自站点链接末段，长度 1–64，字母、数字、下划线，非类型实体也可带连字符。

| 编号与请求 | 作用、参数和来源 | 结果与证据 |
| --- | --- | --- |
| B10 GET `/`、`/page/{n}` | 影片首页与翻页。n 取下一页链接。首页另提供公告域名、账号菜单及收藏入口 | 首页和第二页均登录实测。每页条数取响应 |
| B11 GET `/search/{q}&type=&parent=ce` | 搜索影片。输入去两端空白，将内部空格换成加号后做路径组件编码（空格对应 %2B）。type 为空，parent 固定 ce，两个 & 都在路径里 | 登录实测有结果。翻页保留站点生成的整个路径 |
| B12 GET `/genre`、`/genre/{ids}[/{n}]` | 类型目录和分类影片。ids 从分类链接取得，同站多选用连字符连接 1–200 个类型 ID | 登录实测目录和两项组合有影片卡，单分类也在登录态复验。多选见[分类约定](../supplement-browse.md) |
| B13 GET `/actresses[/{n}]` | 演员目录，无搜索词，n 来自后页 | 登录实测首页和第二页。卡片返回姓名、头像、演员地址 |
| B14 GET `/searchstar/{q}[/{n}]` | 演员搜索，q 为去边界空白后的名字，按单个路径组件编码 | 登录实测目录返回的姓名可命中并解析演员卡片。另一次公开查询返回 404。需同时匹配搜索路径和明确无结果文案 |
| B15 GET `/star/{id}[/{n}]` | 演员资料和作品，ID 取目录、影片或收藏里的演员链接。首页读资料与首批作品 | 登录实测。演员 ID 可用于识别身份，未见直接收藏所需控件，详见 B22 |
| B16 GET `/studio/{id}[/{n}]`、`/label/{id}[/{n}]`、`/series/{id}[/{n}]` | 制作商、发行商、系列作品。ID 取影片资料或对应收藏卡片，三类不可互换 | 三类登录实测均有影片列表 |
| B17 GET `/{movieCode}` | 影片详情。取影片卡片链接的单段编号，规范为大写，首位字母或数字，总长 2–100，可含下划线和连字符 | 登录实测。资料、演员及实体链接、封面、预览、资源变量和各对象的独立收藏控件。解析同类影片时按区块标题区分复用相同 DOM ID 的论坛热帖 |
| B18 GET `/ajax/uncledatoolsbyajax.php` | 资源表。查询 `gid` 取详情脚本数字 ID，`lang` 取 zh/en/ja，`img` 取同页 `/pics/` 相对路径，`uc=0`，`floor` 客户端随机整数 1–1000，Referer 为该影片 | 公开与登录实测当前页四个变量及返回的表格行。读同一 tr 的磁力、名称、大小、日期和标记。只认明确空提示，异常页不代表空资源 |

## 影片库收藏

[SiteFavorites](../../lib/features/auth/site_favorites.dart) · [三类关注](../maker-follows-validation.md)

**B20 GET** `/member/&mdl=favor&…`。从本人首页菜单原样解析。首个 `&` 位于路径，可能另有查询串。后页读取同类别的 page 正整数。登录态实测五类地址都可读，样本有卡片容器和空态两种结构，只有明确空态才可解释为零条。

| sort | 作用 | 附加条件 | 身份来源 |
| --- | --- | --- | --- |
| 0 | 影片 | `mod=ce` | movie-box 的编号 |
| 1 | 制作商 | 排除 `mod=uc` | studio 链接 |
| 2 | 发行商 | 同上 | label 链接 |
| 3 | 系列 | 同上 | series 链接 |
| 4 | 演员 | 同上 | avatar-box 的 star 链接 |

**B21 GET** `/{movieCode}` 是 B17 的登录态响应。`input#token` 提供页面 token，`.info` 中目标对象的 `.mypointer[value]` 提供独立 code。演员匹配 `.starfav` 同一行唯一的 star 链接，制作商、发行商、系列须匹配各自资料行，影片排除其他对象控件。状态来自 title 或心形样式。身份不匹配、控件缺失或状态未知时不可提交。

**演员收藏查询（2026-12-27）**　客户端从影片详情中的演员链接或先前精确匹配的控件取得候选影片地址。目录刷新保留已有的影片地址，旧摘要中的 `/actresses` 会被忽略。依次尝试已知影片、B15 首部作品、B11 演员名搜索结果和 B15 剩余作品。一次查询按影片稳定 ID 去重，忽略链接的查询串和片段。候选页须返回 HTTP 200 且匹配目标演员 ID。搜索要求登录、验证、拒绝访问或限流时停止，普通搜索故障仍可尝试剩余作品。再次进入或执行写入前重新读取控件。见[第十一批只读对照与离线回归](../optimization-results.md)。

**跨启动复用影片编号**　当首部作品未命中、后续候选成功，或失效来源被替换时，按主站账号和演员稳定 ID 在现有浏览缓存内记录一个已验证影片编号。直接命中首部作品时不新增记录。进程重启后先按编号构造同站 B21 地址，只在新响应中读取目标演员的状态、code 与 token。候选缺失或身份不符时按原顺序查找，全部未匹配时丢弃旧编号。限流、验证或访问拒绝不触发后续试探。收藏写入仍按 B22 执行。见[来源回归](../../test/actor_source_test.dart)和[第十二批对照](../optimization-results.md)。

**详情页自动查询（2026-12-28）**　页面返回成功、切换对象、刷新或销毁时停止旧的演员收藏查询。尚未开始的查询跳过，独立的 B21 读取可以取消。B11 搜索和 B15 资料可能有其他调用方，仍可完成，已取消的查询不再用返回值继续寻找影片或更新收藏。用户主动切换收藏所需的 B21、B22 和同页回验独立执行。取消客户端等待无法撤回站点已收到的 GET。见[页面回归](../../test/actor_lookup_lifecycle_test.dart)。

**B22 POST** `/ajax/addfavorite.php?code={code}&token={token}&floor={floor}` 是五类对象共用的切换接口。请求体为空，Referer 取 B21，三个值都在 URL 查询串。code 和 token 来自同次响应，floor 为客户端随机 1–1000。没有 `selected`、演员 ID 或 `favid` 参数。响应 JSON 的 `act=err` 表示受限，`title` 表示下一步动作，另有新 code 和 token。已达目标不切换，提交后以同一对象的最新状态为准，超时不能再次切换。2026-11-28 验证了影片和演员的双向写入，本轮只读。

> **演员能否直接按 ID 收藏？** 本次已登录对照了两个从影片详情进入的演员页面和两个从收藏进入的演员页面。四页均有作品，均无 `input#token`、`.starfav` 或可操作的收藏控件。脚本虽出现 addfavorite，但引用了页面中缺失的控件和 token。两个对应影片页均能按同一演员 ID 解析出独立控件。当前可验证的是从影片页读到演员的操作参数，演员 ID 单独提交没有依据。这个观察仅覆盖所查模板，不能排除其他入口。

## 论坛读取

[列表与搜索](../../lib/features/forum/javbus_forum_repository.dart) · [页面解析](../../lib/features/forum/javbus_forum_parser.dart) · [参数枚举](../../lib/shared/data/forum_models.dart)

| 编号与请求 | 用途、参数和来源 | 结果与证据 |
| --- | --- | --- |
| F01 GET `/forum/forum.php?mod=forumdisplay&fid={fid}` | 版块列表。查询 orderby、filter 和可选 typeid、dateline、digest、specialtype、page 见下表 | 三个版块均登录实测列表，公开核对分类。主题行给出 tid、作者、最后回复和可选浏览数。缺失的浏览量保持未知 |
| F02 GET `/forum/search.php?mod=forum` | 论坛搜索表单，默认跨版块 | 登录实测取得 formhash、srchtxt、searchsubmit 和站内 action |
| F03 POST `/forum/search.php?mod=forum` | 提交只读搜索。`srchtxt` 为关键词，`formhash` 为 F02 隐藏值，`searchsubmit` 取提交控件或 yes | 登录实测中性词，得到 searchid。项目限制新搜索间隔 60 秒，不能据此推断服务端完整限额 |
| F04 GET `/forum/search.php?mod=forum&searchid={id}` | 结果及翻页。数字 searchid 来自响应跳转，沿用站点给出的 `orderby/ascdesc/searchsubmit/kw/page` | 登录实测结果列表。后页保持同一个 searchid，不手工改关键词 |
| F05 GET `/forum/forum.php?mod=viewthread&tid={tid}&page={n}` | 帖子与回复，tid 从列表或站内链接取。page 默认 1。只看楼主时附 `authorid={楼主 uid}`，全部楼层省略该字段。也识别 `/forum/thread-{tid}-{n}-{序号}.html` | 登录实测详情与 authorid。按 `#postlist` 中的 `post_{pid}` 识别楼层。站点提示“可能已被删除或正在审核”只证明暂不可读，不能断言永久删除 |
| F06 GET `/forum/forum.php?mod=redirect&goto=findpost&ptid={tid}&pid={pid}` | 定位楼层，主题与实际记录 ID 来自回复、点评或提醒链接 | 登录实测重定向后得到详情。校验目标主题和楼层 |
| F07 GET `/forum/forum.php?mod=misc&action=commentmore&tid={tid}&pid={pid}&inajax=1` | 读取该楼层点评片段，Referer 为原帖 | 后页从 href 或 ajaxget 字面地址读取 page，保持 tid 和 pid。登录实测 XML/CDATA，有无 infloat=yes 均取得片段。读取 .psta 或 .psti 作者区，禁止把作者名当正文 |

**帖子离页（2026-12-28）**　返回已确认或双栏详情销毁时，停止该阅读页的 F05、F06、F07 及自动查询收藏状态的 F11。刷新替换旧的楼层和点评读取。同一会话下相同地址的帖子 GET 合并，其他读者仍在等待时保留请求。主动收藏所需的表单、提交、写后回读和浏览历史保存不随页面自动查询一起取消。这里的取消指客户端停止等待并通知网络层，不能据此判断服务端是否已经处理请求。

### F01 参数

| 字段 | 可传值和来源 |
| --- | --- |
| `fid`、`typeid` | 讨论 2 下的交流 7、日本 8、韩国 9、欧美 10、国产 11、动漫游戏 12、性息 13、字幕 14。互助 36 下的带带我 4、上车中 6、已上车 5。网站建议 37 无分类。全部时省略 typeid。以当前版块标签为准 |
| `orderby` | 最新发表 dateline、最新回复 lastpost、回复最多 replies、浏览最多 views |
| `dateline` | 时间范围按站点秒数传，全部省略，日 86400、周 604800、月 2592000、三个月 7948800 |
| `digest`、`specialtype` | 只看精华传 1，只看投票传 poll，关闭时分别省略 |
| `filter` | 由已选条件确定，优先级为 typeid、digest、specialtype、dateline。无这些条件时按发表、回复时间、回复数或浏览数分别传 author、lastpost、reply、reply |
| `page` | 从同版块分页链接读取正整数，保留上述筛选，不能接受其他版块或其他选中态的后页 |

## 帖子收藏

[论坛收藏实现](../../lib/features/forum/forum_favorites.dart) · [两条不可读原帖的取消记录](../remaining-integration-status.md#帖子收藏与原帖不可用2026-12-24)

| 编号与请求 | 用途、参数和来源 | 结果与证据 |
| --- | --- | --- |
| F10 GET `/forum/home.php?mod=space&do=favorite&view=me` | 本人收藏。后页可带当前 uid、`type=all/thread`、正整数 page。取 `#favorite_ul li[id^=fav_]` 的帖子链接、单条删除链接和复选框核对 | 登录实测。帖子链接给 tid，行标识与删除链接给 favid。版块收藏不作帖子导入 |
| F11 GET `/forum/home.php?mod=spacecp&ac=favorite&type=thread&id={tid}` | 查询当前收藏态或获取新增表单。**必须省略 formhash 和提交标志**，原网页带令牌的 GET 可能直接写入 | 登录实测表单含 formhash、favoritesubmit、description。已收藏提示与权限错误分开处理 |
| F12 POST `/forum/home.php?mod=spacecp&ac=favorite&type=thread&id={tid}` | 新增。取 F11 的 action，可附站点给的 spaceuid、handlekey、infloat、inajax、formhash。表单用原 formhash、favoritesubmit、可选 handlekey，`description` 为空，去掉 referer 字段 | 2026-12-01 实写并回查。确认列表出现对应 tid 和 favid，或目标明确已收藏 |
| F13 GET `/forum/home.php?mod=spacecp&ac=favorite&op=delete&favid={favid}` | 单条取消表单。favid 取 F10 或按账号和 tid 保存的数字映射。外部取消后重加会换 ID | 登录实测取得 deletesubmit、formhash。此入口以收藏记录定位，不要求原帖详情可读。失效 ID、权限错误和缺失表单分开处理 |
| F14 POST `/forum/home.php?mod=spacecp&ac=favorite&op=delete&favid={favid}` | 取 F13 的同目标 action，可附 type=all/thread、handlekey、infloat、inajax。仅原 formhash、deletesubmit 和可选 handlekey。拒绝另一条 favid、tid 或批量字段 | 2026-12-01 实写并回查。检查同一记录明确消失。仅凭原帖不可用、普通 404 或超时不能认为取消成功 |

## 发帖和互动

[新主题、草稿与图片](../../lib/features/forum/site_post_repository.dart) · [回复和点评](../../lib/features/forum/javbus_forum_write_repository.dart)

表单 action 一律来自当前站点页面，必须匹配同一账号、用途、版块和目标。表单中的 `formhash`、`posttime`、`handlekey`、`seccodehash`、`seccodemodid` 等来自隐藏控件，不自行生成。有验证码时按 B02/B03 提交 `seccodeverify`，验证问答取 `secqaahash` 与用户填的 `secanswer`。只读表单不等于有发布权限。

| 编号与请求 | 用途、参数和来源 | 结果与证据 |
| --- | --- | --- |
| F20 GET `/forum/forum.php?mod=post&action=newthread&fid={fid}` | 申请发帖表单。fid 取 F01，分类从表单的 typeid 选项取 | 登录实测三版块均返回限制提示，当前账号未取得可提交的新主题表单 |
| F21 GET `/forum/forum.php?mod=post&action=edit&tid={tid}&pid={pid}` | 本人站内草稿编辑，从 P01 的编辑链接取完整参数，包括返回的 fid 等。要求目标草稿和首帖 pid 匹配 | 代码。未执行草稿编辑 |
| F22 POST `/forum/forum.php?mod=post&action=newthread&fid={fid}` | 发主题或存草稿。沿用隐藏字段，`topicsubmit=yes`、`wysiwyg=0`，`subject` 非空且 ≤80 字符，`message` 非空，`typeid` 从当前可选项取。草稿才传 `save=1`，签名 usesig 取已勾选值 | 代码。发布核对主题或明确审核回执，草稿核对本人草稿箱 |
| F23 POST `/forum/forum.php?mod=post&action=edit&…` | 草稿操作，取 F21 的 tid、pid、action 和隐藏字段。`editsubmit=yes`，标题、正文、分类同 F22。暂存 `save=1`，删除 `delete=1`，发布均省略。删除须原表单允许 | 代码。核对目标草稿或新主题，未提交 |
| F24 GET `/forum/forum.php?mod=post&action=reply&tid={tid}` | 取回复表单，普通回复另传 fid。图片编辑入口以 tid 请求，可带同帖 pid | 登录实测回复表单和 img 文件输入。回复长度取 postminchars、postmaxchars 或 maxlength |
| F25 POST `/forum/forum.php?mod=post&action=reply&replysubmit=yes&fid={fid}&tid={tid}` | 回复。`message` 为用户正文，`replysubmit` 取提交控件或 yes。保留可用的 subject、noticeauthor、noticetrimstr、noticeauthormsg、usesig，wysiwyg 有值时改为 0 | 历史实写。以本人新 pid 或明确送审为准 |
| F26 GET `/forum/forum.php?mod=misc&action=comment&tid={tid}&pid={pid}&infloat=yes&inajax=1` | 取目标楼层点评表单。PID 取 F05 的目标楼层 | 登录实测 XML 内含 formhash，权限可能因楼层而异 |
| F27 POST `/forum/forum.php?mod=post&action=reply&comment=yes&commentsubmit=yes&tid={tid}&pid={pid}` | 点评。表单 `commentsubmit` 取按钮值或 yes，`message` 为正文。回复某点评在同一楼层加文字称呼，不自造 cid | 历史实写，以 F07 回读同一楼层的新增点评或明确审核为准 |
| F28 GET、POST `/forum/forum.php?mod=misc&action=postappend&tid={tid}&pid={pid}` | 原生追评。GET 附 `infloat=yes&inajax=1`。若开放，POST 取原 action，正文为 `postappendmessage`，按钮 `postappendsubmit` | 历史实站提示关闭，保留协议定义，未提交 |
| F29 POST multipart `/forum/imgurupload.php` | 仅使用当前 F20/F24 明示的同站上传地址。唯一文件字段 `img`，JPEG、PNG 或 WebP，非空且 ≤16 MiB，文件名 image.jpg/png/webp。Referer 为编辑页 | [历史上传](../remaining-integration-status.md)。从返回的图片标记或 HTTPS 地址提取链接。上传成功与正文发布分别核对 |

## 我的与账号

[主题与草稿](../../lib/features/profile/javbus_my_content_repository.dart) · [账号表单与积分](../../lib/features/profile/site_account.dart) · [每日奖励核对](../../lib/features/profile/site_daily_check.dart)

**恢复登录与 P02**　[启动入口](../../lib/main.dart)在 ZIP 激活后并行发起主站和补充站的会话读取。主站独立完成 B05 登录确认，补充站无需先返回。已确认的主站账号在[首次构建](../../lib/app/startup_profile_gate.dart)即可发起 P02，我的与账号详情复用该请求。P02 失败保留已确认的登录状态。见[启动回归](../../test/startup_profile_gate_test.dart)。

下面的相对地址均从主站根目录解析。P03–P05 的 GET 和 POST 分别表示读取表单、提交变更。POST 用服务器 action，可保留其 ref 与隐藏提交字段，沿用当次 formhash。选项传 option.value 或单选按钮 value，勾选框仅提交已选值，文本遵守 required、maxlength。字段随账号和站点配置变化，以下字段名取登录态样本，不提供个人取值。

| 编号与请求 | 用途、参数和来源 | 结果与证据 |
| --- | --- | --- |
| P01 GET `/forum/home.php?mod=space&do=thread&view=me&type={type}` | 我的主题 thread、回复 reply、点评 postcomment。草稿为 thread 加 `filter=save`。他人空间附目标 uid，仅限公开内容。后页可能有 page、from=space、order=dateline/lastpost | 登录实测本人四类页面及作者空间的主题、回复表格。取 tid、可选 pid、草稿 edit 地址。[他人空间](../other-account-details-validation.md) |
| P02 GET `/forum/home.php?mod=space&uid={uid}&do=profile` | 查看本人或作者资料，正整数 uid 来自当前身份或作者空间链接 | 登录实测本人，公开实测空间页。仅使用站点可见的头像、资料、积分和用户组 |
| P03 GET、POST `/forum/home.php?mod=spacecp&ac=profile&op={group}` | 资料分组见下表，提交含 profilesubmit。生日以本地有效日期校验，`privacy[字段]` 取表单可见范围 | 五组登录实测表单，未写。站点可能通过 parent.show_error 或 parent.show_success 返回结果 |
| P04 GET、POST `/forum/home.php?mod=spacecp&ac=profile&op=password` | 安全设置。oldpassword 为当前密码，newpassword 与 newpassword2 必须一致，emailnew 为邮箱。questionidnew 实测 0–7，非零需 answernew。保留 passwordsubmit 等有效提交字段 | 登录实测表单。未改凭据，不能用普通资料保存回执代替 |
| P05 GET、POST `/forum/home.php?mod=spacecp&ac=privacy&op={group}` | `base/profile/filter`。前两者实测含 `privacy[view][friend]` 的 0/1/2/3 选项和 privacysubmit。filter 提供 `privacy[filter_gid][]` 组 ID 与 privacy2submit，取本次选项 | 登录实测表单，未提交。各组实际字段以返回为准 |
| P06 GET `/forum/home.php?mod=misc&ac=ajax&op=district` | 地区联动。`container` 取表单配置，`handlekey` 同 container，`containertype=birth/reside`。province、city、district、community 依次传对应字段名。pid、cid、did、coid 取已选上级地区数字 ID，未选或下级传 0。level 取表单层数，inajax=1 | 登录实测出生地与居住地均返回 select 片段。层数 1–4，取 showdistrict 声明，ID 取 option 的 did 属性 |
| P07 GET `/forum/home.php?mod=spacecp&ac=usergroup` | 查看用户组权限，无其他业务参数 | 登录实测表格页。读取权限范围不能代替具体目标的发帖权限 |
| P08 GET `/forum/home.php?mod=spacecp&ac=credit&op=rule` | 积分规则，无额外筛选 | 登录实测规则表 |
| P09 GET `/forum/home.php?mod=spacecp&ac=credit&op=log` | 积分记录，奖励记录附 `suboperation=creditrulelog`，后页取原 page 链接 | 两种登录实测。普通记录为空时仍须检查奖励记录。每日登录奖励以动作、周期次数、最后奖励时间和站点日期核对，无独立签到 POST |

### P03 当前字段

| op | 服务端字段 | 值的来源 |
| --- | --- | --- |
| base | realname、gender、birthyear、birthmonth、birthday、birthprovince、resideprovince、affectivestatus、lookingfor、bloodtype | 文本取用户编辑值，性别选项 0/1/2。月 1–12、日按日历，年份和未设置值取表单，地区见 P06。可见范围样本 `privacy[realname]` 为 0/1/3 |
| contact | telephone、mobile、qq、msn、taobao | 联系字段原值或用户输入，逐项遵循站点长度与可见范围 |
| edu | graduateschool、education | 学校文本、学历使用当前控件可选值 |
| work | company、occupation、position、revenue | 仅取当前可编辑控件，保留站点已有选择 |
| info | idcardtype、idcard、address、zipcode、site、bio、interest、timeoffset | 证件类型和时区用原选项，时区可含小数偏移与 9999。其他字段来自本人输入，禁止记录原值 |

## 消息

[提醒分类](../../lib/features/profile/site_notices.dart) · [私信与未读](../../lib/features/profile/site_messages.dart)

**以下 GET 可能修改未读状态。** 本次仅核对 B05 首页身份。为保护未读状态和收信人，以下依据既有验证及代码，没有打开会话、清除提醒或发送任何内容。

**P10 展示与 B05 重试**　提醒分类合并完成就显示本页，“未读”取分类返回时的快照。B05 核对期间暂停翻页和全部标为已读。仅红点核对失败或结果不明时保留上次结果，点击重试只重新核对红点，不重读提醒分类或推进分页。关闭页面或切换会话后丢弃迟到的红点结果。见[离线消息页回归](../../test/site_notices_flow_test.dart)。

| 编号与请求 | 用途、参数和来源 | 判定 |
| --- | --- | --- |
| P10 GET `/forum/home.php?mod=space&do=notice&view={view}` | 读取分类即可能将该类标为已读。view 为 mypost、interactive、system。可选 type 从分类链接取，已识别 post、pcomment、at、activity、reward、goods。其他类型须小写字母起始，最多 32 位小写字母、数字、下划线。分页 page 正整数，可有 isread=0/1 | 分类、本人身份和后页匹配。响应里的未读快照仅表示到达时状态 |
| P11 GET `/forum/home.php?mod=space&do=notice&ignore=1` | **写入**，全部提醒已读，只由用户主动触发 | 以 B05 提醒未读归零确认，私信未读独立 |
| P12 GET `/forum/home.php?mod=space&do=pm&filter=privatepm` | 本人私信列表。后页取原 page，无 subop | 按会话链接取对方正整数 UID，拒绝未知上下文 |
| P13 GET `/forum/home.php?mod=space&do=pm&subop=view&touid={uid}&daterange=0` | 单人对话，touid 来自 P12 或公开资料，后页保持对方与 page | 核验会话对象，拒绝群聊 plid 和额外 type |
| P14 GET `/forum/home.php?mod=spacecp&ac=pm&touid={uid}` | 读取给非本人用户的发送表单 | 需 formhash 和同收信人 action，额外验证码、多人或其他收信人均停止 |
| P15 POST `/forum/home.php?mod=spacecp&ac=pm&op=send&touid={uid}` | 取 P14 action，可带 pmid、daterange、handlekey、pmsubmit。沿用隐藏值，去掉 referer、messageappend，`pmsubmit=true`、`message` 非空纯文字 ≤2000 字符 | 核对目标对话中的本人新增消息。结果不明不重发 |

## 图片和头像

[站内媒体传输](../../lib/features/library/javbus_client.dart) · [头像适配](../../lib/features/profile/site_avatar_repository.dart)

| 编号与请求 | 用途、参数和来源 | 结果与证据 |
| --- | --- | --- |
| P20 GET `/forum/home.php?mod=spacecp&ac=avatar` | 本人头像设置。取 `#avatarform` 隐藏字段和 camera.swf 地址中的 input 等动态授权字段 | 登录实测有头像表单和 camera 配置。只读配置，不执行 Flash |
| P21 POST multipart `https://{头像主机}/{前缀}/index.php?m=user&a=rectavatar&base64=yes&…` | camera 地址须与本人头像同主机。替换 images/camera.swf，保留 input 等原查询，去掉 inajax。附表单隐藏值、avatar1/2/3 三个 Base64 JPEG，Android 分别 200/120/48 像素。独立通道，Origin 与 Referer 用主站 | 只解析已支持的 XML、完整 `rectAvatarDone` 调用或 parent／window.parent.postMessage 字符串通知。拒绝注释、函数定义、冲突结果和普通成功文字，不执行脚本，图片生效另验。本轮未上传 |
| P22 GET `https://{头像主机}/{前缀}/data/avatar/{3位}/{2位}/{2位}/{2位}_avatar_middle.jpg` | 优先用站点原始头像 URL。仅允许用同页已核对作者和 UID 的 small/middle/big 模板补足缺图，目标 UID 左补零到 9 位再分段。F05 每页按需查找一次模板，未找到也不跨页复用 | 公开帖子实测头像主机来自 UCenter，前缀随站点返回。图片缺失不推测新域名 |
| P23 GET `https://{页面提供的主机}/{原路径及查询}` | 海报、头像、封面、正文、附件、签名和预览。取页面 href、src 或 data-src。资料库图片客户端无账号，论坛精确同站图片可随会话。异站仅给来源页，不传 Cookie | 公开实测主站封面与海报为 JPEG。媒体总计最多 5 次请求，每跳核对 HTTPS 443，无用户信息，非 localhost，≤16 MiB。另见 [DMM](dmm.md)、[Imgur](imgur.md) 和 [JavCDN](javcdn.md) |

**论坛图片离页（2026-12-28）**　正文、签名、头像和查看器沿用 P23。论坛图片按账号与图片 URL 合并在途读取，来源页不同也可共用。图片组件短暂移出再挂回时保留已有读取，最后一个消费者释放后才取消。若仍在查浏览缓存或收藏副本，查完后不再补发 GET。手动保存等待所选图片时也算一个消费者。资料库公开图片仍使用独立通道。以上离页行为由[虚构站点回归](../../test/forum_read_lifecycle_test.dart)验证，本次未重新验证实站登录后路径。

**论坛图片调度（2026-12-29）**　[论坛图片](../../lib/features/forum/forum_images.dart)使用独立的[下载队列](../../lib/shared/data/image_download_queue.dart)。头像、签名、正文及列表预览共用普通名额。已有 6 个下载时，仅查看大图、显式重试或手动保存等优先读取可以继续开始，总计最多 8 个。命中浏览缓存或同账号收藏原件时无需排队。已在排队的同一张图可以直接提高优先级。最后一位读者离开后移除排队项，开始下载前再次核对会话。URL、Referer、跨站请求头与响应判据不变。[离线测试](../../test/forum_read_lifecycle_test.dart)覆盖长帖、查看和保存，未重新验证登录后实站和系统相册。

**资料库图片离屏（2026-12-28）**　P23 公开封面与预览沿用页面地址作为 Referer。已解码图片命中时不读取压缩数据。需要加载时，同一作用域内的卡片按完整 URL 共用正在读取的图片，以发起读取的来源页为准。仅移除发起卡片不影响其他读者。最后一个读者释放后中止未完成的下载，磁盘查询若仍在等待，未命中也不补发 GET。已完成的图片继续受原有缓存预算约束。客户端取消不能保证服务端未处理请求。另见 [D30](javdb.md#图片) 与[离线页面回归](../../test/catalog_image_lifecycle_test.dart)。本轮未重新验证登录后实站路径。

**资料库图片调度（2026-12-28）**　[公开图片下载队列](../../lib/shared/widgets/catalog_image_provider.dart)只调度需要联网的读取。P23 资料库图片与 [D30](javdb.md#图片) 共用名额，已有 8 个下载时普通请求排队，详情封面和查看器可以优先使用余下的 2 个名额。同时最多下载 10 张。打开已排队的原图会提高该次读取的优先级。最后一位读者离开时，排队项直接移除。在途请求取消后，普通图片等 64 毫秒再补位，期间队首被取消会重新计时。论坛与本地媒体不参与调度。地址、请求头、跳转和响应判据不变。本轮仅做[离线回归](../../test/catalog_image_lifecycle_test.dart)。
