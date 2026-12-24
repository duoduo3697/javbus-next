# 业务调用链排查 · 2026-12-24

基线为 JNext 0.1.117（`1eba37c`）。从界面触发点沿状态、仓库、请求和本地存储追踪。供应商协议与实站证据见[第三方接口目录](third-party/README.md)。本文按业务记录调查结果，接口编号均引用对应分册。

**以下保留优化前的排查记录。** 后续改动与对照测试见[三批优化结果](optimization-results.md)。 请求数按业务方法计，不含底层重定向、握手、图片和设备初始化。离线计数使用虚构数据，未在真机上做端到端计时，未再次登录、操作收藏或读取会改变未读状态的页面。下文目标是待验证的验收条件。

## 先处理会产生错误结果的路径

### 1. FC2 演员页写入的筛选偏好与列表读取的偏好不同

**代码和离线样本。** 从 FC2 影片进入演员页，[演员解析](../lib/features/javdb/supplement_catalog_parser.dart#L246)生成省略默认分区后缀的 ID，[导航](../lib/shared/widgets/content_widgets.dart#L197)原样传递。[筛选和重置](../lib/features/library/actress_detail.dart#L47)只把显式带 FC2 后缀的 ID 当作 FC2，实际走普通偏好。[作品列表](../lib/features/library/actress_detail.dart#L258)却对无后缀 ID 读取 FC2 偏好。用户可能看到筛选摘要变化但作品没有按预期更新，同时影响普通影片。

**建议**　统一解析分区，编辑、重置、摘要、首屏、下拉和分页使用同一结果。保留既有 ID 和收藏归一化。现有[回归用例](../test/actor_favorite_test.dart#L96)只覆盖显式后缀，补上由真实解析器生成的无后缀 ID、两类偏好相反、退出重进和翻页。验收时还要断言发出的[作品查询 D07](third-party/javdb.md#d07-的两种格式)确实跟随面板。

### 2. ØMagnet 的合法下一页被丢弃

**实站样本与生产解析器复现。** [O1 实站分页](third-party/omagnet.md)有下一页。[共用解析器](../lib/features/resource_search/resource_search_parser.dart#L186)仅给 SoKitty 选用对应分页字段。把 O1 记录中的链接放入含一行虚构候选的 HTML，得到 1 条结果、下一页为空。只替换成解析器当前期待的字段就能翻页。这会让[检索控制器](../lib/features/resource_search/resource_search_controller.dart#L231)提前切换写法或结束该来源。

**建议**　按来源选择分页规则，保留同主机、同路径、原查询条件、相邻页和重复页保护。以站点提供的链接翻页。补正确第二页、跳页、外链、换词、附加未知字段以及另外四站回归。

### 3. DB 影片收藏同步后，详情爱心可能仍显示旧状态

**代码和仓库方法复现。** [影片详情及个人记录](../lib/features/javdb/supplement_catalog.dart#L701)会缓存“没有记录”这一结果。站外改为想看后，[下拉同步](../lib/features/javdb/supplement_favorites.dart#L148)替换列表，未同步处理影片的个人记录缓存。[按钮](../lib/features/javdb/supplement_favorite_button.dart#L22)仅在演员分支监听收藏变化。详情命中磁盘快照且个人记录仍在内存时，重开可能继续显示旧状态。离线样本中普通读取沿用旧空值，强制回读才得到想看。

**建议**　仅在同账号完整同步成功后，对有差异的影片失效个人记录并通知可见按钮。同步中途失败保留原状态。想看列表缺少某项也可能因为已看过，不能直接推断可以编辑。保留[写前保护和写后核对 D08、D23、D24](../lib/features/javdb/supplement_catalog.dart#L719)。补站外添加、删除、转已看、切账号和部分同步失败。

## 可以减少的请求

| 场景 | 当前调用与原因 | 建议及验收目标 |
| --- | --- | --- |
| DB 演员详情首屏 | [详情加载](../lib/features/javdb/supplement_catalog.dart#L643)先等 D11 再取默认范围 D07。若当前偏好为已有磁力，[列表](../lib/shared/widgets/content_feed.dart#L91)会丢弃范围不符的首批，再取 D07。冷启动该页可能是 1 次资料加 2 次作品 | 首次就传实际范围，或由列表独占作品请求。匹配结果标记实际范围。普通和 FC2 两区都只取 1 次资料、1 次目标作品，资料失败或中途换账号不发布旧结果 |
| DB 影片里的演员爱心 | [演员行](../lib/features/library/movie_detail.dart#L474)默认展示前四个，展开全部。每个有 ID 的[按钮](../lib/shared/widgets/content_widgets.dart#L301)按演员订阅状态。冷态下 4 位不同演员会发 4 次 D11。每个按钮还[监听整个演员收藏列表](../lib/features/javdb/supplement_favorite_button.dart#L22)，改一人可能让其他人重查 | 先按账号、会话版本和演员 ID 定向更新。复用已核实的同实体状态，合并在途读取，未知状态限并发并按可见性加载。首次未取得状态时不伪造未收藏。改一人后，其余演员新增请求应为 0 |
| DB 演员收藏和取消 | [仓库](../lib/features/javdb/supplement_catalog.dart#L785)执行 D11 → D20 → D11，末次已经核实目标。[列表重载](../lib/features/javdb/supplement_favorites.dart#L108)后，[按钮 finally](../lib/features/javdb/supplement_favorite_button.dart#L112)再次失效。一次重读就会多 1 次 D11。多个失效通知可能合并 | 用已回验的状态更新本人按钮和列表，只在结果不明时另行核对。状态确实改变的成功路径保持 3 次，已符合目标只读 1 次。列表用回验所得的规范演员摘要增量调整，避免再次读取所有收藏 ID、摘要和顺序 |
| DB 每周推荐 | [分类补全](../lib/features/javdb/supplement_catalog.dart#L185)会合并同时在途的同一影片，但成功结束即移除。精确类型只在[主动打开详情](../lib/features/javdb/supplement_catalog.dart#L684)时写入。10 部缺类型影片，首次 D17 + 10 次 D08 + D18，紧接刷新仍有 D17 + 10 次 D08 | 把已核实的类型按会话、稳定 ID、规范番号写回有界索引。即使过滤掉的类型也要有容量限制。相同 10 部且期次日期已知时目标 1 次 D17。换号、换账号、过期或身份不符须重新确认，不用粗略分类代替精确类型 |
| DB 推荐期次 | D18 在分类全部完成后才读取，日期慢会拖住整页。打开[期次选择器](../lib/features/javdb/discovery_page.dart#L228)又从第一页读取。日期索引缺少完整页序与下一页信息 | 确认实际期号后，日期与分类可并行。同一会话共享在途目录页，短时间内复用完整首屏，显式刷新仍可查新。历史期缺日期不自动遍历所有往期 |
| Bus 演员收藏来源 | [查找控件](../lib/features/auth/site_favorites.dart#L43)先试最近验证页、已知来源、首部作品，再搜索演员名并逐部核对，最后遍历其余作品。当前调用内 URL 会去重，最近成功来源仅有一个内存位置。[本地摘要](../lib/shared/data/local_store.dart#L436)没有保存经验证的来源 | 对同一会话优先保留按演员区分的少量已验证影片 ID。先评估命中率再决定是否按账号持久化。候选仍须核对同一演员，失效来源才回退。不得保存操作令牌。命中时目标是 0 次候选搜索，仍须取新控件 |
| Bus 影片资源 | [资源读取](../lib/features/library/javbus_repository.dart#L69)在缺少动态信息时先重读 B17 再取 B18。磁盘快照无动态字段时合理。刚完成在线详情读取但页面本身就缺字段时，紧接着再取同一 B17 也可能无效 | 区分旧快照缺参数与本轮新响应明确缺参数。优先共享同一详情页的在途结果。新响应仍缺时允许用户重试，不能判为空资源并启动五站查询 |

**为什么 Bus 仍需影片页。** [B15、B17](third-party/javbus.md#影片与演员)与 [B21、B22](third-party/javbus.md#影片库收藏)的登录态对照只在影片页确认了演员收藏控件。演员 ID 可识别目标，无法单独完成该切换。已知有效来源且确实切换时，当前通常为 B05 身份核对 → B21 控件 → B22 切换 → B21 回验。DB 的 [D11](third-party/javdb.md#搜索目录和详情) 和 [D20](third-party/javdb.md#个人记录与片单)可直接使用演员身份。两站应分别优化。

## 本地读写和备份

| 触发点 | 现状与证据 | 建议 |
| --- | --- | --- |
| Bus 打开影片详情 | [收藏观察](../lib/shared/state/app_state.dart#L384)可从同一次 B17 得到影片及多个演员的收藏态，随后逐个调用 [setFavorite](../lib/shared/data/local_store.dart#L318)。每项一笔事务，未收藏项还会调用 [_removeUnused](../lib/shared/data/local_store.dart#L250)，重复扫描历史和各账号收藏 | 同一份响应一次提交，按 ID 批量检查仍被引用的摘要。保留账号、收藏版本和在途写入保护。只更新有证据的项目，其他账号、其他实体及历史仍引用的摘要不能删 |
| 进入收藏或切换单个收藏 | [收藏页](../lib/features/profile/favorites_page.dart#L191)先取[跨类别汇总](../lib/shared/state/app_state.dart#L109)，再筛当前类别。仅看帖子也会等影片和演员状态。DB 两个[本地读取器](../lib/features/javdb/supplement_favorites.dart#L45)各自读取该账号全部 ID 再按域过滤 | 按账号与类别拆分摘要、时间和顺序读取，跨站影片合并仅在影片页执行。保留同类共享状态。验证单看帖子不会等待 DB 演员和影片加载，单次变更不让无关类别重排 |
| 收藏帖子图片 | [菜单](../lib/features/forum/forum_images.dart#L595)读取已有收藏，[新增](../lib/features/forum/saved_images_repository.dart#L148)再读取并排序全量列表查重。现有按 URL 复用原图的索引无法区分同图不同帖 | 串行写入内部按账号、帖子和图片定位，复用可失效的索引，至少避免为查重排序。保留重复点击、原文件缺失修复及写失败回滚 |
| 图片备份与恢复预览 | [导出](../lib/features/backup/backup_data.dart#L346)逐张调用 [file](../lib/features/forum/saved_images_repository.dart#L127)；[预览](../lib/features/backup/backup_preview.dart#L261)对已存在的图片同样逐张取目录。前台需[平台调用](../lib/shared/data/platform_actions.dart#L102)，后台需[读取工作区](../lib/features/backup/backup_background.dart#L21) | 复用已提供的批量 files，按任务和账号解析一次目录。1000 张同账号图片的目录解析目标由 1000 次降到 1 次。保留逐文件格式、长度、摘要与可读性检查 |
| 打开恢复页到确认恢复 | [页面初始化](../lib/features/backup/backup_restore.dart#L24)无条件执行[媒体匹配](../lib/features/backup/backup_preview.dart#L191)，无媒体包也读取完整快照。正常预览再读一次。[执行阶段](../lib/features/backup/backup_repository.dart#L719)先读一次，并两次调用[准备恢复](../lib/features/backup/backup_data.dart#L753)，每次各读一次。按这一条成功路径合计 5 次完整快照 | 无媒体时跳过匹配，有媒体只取所需索引。执行初始快照与紧接着的预检共享，提交前重新读取以发现并发改变。无媒体成功路径目标 3 次。不可跨用户确认等待复用旧快照，不跳过日志或恢复校验 |
| 本地视频自动匹配 | [扫描匹配](../lib/features/local_media/local_media_matcher.dart#L45)同一编号本轮查一次，多来源并行。每满 64 项或达到时间条件就保存进度。[应用关联](../lib/features/local_media/local_media_repository.dart#L793)每批遍历视频，再[序列化整个媒体索引](../lib/features/local_media/local_media_repository.dart#L551)，包含未变化的照片、分组和绑定 | 大库用 100、1000、10000 条合成记录统计每批写入字节及耗时，再决定是否调整检查点。保留中断恢复、账号变化时停止和候选不唯一时不自动绑定。暂不引入新数据库 |

### 离线计数与 SQL 对照

- **Dart 逻辑样本**　直接导入生产资源站解析器。另在仓库外提取原有的演员与影片解析、推荐分类、收藏读写方法，注入计数用的假会话、空存储与固定响应。依次请求两次同一期 10 个唯一编号、无类型、正常详情均为有码的推荐，再用含 4 位演员的 FC2 影片检查 ID 与按钮状态。首轮 12 次、次轮 11 次。4 个演员状态分别请求 1 次。收藏调用 3 次，模拟按钮重新读取后合计 4 次。另测站外更改想看，缓存命中时 0 次请求且仍为旧值，强制读取 1 次后更新。未运行 Flutter 组件，界面实际同时挂载数量、调度与失效合并须单独验证。
- **SQLite 3.51.0 内存样本**　按[现有建表语句](../lib/shared/data/local_store.dart#L72)构造两账号共 14000 条收藏、10000 条历史、20001 条摘要，包含跨账号重复、历史仍引用及仅 1 个无引用目标。对同一批 ID 比较原清理 SQL 逐个执行和同一 SQL 一次传多个占位符。每轮回滚，9 轮取中位数，均检查剩余 20000 条。计划显示历史索引扫描、收藏表扫描及 UNION 临时表。5 项分别为 **26.95 ms 和 5.41 ms**，10 项分别为 **55.17 ms 和 5.52 ms**，单项 5.29 ms 和 5.32 ms。仅计清理语句，不含事务提交、磁盘、网络和手机平台通道。结果支持优先处理多项观察，不能外推为单次取消收藏的耗时。

## 其余业务路径与保留条件

### 登录与收藏同步

[Bus 登录](../lib/features/auth/auth_repository.dart#L125)依次读取表单、验证码，提交后核实身份，按需建立资料库会话，对应 [B01–B06](third-party/javbus.md#登录与验证码)。B07、B08 是分别退出两端的操作。账号恢复和普通验证与交互登录有不同触发条件。[DB 会话](../lib/features/javdb/supplement_session.dart#L72)在设备凭据缺失时才需要初始化，验证码、提交与确认账号使用 [D02–D04](third-party/javdb.md#设备和身份)。身份读取决定账号隔离，不能凭登录响应直接略过。

**有一处规则冲突。** [项目约束](../AGENTS.md#L19)要求各域仅下拉同步，[产品范围](product-scope.md#已确认的收藏方式)和[现有测试](../test/login_favorite_sync_test.dart#L96)同时要求交互登录后主动同步一次。[应用入口](../lib/app/app.dart#L292)会启动[三类串行同步](../lib/shared/state/app_state.dart#L186)，具体为影片、演员、帖子。前两类已共享一次资料库菜单，帖子单独核验论坛身份。常规会话恢复不走这一轮。单域切换还可能等待该域的同步队列。不要把这部分等待全算给提交接口。

[厂商入口](../lib/features/library/maker_follow_widgets.dart#L102)另有[登录同步](../lib/features/library/maker_follows.dart#L48)，制作商、系列、发行商共享一轮入口查找。两组同步各自获取资料库菜单。若保留登录同步，可在同一登录版本内共享一次成功的菜单解析，失败不永久复用。若采用仅下拉规则，应先统一产品说明、测试与触发点。本轮保留现状。

[帖子收藏](../lib/features/forum/forum_favorites.dart#L374)使用 [F10–F14](third-party/javbus.md#帖子收藏)。有效收藏 ID 的取消路径为 B05 → F13 → F14 → F13，不要求先打开原帖。缺失或明确失效才定位列表，单条表单与回读均须保留。新增通常从首屏取得 ID，未命中才单独核对。完整同步同时替换 ID 映射。DB 影片与演员列表分别按 D21、D19 分页，缺少分类才补详情。当前以明确空页作为完成依据，不宜为了省末次请求按短页提前覆盖旧收藏。

### 影片、搜索、发现与历史

- [资料库](../lib/features/library/javbus_repository.dart#L128)按业务分别请求 [B10–B18](third-party/javbus.md#影片与演员)。详情复用同页演员与推荐，资源区[接近可见时](../lib/features/library/movie_resources.dart#L82)读取资源。高清和字幕切换只筛本地结果。DB 首页、分类、实体作品、详情与磁力分别走 [D05–D11](third-party/javdb.md#搜索目录和详情)中相应操作。类型目录与作品结果用途不同。
- [统一搜索](../lib/features/search/search_session.dart#L22)按入口启动影片、演员和帖子。[影片搜索](../lib/features/search/movie_search_controller.dart#L154)在两站已登录的全部范围下并行读取 Bus、DB 有码、DB FC2。查询范围不同，同名结果不能在请求前当作重复。切 Tab 复用已有结果，列表预览缓存命中后[更新首屏](../lib/shared/state/feed_controller.dart#L73)属于既定刷新行为。
- [发现与演员浏览](../lib/features/javdb/supplement_catalog.dart#L279)按选择读取 [D12–D18](third-party/javdb.md#发现与排行)。演员推荐、完整月榜和影片排行榜内容不同。应用浏览历史来自本地记录，未发现自动调用 DB 站点最近浏览。仅协议层具有的启动、评论、其他实体收藏、片单等能力不计入活跃页面调用。
- 公开资源只在原站明确空列表时启动。[检索控制器](../lib/features/resource_search/resource_search_controller.dart#L78)按来源并行、站内按候选顺序处理。[ØMagnet](third-party/omagnet.md) 和 [SoKitty](third-party/sokitty.md) 需详情确认磁力，候选较多时会串行等待，可试每站最多两个只读详情并保留原排序与请求预算。[U9A9](third-party/u9a9.md)、[Sukebei](third-party/sukebei.md)、[U3C3](third-party/u3c3.md)直接用列表。U3C3 每种检索词会再取首页动态参数，未证实跨词有效前不长期缓存。Sukebei 第一阶段未完成实站核验。

### 论坛、个人资料和消息

| 业务 | 调用顺序和判断 |
| --- | --- |
| 版块、置顶、论坛搜索 | [列表与置顶](../lib/features/forum/forum_page.dart#L365)分别发起读取。相同地址且同时在途的 [F01](third-party/javbus.md#论坛读取) 已由[仓库](../lib/features/forum/javbus_forum_repository.dart#L150)合并，筛选不同或先后结束时不能认定只发一次。搜索首屏走 F02、F03 和按需跳转，后页 F04 沿用查询，已合并同词在途请求并处理冷却。不要自动重发搜索提交 |
| 帖子、楼层和点评 | [读帖](../lib/features/forum/javbus_forum_repository.dart#L307)按页或指定目标选 F05、F06，展开点评用 F07。切换只看楼主改变查询范围。进入帖子后[首次观察](../lib/features/forum/remote_post_reader.dart#L631)还会核对 F11 收藏态，属于独立状态。浏览历史本地保存不应重复拉取整帖 |
| 主题、回复、点评、空间、草稿 | [个人内容](../lib/features/profile/javbus_my_content_repository.dart#L259)分类型读取 [P01](third-party/javbus.md#我的与账号)，资料读取 P02。打开指定回复通过 F06 定位。[草稿](../lib/features/forum/site_post_repository.dart#L197)优先核对已知页，未命中才沿分页查找。提交前重新确定归属，不能把上次页码当作授权 |
| 发帖、编辑、回复、点评、追评、图片 | [发帖与草稿](../lib/features/forum/site_post_repository.dart#L384)和[回复仓库](../lib/features/forum/javbus_forum_write_repository.dart#L225)取对应[表单 F20–F29](third-party/javbus.md#发帖和互动)。回复准备时检查目标，提交前再取基线，提交后只读核对。编辑期间楼层可能变化，保留基线。回复附图会[再读编辑页](../lib/features/forum/forum_editor.dart#L144)，可在同一次编辑内评估复用上传入口，不能跨账号或沿用过期表单 |
| 资料、安全、隐私、地区、用户组、积分 | [账号适配](../lib/features/profile/site_account.dart#L490)按当前任务读取 [P02–P09](third-party/javbus.md#我的与账号)，写后重新检查结果。[每日奖励](../lib/features/profile/site_daily_check.dart#L172)查奖励记录，首次未确认时短暂等待再查一次，避免奖励尚未写入。资料表单和账号身份不同，不能用其中一个替代另一个 |
| 提醒与私信 | [提醒](../lib/features/profile/site_notices.dart#L441)依次读多个 P10 分类、合并后再查 B05，P11 仅明确全部已读时调用。分类读取本身会改变未读状态，禁止后台预取。可先展示已读取结果，红点等最终确认。[私信列表](../lib/features/profile/site_message_pages.dart#L153)并行取 P12 和 B05，翻页不重查红点。[发送](../lib/features/profile/site_messages.dart#L370)按 P14、P13 基线、P15、P13 回查进行。结果不明不重发。详见[消息分册章节](third-party/javbus.md#消息) |
| 头像和媒体 | [头像提交准备](../lib/features/profile/site_avatar_repository.dart#L20)先确认会话再串行取 P20 和 P02，用本人资料核对目标主机，随后 P21。核对不能省，可评估在同一会话版本并行取表单与资料。P22、P23 和 [D30](third-party/javdb.md#图片)分别遵循[媒体隔离规则](third-party/javbus.md#图片和头像)。[论坛图片](../lib/features/forum/forum_images.dart#L40)先查缓存及已收藏原图。另见 [DMM](third-party/dmm.md)、[Imgur](third-party/imgur.md)、[JavCDN](third-party/javcdn.md)。已知失效图按本地指纹识别，无需另发探测 |
| 更新和分发 | [更新控制器](../lib/features/update/app_update.dart#L165)按用户操作查 [G1](third-party/github.md#g1-最新版本)，确认下载后才访问 G2，续传及整包校验各有用途。G3–G5 属于[外部分发](third-party/github.md#外部分发)，未发现应用检查更新时同时请求这些文件 |

## 建议的实施顺序

1. **先修正确性。** 为 FC2 无后缀、ØMagnet 真站分页格式、站外想看变动补失败用例，再修复。分别验证实际发出的作品条件、合法翻页及受保护的已看记录。
2. **再减少用户等待。** 优先做 DB 演员状态定向更新与首屏范围、推荐分类复用、Bus 演员来源复用。对照冷态、重复打开、刷新、失败、切换账号。统计每个接口次数、用户点击到确认的中位数和第 95 百分位耗时，把队列等待、网络、解析、入库拆开记录。
3. **最后处理本地规模问题。** 优先批量收藏观察和按域读取，随后处理图片目录、恢复快照和媒体索引。用相同数据集核对顺序、历史、跨账号引用、备份冲突及中断回滚。登录自动同步的规则冲突单独处理，不把取消业务行为计入性能收益。

本轮未提交真实业务写入，未进行 Android 或 iOS 端到端验收。读写顺序来自源码，分册实站样本仅证明相应端点行为。仍无法据此判定生产环境哪一家服务器耗时最高。
