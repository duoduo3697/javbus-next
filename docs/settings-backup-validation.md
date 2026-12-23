# 集中设置 A 与备份 v1 验收

## 四向文件传输与失踪记录（2026-12-23）

用同一份生产 BackupRepository、SQLite 与平台文档通道，在 Android 17 API 37 和 iPadOS 26.3 各安装一个发送端、两个空数据接收端。测试包以独立标识隔离，未覆盖普通包，输入是虚构样本。每个平台只有一台模拟器。同平台从同一系统目录交给独立接收端，跨平台复制原始文件。系统选择器负责目录及导入文件选择，临时夹具驱动生产备份和恢复接口，未覆盖所有手动确认页面。

| 来源 | 恢复端 | 文件字节 | 接收端与源端 SHA-256 | 首次恢复原文件 | 再次导入新增文件 | 冷启动复读 |
| --- | --- | --- | --- | --- | --- | --- |
| iPadOS | iPadOS | 8,889 | 相同 | 5 | 0 | 一致 |
| Android | Android | 8,903 | 相同 | 5 | 0 | 一致 |
| iPadOS | Android | 8,889 | 相同 | 5 | 0 | 一致 |
| Android | iPadOS | 8,903 | 相同 | 5 | 0 | 一致 |

每组核对两个账号三个帖子收藏的相同图片、一个本地 PNG、一段 H.264 MP4、两类分组成员、播放进度 1536 毫秒、搜索历史、外观与草稿。草稿按有效字段比较，恢复时缺省字段写作 null。每组新增 7 条记录，待关联、冲突、偏好失败均为零。发送端重启后覆盖更新成功，原文件名保留。最初使用修改包标识再签名的模拟器接收包选择目录时遇到 Cocoa 257，改为使用 Xcode 分别构建每个接收端后完成授权。未验证实体设备间迁移、原用户手机上的既有文件、iCloud、外部提供器或登录链路。

