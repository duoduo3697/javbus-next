# 集中设置 A 与备份 v1 验收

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
