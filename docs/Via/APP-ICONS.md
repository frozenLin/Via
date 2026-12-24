# Via 应用图标

点 **Via → 应用图标…**，或打开「设置 → 设计 → 应用图标」。点选图标立即生效，退出后会保留选择。所有 Profile 共用同一个 Dock 图标。单独更改 Space 图标请用「外观与图标…」。

| A · 瓷白 | D · 拉丝银 | E · 冰蓝缎银（默认） | F · 深海镜银 |
|:---:|:---:|:---:|:---:|
| <img src="../../brand/via-icons/via-porcelain.png" width="100" alt="瓷白"> | <img src="../../brand/via-icons/via-aluminium.png" width="100" alt="拉丝银"> | <img src="../../brand/via-icons/via-blue.png" width="100" alt="冰蓝缎银"> | <img src="../../brand/via-icons/via-mirror.png" width="100" alt="深海镜银"> |

- 首次使用、从旧版默认海蓝升级或点「恢复默认」时，显示冰蓝缎银。
- 以前手动选择的其他配色依然生效，可在「经典图标」里切换。「自动」继续在浅色外观下使用珍珠，在深色下使用墨黑。
- 选择或拖入本地图片后，Via 在自己的数据目录保存一份缩放过的 PNG。切换其他预设会保留这份图片。「移除」清除副本，保留原文件。
- 运行时的图标显示在 Dock 和应用切换器里。退出后由 Dock 插件读取同一选择。访达使用签名时打包的默认图标。Via 的这些预设使用固定图稿，未为 macOS 的透明或着色图标样式单独制作资源。

## 构建

[预设表](../../Packages/CraCore/Sources/CraCore/ViaAppIcon.swift)定义展示顺序和稳定的偏好设置标识。[绘制程序](../../scripts/via-app-icons.swift)从[四张 1024 像素原图](../../brand/via-icons)生成各尺寸，沿用 `via-blue` 作为默认标识，保持与 Dock 插件一致。透明标记从默认图稿按照原 V 形路径裁出。经典配色仍由绘制程序生成。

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

1. 在全新测试资料中核对访达、Dock 和图标面板均显示冰蓝缎银。
2. 依次切换瓷白、拉丝银和深海镜银，核对应用切换器。保持图标固定在 Dock，退出再打开 ViaTest，核对仍为深海镜银。
3. 试选一张无隐私内容的图片，切到「经典图标」再切回，核对自定义缩略图仍在。
4. 点「恢复默认」，核对 Dock 回到冰蓝缎银，访达图标保持不变。执行 `codesign --verify --deep --strict build/ViaTest.app` 验证签名。
