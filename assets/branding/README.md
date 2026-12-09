# JNext 品牌字标

2026-12-02，维护者选择桌面图标 A：红底白色 C 版 J，保留最初选定的复古衬线字形。

`jnext-mark.svg` 是从维护者本地保留的原始 PNG 母稿 提取的轮廓，不是设计展示板中重新生成的 J。原母稿于 2026-11-04 使用内置 ImageGen 生成，其 SHA-256 为 `eee6dde2baf806bc31b11d2b8062783682ba03f500d8a1922e317b8b265bce52`。母稿与提示词继续留在被忽略的本地交接目录；本目录只保留 App 所需的派生矢量与来源说明。

轮廓通过 macOS Vision `VNDetectContoursRequest` 提取：1254 像素、明字暗底、contrastAdjustment 2；polygonApproximation epsilon 0.00035，保留 146 个轮廓点。矢量画布 108×108，字标等比缩放到 66 高并按轮廓包围盒居中，没有用字体替换、重新描画字形或添加描边。

在仓库根目录执行：

```sh
swift tool/generate_app_icons.swift
```

生成器只使用 macOS 系统 AppKit / CoreGraphics，不增加 App 依赖。Android 前景矢量由本 SVG 等比缩小至 2/3，字标高 44 dp，所有轮廓点均在半径 33 dp 的安全圆内。浅色背景为 `#C43A4E → #BE3347`，字标白色；深色背景为 `#252126 → #151416`，字标 `#FF8696`，两版共用同一轮廓与尺寸。API 26 起使用自适应图标，API 33 起提供同字形单色层；旧系统生成圆角方形与圆形 PNG。Android 通过原生启动别名应用对应版本，避免仅提供夜间资源而被桌面缓存。

iOS Contents.json 使用 1024 单尺寸 Any／Dark 条目，由 Xcode 派生所需尺寸。Any 保持不透明；Dark 按 [Apple 图标目录文档](https://developer.apple.com/documentation/xcode/configuring-your-app-icon) 使用透明底上的浅红 J，背景由系统提供。两者均不预制外部圆角；本机没有完整 Xcode，尚未编译 iOS 图标目录。

上述 Android / iOS 矢量和 PNG 均来源于本 SVG，由同一脚本生成；生成器内的断言检查轮廓尺寸和安全区。真实设备结果和未验证项见 [接入状态](../../docs/remaining-integration-status.md)。

登录页使用 `jnext-icon.png` 与 `jnext-icon_dark.png`，为同一生成器输出的 192×192 PNG，与 Android xxxhdpi 圆角方形资源逐字节一致。两张共用原有 SVG 轮廓与浅深色方案，作为 Flutter 素材跨平台复用，不用系统字体近似字形，不引入 SVG 运行依赖。

Flutter 启动等待画面使用 `tool/generate_startup_assets.py` 从同一 SVG 生成的 `launch_mark_points.dart` 多边形，与原生动画终态使用相同变换、尺寸及主题色，不使用字体替代或新增 SVG 运行依赖。执行 `python3 tool/generate_startup_assets.py --check` 可同时校验原生资源和 Flutter 轮廓。
