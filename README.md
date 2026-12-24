# Via

Via 是基于 [Cra](https://github.com/crabrowser/cra) 和 Chromium 的 macOS 本地浏览器。当前版本为个人开发构建。应用、资料和测试环境分开，内部保留 Cra 模块名及 P1 资源名。

**使用前请读 [0.8.0 升级说明](docs/Via/P8.md) 和 [Arc 迁移与恢复](docs/Via/P6.md)**。源码版本号无法说明本机安装包的签名、公证或更新状态。先核验本机版本并用测试账号体验，保留现有密码管理器和浏览器资料。

| 操作 | 入口 |
|---|---|
| 按账号找空间、选择共享登录或独立登录 | [顶部彩色入口与底部空间栏](docs/Via/P8.md) |
| 查看每日安全检查和自动安装状态 | [安全更新服务](docs/Via/SECURITY-UPDATE-CHECKS.md) |
| 打开中央搜索框并选择搜索或本地 Chat | [⌘T](docs/Via/CHAT.md) |
| 从 Arc 迁移、隔离演练和核对差异 | [迁移指南](docs/Via/P6.md) |
| 检查登录、密码与隔离 | [登录测试](docs/Via/LOGIN.md) |
| 检查更新、验证签名、恢复资料 | [更新](docs/Via/UPDATES.md) · [发行](docs/Via/RELEASE.md) · [加密备份与恢复](docs/Via/RECOVERY.md) |
| 查看 Chromium 来源、设置启动验证 | Via → 本地存储与安全… |
| 设置 Profile 颜色、Space 纹理和图标 | Via → 外观与图标… · [空间图标](docs/Via/ICONS.md) · [应用图标](docs/Via/APP-ICONS.md) |
| 记录笔记与回顾本空间的活动 | [Via → 空间与分屏笔记](docs/Via/NOTES.md) · [Via → 今日回顾](docs/Via/BRIEF.md) |
| 预览本机文档、工程文件和三维数据 | [⌘O 打开文件](docs/Via/FILES.md) |
| 整理当前 Space 的临时标签 | [Via → 智能整理当前空间](docs/Via/TIDY.md) |
| 授权本地工具查看站点或提出分组请求 | [Via → 本地 Agent · 配对或撤销…](docs/Via/AGENT.md) |

[Arc 与 Dia 功能对照清单](docs/Via/FEATURES.md) · [构建及验收](docs/Via/P3.md) · [提交和公开前检查](docs/Via/PRIVACY-REVIEW.md) · [MIT 许可](LICENSE)

<details>
<summary>上游 Cra 的说明、下载链接及贡献方式，仅适用于 Cra</summary>

<p align="center">
  <img src="brand/cra-segments-icon.svg" alt="Cra logo" width="128" height="128">
</p>

<h1 align="center">Cra</h1>

<p align="center">
  A native macOS browser with a sidebar instead of a tab strip.<br>
  Free and open-source, built to replace Arc one to one.
</p>

<p align="center">
  <a href="https://github.com/crabrowser/cra/releases/latest/download/Cra.dmg"><b>Download for macOS</b></a> ·
  <a href="https://github.com/crabrowser/cra/releases/latest/download/Cra-Intel.dmg">Intel Mac</a> ·
  <a href="https://apps.apple.com/app/id6834101298">iPhone (App Store)</a> ·
  <a href="https://crabrowser.app">crabrowser.app</a> ·
  <a href="https://crabrowser.app/release-notes">What's new</a> ·
  <a href="https://crabrowser.app/help">Help</a> ·
  <a href="https://discord.gg/nQMSBTgFRy">Discord</a>
</p>

<p align="center">
  <a href="https://github.com/crabrowser/cra/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/crabrowser/cra?label=release"></a>
  <img alt="macOS 14+, Apple silicon and Intel" src="https://img.shields.io/badge/macOS-14%2B%20·%20Apple%20silicon%20%26%20Intel-lightgrey">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/github/license/crabrowser/cra"></a>
</p>

<p align="center">
  <a href="https://youtu.be/6S7i6Ilytaw"><img src="docs/screenshots/cra-1-0-video.jpg" alt="This is Cra 1.0, a one-minute video of Cra" width="760"></a><br>
  <sub><a href="https://youtu.be/6S7i6Ilytaw">Watch the Cra 1.0 video</a></sub>
</p>

Arc ends on 22 December 2026. Cra keeps the parts of it worth keeping: spaces, pinned tabs
that remember where they started, favorites, a command bar that searches everything,
Today tabs that archive themselves, split view, Little Windows and Arc's keyboard
shortcuts. Import your Arc sidebar in one go and carry on where you left off.

The app is Swift (AppKit and SwiftUI) and the engine is Chrome's own framework, with Cra's
layer built in, so sites and Chrome extensions work as they do in Chrome.

## Install

<p align="center">
  <a href="https://github.com/crabrowser/cra/releases/latest/download/Cra.dmg"><img alt="Download for Mac" src="docs/assets/download.png" width="272" height="60"></a>
</p>

<p align="center">
  Open the DMG and drag Cra to Applications.<br>
  It's signed and notarized by Apple, and keeps itself up to date.<br>
  On an Intel Mac, download <a href="https://github.com/crabrowser/cra/releases/latest/download/Cra-Intel.dmg">Cra-Intel.dmg</a> instead.
</p>

<p align="center">
  Or with Homebrew, on either kind of Mac:<br>
  <code>brew install --cask cra</code>
</p>

## Coming from Arc

| Arc feature | Cra |
|---|:---:|
| Spaces | ✅ |
| Pinned tabs | ✅ |
| Today tabs and auto-archive | ✅ |
| Favorites | ✅ |
| Folders | ✅ |
| Command bar | ✅ |
| Little Arc | ✅ |
| Split View | ✅ |
| Picture in Picture | ✅ |
| Developer Mode | ✅ |
| Library | ✅ Media, Downloads, Easels, Spaces, Boosts and Archive; screenshots you take show up by themselves in the Library button's downloads list, ready to drag onto a page |
| Air Traffic Control | ✅ |
| Live folders | ✅ |
| Profiles | ✅ |
| iCloud Passwords and passkeys | ✅ The iCloud Passwords extension fills your saved passwords, and passkeys from iCloud Keychain, 1Password or another passkey app sign you in with Touch ID |
| Private windows | ✅ |
| Arc's keyboard shortcuts | ✅ |
| Import from Arc | ✅ |
| Easels | ✅ |
| Boosts | ✅ |
| Peek | ✅ |
| Netflix, Disney+, Spotify and other DRM streaming | ✅ In Safari's engine with Apple's FairPlay; Disney+ and Prime Video [confirmed playing signed in](docs/protected-media.md#confirmed-playing). Not only a fixed list: [any site whose Widevine fails](docs/protected-media.md#widevine-that-fails) moves to Safari's engine by itself, signed in |
| Notes | Left out: Arc itself no longer makes new Notes |
| Arc Max | Ask on Page, Instant Links, Tidy Tabs, Tidy Tab Titles, Tidy Downloads, Notify Me and 5-Second Previews, on the Mac's Apple Intelligence; only Instant Links' search queries leave the Mac, to the search engine |

The [roadmap](https://crabrowser.app/roadmap) lists what's next.

## Import

On first launch, or later from Cra ▸ Import from Arc or Dia…, Cra brings over:

- **Arc:** spaces, pinned tabs, folders, favorites and the archive, plus passwords and
  sign-ins.
- **Yab and Ardia:** spaces, pinned tabs, folders and favorites, plus sign-ins and
  extensions, and Ardia's passwords. A space with sign-ins of its own lands on a Cra profile.
- **Phi:** spaces, pinned tabs, folders and favorites, plus passwords, sign-ins and
  extensions. A space on another Phi profile lands on a Cra profile.
- **Crest:** spaces, favorites, pinned tabs, folders, open tabs and archived tabs, plus
  passwords, sign-ins and extensions. Each space after the first lands on a Cra profile, as
  each Crest space has sign-ins of its own.
- **Dia, Chrome, Brave, Edge, Opera, Vivaldi, Chromium, Helium:** tabs, bookmarks, history,
  passwords, sign-ins and extensions.
- **Zen and Firefox:** open tabs, bookmarks and history, and Zen's spaces, Essentials and
  pinned tabs.
- **Safari:** whatever Safari exports itself (File ▸ Export Browsing Data): bookmarks,
  history and passwords.

Spaces with the same name merge, tabs that are already there are skipped, and every
step can be skipped.

## Keyboard

Cra uses Arc's defaults, and every one can be changed in Settings ▸ Shortcuts. The ones
you'll use most:

| Shortcut | Action |
|---|---|
| <kbd>⌘</kbd> <kbd>T</kbd> | New tab (command bar) |
| <kbd>⌘</kbd> <kbd>L</kbd> | Edit the URL |
| <kbd>⌘</kbd> <kbd>W</kbd> | Close tab |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>T</kbd> | Restore closed tab |
| <kbd>⌘</kbd> <kbd>D</kbd> | Pin or unpin tab |
| <kbd>⌘</kbd> <kbd>S</kbd> | Show or hide the sidebar |
| <kbd>⌃</kbd> <kbd>1</kbd>…<kbd>9</kbd> | Go to space |
| <kbd>⌘</kbd> <kbd>1</kbd>…<kbd>9</kbd> | Go to tab |
| <kbd>⌃</kbd> <kbd>Tab</kbd> | Switch to recent tab |
| <kbd>⌃</kbd> <kbd>⇧</kbd> <kbd>=</kbd> | Split view |
| <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>N</kbd> | New Little Window |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>N</kbd> | New incognito window |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>C</kbd> | Copy URL |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>K</kbd> | Clear Today |
| <kbd>⌘</kbd> <kbd>Y</kbd> | History and archive |
| <kbd>⌃</kbd> <kbd>D</kbd> | Developer Mode |
| <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>I</kbd> | DevTools |

To jump to a specific pin or favorite from any space, go to **Settings ▸ Shortcuts ▸
Pinned Tabs & Favorites**, click the tab's keys and press a combination
with ⌘ or ⌃. Text fields keep ⌃ and ⌃⇧ for editing. To jump while typing, use ⌃⌥ or a
shortcut with ⌘. The shortcut follows the tab when you rename it or move it to another space.
Unpinning the tab pauses its shortcut. You can remove it under **Unavailable Tabs**.

Pages get the first chance at shortcuts Cra doesn't reserve, like in Chrome, so ⌘F in
Google Docs works. The [full list](https://crabrowser.app/shortcuts) is on the site.

## How Cra is built and tested

Cra is open source and built in the open, with contributors sending everything from small fixes to whole
features. One rule keeps that pace from breaking things.

- **Every bug fix ships with a test that fails without it.** Once a fix is released, its test is locked in
  [Tests/promises/](Tests/promises/), and no release goes out while one of them fails.
- **Unit and UI tests and end-to-end scenarios**, each scenario driving the real app, run on every change.
- **Before each release**, the release gate tries everything a page can ask the browser for, like uploads, print,
  dialogs, permission prompts and choosers. See [docs/web-features.md](docs/web-features.md).
- **Crash reports are opt-in** and go straight into the fix queue. Each fix is locked under a crash ID, like an issue.

The rules are in [docs/testing.md](docs/testing.md).

## Privacy and security

Cra has no account, and it shares nothing about how you use it unless you turn that on:
anonymous daily usage stats and crash reports, never the sites you visit
([what they hold](docs/sharing.md)). To count its users, it sends a random ID once a day with
its version and chip; Settings ▸ Privacy ▸ Send anonymous data to Cra turns that and everything
else Cra sends off. Spaces, tabs and the archive are plain JSON in
`~/Library/Application Support/Cra`. A built-in blocker stops
requests to more than 22,000 ad and tracker domains.

Pages run in Chromium's sandbox with site isolation, passwords and cookies are encrypted
with a key in your Keychain, and Chrome's security fixes are checked hourly and shipped
as signed updates. [crabrowser.app/security](https://crabrowser.app/security) says what is
and isn't covered. To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Support Cra

Cra is free and open source and has no investors or ads. If it earns a place on your Mac,
sponsoring it pays for the Chromium updates, the Apple signing and the time it takes to
keep a browser going. It unlocks nothing in the app, and every feature stays free for
everyone.

<p align="center">
  <a href="https://github.com/sponsors/VictorKildahl"><img alt="Sponsor on GitHub" src="docs/assets/sponsor.png" width="272" height="60"></a>
</p>

<p align="center"><a href="https://crabrowser.app/support">Where the money goes</a></p>

### iPhone

Cra for iPhone, the open-source take on Arc Search, is free on the
[App Store](https://apps.apple.com/app/id6834101298) for iPhone and iPad
([crabrowser.app/iphone](https://crabrowser.app/iphone)). New builds reach the
[TestFlight beta](https://testflight.apple.com/join/e7SdnNEr) first. It needs iOS 17; Browse for Me
and Summarize run on the iPhone's own Apple Intelligence. Its code is in [`iOS/`](iOS) and its
status in [docs/ios-parity.md](docs/ios-parity.md).

## Build from source

    scripts/build.sh          # fetches the engine on first run, builds build/Cra.app
    scripts/run.sh            # build if needed, then open
    scripts/dev.sh            # dev loop: debug CraDev.app, rebuilds + relaunches on save

Needs Xcode 16+. The engine is Chrome's own framework with Cra's layer built into it
([docs/chromium-engine.md](docs/chromium-engine.md)); the build downloads a published copy, and
`scripts/build-chromium.sh` builds it from Chrome's source. The iPhone app builds with
`scripts/ios.sh build` (Xcode 26 with the iOS platform, no Chromium). [CONTRIBUTING.md](CONTRIBUTING.md)
covers sending a change, and [docs/development.md](docs/development.md) covers the code
layout, scripting hooks and test instances.

## Licence

MIT, see [LICENSE](LICENSE). Arc is a trademark of The Browser Company. Cra is an
independent project and is not affiliated with it.

</details>