| 规范原文及位置 | 实现位置 | 自动化证据 | 实际截图／设备证据 |
| --- | --- | --- | --- |
| [UI 规范](ui-guidelines.md#界面去重与筛选契约)「错误恢复、权限、删除后果、提交结果不明及无障碍名称继续保留」 | `backup_management.dart` 的异常行复用确认弹窗，`backup_files.dart` 移除前重查状态，`backup_page.dart` 回到前台刷新 | `settings_backup_layout_test.dart` 生产页面切后台、取消及确认，`backup_repository_test.dart` 验证恢复访问时阻止移除、旧目标清空、移除已删除方案的登记 | 两端改名后在「全部备份文件」取消再确认，列表清空，文件摘要不变。再次备份生成新文件，后台移走后回前台显示待处理，放回后可校验，确认删除实际文件后目录和登记同步清空 |
| [UI 规范](ui-guidelines.md)「系统返回、进度取消、空间与授权失败等必要恢复信息保留」 | iOS `BackupDocuments.swift` 写后重新打开，显示下载目录 | 备份仓库测试及四向传输检查 | 系统「文件」的最近项目未列出首份备份，进入「浏览 → 我的 iPad → 下载」可见，覆盖后仍能看到。App 详情校验通过。Android 使用 Download 下的授权子目录。现场检查，截图未保留 |

全量 1230 项通过、3 项跳过。静态分析、格式和差异检查通过。Android 临时 arm64 包约 86.3 MiB，6 个原生库均为 Deflate，安装代码目录约 150 MiB。收尾移除六个临时应用和本次生成的样本。

## 按内容备份与恢复（2026-12-23）

| 规范原文及位置 | 实现位置 | 自动化证据 | 实际截图／设备证据 |
| --- | --- | --- | --- |
| [UI 规范](ui-guidelines.md#界面去重与筛选契约)「同一画面的导航、选中态、筛选或正文已经表达的信息，不再用标题、说明、标签或第二个控件重复表达」与「集中设置 A 与备份」的选择内容要求 | `backup_page.dart` 与 `backup_management.dart` 复用 SettingsBody、SettingsGroup、SettingsRow，移除范围选择，五类内容及两个可选原文件开关 | `settings_backup_layout_test.dart` 在生产页面检查手机和平板尺寸、横竖屏、放大字体和返回，`filter_presentation_contract_test.dart` 37 项通过 | Android API 37 登录后从设置进入，现场查看浅色竖屏，核对手机横屏及平板尺寸深色横竖屏的五项内容，未留存个人截图 |
| [UI 规范](ui-guidelines.md)「选择后返回保留草稿，横竖屏切换不丢失编辑内容」 | `BackupPlanEditor` 和 `_ContentPicker` 区分编辑状态、取消与确认，确认备份后保存方案 | `settings_backup_layout_test.dart` 编辑旋转、返回、嵌套导航及内容选择 | 手机上唤起和收起键盘、勾选后旋转，返回取消生效。平板尺寸、深色、1.3 倍字体确认图片原文件，再切回手机仍保留选择 |
| [UI 规范](ui-guidelines.md)「更新已选图片收藏会移除已取消的图片」及「恢复采用合并，冲突默认保留本机」 | `backup_archive.dart`、`backup_data.dart`、`backup_preview.dart`、`backup_repository.dart`、`backup_restore.dart` | `backup_repository_test.dart` 取消至零、未选保留、跳过缺失、不同账号与帖子相同图片独立、文件修复回滚、旧八模块导入、媒体稍后关联和分组 | 未在共享账号上执行实际导出与导入，恢复结果与冲突页面未做设备验收 |
| [UI 规范](ui-guidelines.md)「空间与授权失败等必要恢复信息保留」 | `backup_files.dart`、`backup_management.dart` 及两端 BackupDocuments，最终文件校验与重新定位 | `backup_repository_test.dart` 目标等长改动禁止覆盖、删除方案保留登记、清理保护预览输入 | 已进入 Android 备份文件列表空状态。iOS 仅模拟器构建，真机下载目录、第三方提供器、分享、撤权、清理、自动任务未验收 |

Flutter 3.50.0，格式和静态分析通过。全量 1225 项通过、3 项跳过。其中大文件用例通过 JNEXT_LARGE_BACKUP_TEST=1 单独运行，超过 4 GiB 的单个文件流式打包及校验通过。随后增加两个文件变更及旧包过滤用例，备份和设置专项共 65 项通过。Android arm64 调试包使用与共享设备一致的 0.1.110+111 临时版本，90,623,974 字节，6 个原生库均为 Deflate，安装代码目录 153,620 KiB。验证后已保留数据恢复原包和屏幕配置。平板使用同一模拟器调整尺寸，未覆盖独立平板硬件、各组合的全量交叉验证或真实外部存储。详细协议见[备份格式](backup-format.md)。

## 首版验收记录

2026-12-22。开发分支 `codex/settings-backup`，基于 `main` 的 `0df12d1`。本轮把已确认的 A 设置、个人信息与备份交互接入生产页面；测试入口仅在 `test/support/native_settings_backup_fixture.dart`，不增加正式演示入口。协议与兼容约束见 [备份格式](backup-format.md)。

## 适用规则与复用

| 规范原文及位置 | 实现位置 | 自动化证据 | 实际截图／设备证据 |
| --- | --- | --- | --- |
| [UI 规范](ui-guidelines.md)“界面去重与筛选契约”：同一画面已表达的信息不重复；普通操作不加常驻教学 | `settings_center.dart`、`site_account_overview.dart`、`backup_page.dart`；头像只进入个人信息，安全／隐私／补充独立；横屏详情不重复当前导航标题；结果只表达一次完成状态 | `settings_backup_layout_test.dart`、`account_detail_layout_test.dart` | `phone-portrait-settings-{light,dark}.png`、`phone-portrait-personal-{light,dark}.png`、`tablet-landscape-personal-{light,dark}.png`；独立包原生渲染 |
| 已确认 A 原型及 UI 规范“集中设置 A 与备份”：平板竖屏居中单列 620，横屏侧栏 280／详情 680 | `SettingsMetrics.columnWidth`、`SettingsBody`、`SettingsCenter`；28dp 平板边距，卡片宽 564／624；手机 20dp | 生产页面断言两种卡片宽度、15dp±2 字段右内距、标题与卡片左边缘一致；覆盖旋转编辑状态 | 22 张手机／平板横竖屏浅深主题原始 PNG；校验尺寸、实际背景色与 SHA-256 |
| 同节：个人信息只展示真实资料，缺失不编造；未知字段保留 | 复用 `siteProfileProvider`、`ForumAvatar`、账号编辑／预览；`SettingsField` 与 `SettingsGroup`；缺失头像为中性占位 | 个人信息生产页面回归，含他人资料、账号切换、未知字段、头像失败／返回与位置保持 | 原生截图使用明确虚构的账号与资料；普通包现场未登录，**真实登录后链路未验收** |
| 项目开发约束：UI 继续使用 FTheme 与 Material 映射，不更换已确认视觉体系 | 复用 Forui 按钮、现有 Material 映射、主题红；设置表面按 A 使用深色 #201D22 | 格式、分析；页面浅深主题与放大字体测试 | 同一 Android 模拟器浅深矩阵，无新 UI 框架或运行时字体下载 |
| [UI 规范](ui-guidelines.md)筛选契约：单一 FilterPanel／FilterSummary，默认零占位 | 原生产筛选组件与行为保留；本轮路由只接入设置内容 | 全量测试包含 `filter_presentation_contract_test.dart`，保留既有 CI 命名检查 | 本轮未重新进行筛选页设备验收；设置重构不能据此替代历史筛选设备证据 |
| [开发规范](development-guidelines.md)与格式 v1：账号隔离、事务合并，不恢复凭据或重放提交 | `BackupData` 允许字段适配、`LocalBackupStore`、SQLite 比较后写入；待核对项进入独立只读清单 | `backup_data_test.dart`、`backup_repository_test.dart` 覆盖归属、偏好类型、重复／冲突、事务失败、缺失原文件修复与前后台输入保留 | 原生 SQLite 合并／回滚、独立账号图片隔离、影片分组／1536ms 进度验证；无真实站内写入 |
| 格式 v1：单个完整 .jnext、流式 ZIP64、完整性校验、历史样本不可重写 | `BackupArchive`、有界输出与独立 worker；元数据配额、路径／条目／摘要检查 | 两份独立 Python ZIP 固定样本，其中一份覆盖全部八模块；损坏、未知版本／模块、缺失能力、更新保留、空间与取消测试 | 本机实际通过大于 4GiB 的 ZIP64 打包及完整读取；**不等同 Android／iOS 大文件设备验收** |
| [反馈规范](feedback-guidelines.md)“离开页面、切换主 Tab 或账号／会话变化时清理对应提醒” | `AppFeedbackTarget`、`FeedbackSessionBoundary`、路由观察器；设置内层 Navigator 同样安装 `AppFeedbackObserver` | `operation_feedback_test.dart`、`settings_backup_layout_test.dart` 覆盖错误优先、重复合并、会话迟到结果及手机／平板内层页面进退清理 | `phone-copy-success-light.png` 为帖子菜单实际复制；`phone-feedback-{success,error}-light.png` 为生产反馈组件的注入状态；`tablet-editor-after-feedback-navigation.png` 核对进入编辑后清理。未将注入图片收藏反馈当作真实保存链路 |
| [UI 规范](ui-guidelines.md)“帖子首屏时间”：首次正文出现时确定显示方式，包括缓存预览 | `ForumClock`、`ForumThreadController.displayNow` 与正文时间组件；不从磁盘恢复旧校准时钟 | `forum_time_presentation_test.dart` 覆盖冷／热会话、缓存返回、失败重试及原生夹具在生产页面中的渲染 | `phone-time-{cold,warm}-{preview,fresh}.png`：冷会话完整日期保持，热会话“1 分钟前”保持；数据为虚构夹具，不等同真实登录站点验收 |

卡片宽度、标题归列及字段对齐通过自动化断言与原生矩阵联合核对，不以单独源码或评分代替实际截图，也不扩大为其他平台与业务的验收结论。

## 原生执行证据

使用已有 `Medium_Phone_API_37.0`／Android 17 ARM64 模拟器，在独立 `io.github.jnext.settingscheck` 包中运行生产页面、SQLite 和原生文档桥。普通 `io.github.jnext` 未覆盖、未清数据、未退出账号；未操作 OPPO 或 iOS 设备。手机逻辑视口约 411×844／844×411，平板 834×1194／1194×834，由同一 AVD 调整尺寸，不是真实平板验收。

已实际验证系统目录授权、备份选取、图片及 2 秒合成 H.264 视频的导出／恢复／重复导入，原始媒体字节一致；主站账号 123 的绑定保留，另一个虚构账号的图片保留且未混入所选影片绑定。连续更新同一个输出通过，文件名稳定而版本令牌变化；“立即备份”页面报告实际校验结果。自动任务通过原生 JobScheduler 启动并更新下一次日期；前台导入预览在后台任务完成后仍能恢复。进程与存储故障回归使用注入的测试替身，不能冒充系统强杀验收。

实际媒体、截图、构建日志、哈希和设备交接记录留在仓库外；公开样本仅含虚构／合成数据。截图编号与上述文件名对应，交付时附原始图。目录管理、缓存及其他表单沿用同一设置组件；缓存页保留“管理草稿”，未改变站点提交协议。

提示与时间优化和本轮设置／备份统一合并。追加手机横屏深色、字体 1.3 与平板横竖深色反馈检查；设置子页面进退不携带旧提示。图片收藏成功／失败截图通过测试命令注入，只用于呈现验收；实际剪贴板操作由帖子菜单完成。备份执行结果仍保留原有持续结果页，不用短效提示代替完整、部分或失败状态。

## 构建与限制

Flutter／Dart 使用固定 SDK 与已提交 lockfile；无新增 Dart 依赖、数据库版本、ORM 或服务端。Android 增加私有 JobService 和正常级别开机恢复权限，iOS 增加 BGProcessingTask 与文件书签桥；维护成本为两端的授权、后台调度和文件发布／恢复日志。iOS 的现有视频插件尚不支持 SPM，因此保留 CocoaPods 回退配置和锁文件；没有借本轮合并另一 iOS 分支。

Android ARM64 Debug 和 iOS Simulator Debug 分别构建。APK 必须核对全部原生库的 DEFLATE 压缩、ABI、签名、文件长度与 SHA-256；下载体积与设备占用分别记录在私有交付清单。普通包未安装本次开发版，不能用隔离包占用宣称普通包安装后大小。

以下仍未验收：真实账号详情及编辑／安全／隐私链路、实体 OPPO／iPhone／iPad、Android API 24、真实 Shizuku 受限目录、第三方云盘、AOT Release 后台入口、系统长期调度与各文件发布阶段的强杀恢复。iOS 文件选择、恢复和后台执行仅有源码／构建证据；不得称为 iOS 设备通过。自动任务可能延迟或中断，大视频建议前台；Android `.nomedia` 不代替厂商图库实测。
