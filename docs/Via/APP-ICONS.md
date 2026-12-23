# Via 应用图标

从「Via → 外观与图标」打开应用图标设置。这里的选择会影响整个应用，所有 Profile 共用同一个 Dock 图标。Space 图标在各自的外观面板里设置。

- 首次使用默认的海蓝 V。可切换到珍珠、墨黑、翡翠、紫罗兰、琥珀或珊瑚。「自动」在 macOS 浅色外观下使用珍珠，在深色下使用墨黑。
- 「恢复默认」把 Dock 图标交还给系统。旧版已选的图标继续生效，展开「经典图标」可重新选择。
- 选择或拖入本地图片后，Via 在自己的数据目录保存一份缩放过的 PNG。切换其他预设会保留这份图片。「移除」清除副本，保留原文件。
- 运行时的图标显示在 Dock 和应用切换器里。退出后由 Dock 插件读取同一选择。访达使用签名时打包的默认图标。Via 的这些预设使用固定图稿，未为 macOS 的透明或着色图标样式单独制作资源。

## 构建

[预设表](../../Packages/CraCore/Sources/CraCore/ViaAppIcon.swift)与[绘制程序](../../scripts/via-app-icons.swift)定义了原生图标。海蓝等色调取自 Via 的 Profile 色板。图标的 V 形是独立绘制的，未引入第三方图标。

Via 和 ViaTest 在同步完资源、签名主应用前，通过 [via-app-icons.sh](../../scripts/via-app-icons.sh) 生成暂存包的 `Contents/Resources/AppIcon.icns`、`app-icons/via-*.png` 和 `brand/via-mark*.png`。设置中的「关于」等页面复用透明背景的 V 标记。源树下的 `resources/AppIcon.icns` 参与 Chromium 引擎构建校验，保持原样。不要向已签名的包写入图标。

## 验证

在仓库根目录运行。以下检查只使用临时目录，不会启动浏览器或改写个人偏好。

```sh
work="$(mktemp -d)"
TMPDIR="$work" CRA_TEST_SWIFTC_FLAGS="-j 2" scripts/test-dock-tile-plugin.sh
swift test --package-path Packages/CraCore --jobs 2 --scratch-path "$work/core" \
  --filter 'ViaAppIconTests|AppIconCompositionTests|AppIconBundleTests'
```

测试覆盖图稿尺寸、透明边界、像素网格、浅深色映射、旧选择与自定义图片缺失时的回退，并将退出后的插件选图与应用内规则逐项比较。要检查系统缓存和真实 Dock，还需在隔离的 ViaTest 中操作。

1. 在全新测试资料中核对访达、Dock 和图标面板均显示海蓝 V。
2. 切到翡翠，核对应用切换器。保持图标固定在 Dock，退出再打开 ViaTest，核对仍为翡翠。
3. 试选一张无隐私内容的图片，切到「经典图标」再切回，核对自定义缩略图仍在。
4. 点「恢复默认」，核对 Dock 回到海蓝 V，访达图标保持不变。执行 `codesign --verify --deep --strict build/ViaTest.app` 验证签名。
