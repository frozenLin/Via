<p align="center">
  <img src="brand/via-icons/via-blue.png" width="100" height="100" alt="Via">
</p>

<h1 align="center">Via</h1>
<p align="center"><strong>Organize tabs by project. Keep sign-ins separate by account.</strong></p>
<p align="center"><a href="README.md">简体中文</a> · English</p>
<p align="center">
  <a href="https://github.com/frozenLin/Via/releases/latest/download/Via-arm64.dmg"><strong>Download for Mac</strong></a> ·
  <a href="docs/Via/INSTALL.txt">Installation</a> ·
  <a href="#moving-from-arc">Move from Arc</a> ·
  <a href="https://github.com/frozenLin/Via/releases">Release notes</a>
</p>
<p align="center">Apple silicon · macOS 14 or later · Developer ID signed · Notarized by Apple</p>

Via is a Chromium browser for macOS. Give each project its own sidebar, share a work sign-in across projects and keep personal accounts separate. Browse the web, inspect local files and organize tabs in the same workspace.

<p align="center">
  <a href="https://github.com/frozenLin/Via/releases/download/v0.10.0/Via-demo.mp4"><img src="brand/via-demo.gif" width="640" alt="Switching projects, finding tabs, rotating a New York point cloud and reading equations in Via"></a><br>
  <a href="https://github.com/frozenLin/Via/releases/download/v0.10.0/Via-demo.mp4">Download the 21.5 second demo · MP4</a> · <a href="https://portal.opentopography.org/usgsDataset?jobId=usgs1661875042988">LiDAR · USGS 3DEP</a>
</p>

Via opens in English by default. To switch to Chinese, open **Via → Settings → General → Language**, select **Chinese (Simplified)** or **Chinese (Traditional)**, then click **Restart Via** or relaunch the app later to apply the change.

A short, skippable guide introduces the shortcuts on first launch. Open it again anytime from the Via menu.

## Spaces hold your work. Profiles hold your sign-ins.

Say you’re building a robot. Keep sensor specs, code reviews and lab notes in a Robotics space. Put calendars and shared documents in a Team space. Both can use your work profile while your personal space uses a separate profile.

| To do this | In Via |
|---|---|
| Switch projects | Pick a space at the bottom of the sidebar. Each space has its own pins, folders, colors and icon. |
| Enter a space after editing | In Manage Spaces, double-click its title or the empty area of its card to save and enter. The arrow at the bottom works too. |
| Bring over Dia groups | In Dia, choose Settings → Advanced → Export Data. Choose **Via → Import Dia Workspaces…** to open the Markdown export. Each import adds all spaces, preserving nested groups and favorites. Matching names get a number. [How profiles and favorites work](docs/Via/GOOGLE.md) |
| Find a space by account | Click the avatar at the top left. Spaces are grouped by profile. Choose a [primary Google shortcut](docs/Via/GOOGLE.md) for each profile, or open a website in the profile where you signed in. |
| Change accounts mid-task | Right-click the avatar and change the space’s default profile. New tabs use that profile. Loaded regular tabs keep their original session. |
| Sort a busy sidebar | With six or more tabs in Today, [review suggested groups](docs/Via/TIDY.md) on your Mac and select which to apply. |

## Two shortcuts that keep your place

**⌘T　Search over the current page**<br>
Press Esc to dismiss the panel. Type `%` then Tab to find open tabs across spaces using the same profile. If a matching tab is open in another window, Via brings it forward. You can also drag several selected tabs between windows.

**AI is off by default and Chat stays hidden.** Group tabs using local rules without a model. [Optional AI settings](docs/Via/CHAT.md) offer an existing local model, a compatible API, or a shortcut to ChatGPT or Gemini on the web. An API requires a base URL and token. Sending short tab titles requires separate approval.

**⌘O　Preview local files**<br>
Read Markdown with inline and display math, code and Mermaid diagrams. Open PDFs, spreadsheets, presentations and videos alongside your research. Inspect ROS interfaces, MCAP channels and ELF structures, or rotate PCD, PLY, STL and OBJ files. Office support depends on Quick Look. Video playback depends on available codecs.

## Choose which links and files open in Via

In the release build, open Settings → General to make Via your default browser. Select HTML, PDF, Markdown, CSV, Office, image or video files separately. macOS may ask you to confirm each change. Open self-contained HTML with ⌘O or Finder. Inline scripts, diagrams and section links work in an isolated, full-tab preview. External resources are blocked. Files over 2 MiB get a partial static preview. Source files keep their existing editors.

## Give a local agent a specific job

Ask an agent to find scattered documentation tabs and propose a group. Via changes your sidebar only after you review and approve the proposal.

- The interface starts closed. Pairing grants one connection up to 15 minutes. Switching spaces or putting your Mac to sleep revokes it.
- Access starts with the current space and eligible web tabs. History and bookmarks require separate permissions for the selected profile.
- Site details are limited to scheme, host and port. The interface excludes page contents, full paths, passwords, cookies and private windows.

[Pairing and API examples](docs/Via/AGENT.md) · [Security policy](SECURITY.md) · [Report a vulnerability privately](https://github.com/frozenLin/Via/security/advisories/new)

## Install Via

Download **Via-arm64.dmg** from the [latest Via release](https://github.com/frozenLin/Via/releases/latest). Drag Via into Applications, eject the disk image and open Via. You can start with an empty space.

Browser data lives on your Mac. Websites, web searches and extensions can still use the network. For DMG installations, download updates manually from the same release page. A configured source installation can automatically apply verified updates while Via is closed.

## Moving from Arc

When importing just the workspace, select an existing [Via profile](docs/Via/GOOGLE.md) to reuse its active sessions or choose an isolated one. If Google requires a sign-in, Via waits for you to visit the site.

1. Keep the original Arc data and back up any existing Via profile. Quit Arc, open Via’s data settings and select Arc as the import source.
2. Check spaces, pins, favorites and archives before adding optional history or extensions. History is shared across spaces in the same profile.
3. **Keep your password manager.** Via saves and fills local passwords. Arc passwords, cookies and extension sessions stay behind. Some split sign-in forms may require manual password entry. System passkeys are currently disabled.

[Installation guide](docs/Via/INSTALL.txt) · [Releases](https://github.com/frozenLin/Via/releases) · [Security](SECURITY.md)

Technical guides in Chinese include [file formats](docs/Via/FILES.md), [local models](docs/Via/CHAT.md), [recovery](docs/Via/RECOVERY.md), [source builds](docs/Via/P3.md) and [release verification](docs/Via/P9.md).

---

Via builds on [Cra](https://crabrowser.app/) and [Chromium](https://www.chromium.org/). Thanks to the upstream projects and their contributors. See the [MIT license](LICENSE) and third-party notices in About.
