# 沿用 Via 登录与辨认 Google 账号

**想在导入空间后继续使用已有登录，先检查目标 Via Profile。** 在该 Profile 的新标签里打开 Google，确认网页显示你要使用的账号。如果登录仍然有效，导入时选择同一个 Via Profile 就能沿用该会话。只在 Arc、Dia 或 Chrome 中登录过的账号，仍需在 Via 中完成首次登录。网站也可能要求重新验证。

## 导入空间时选择登录环境

1. 打开设置中的「从其他浏览器导入」，选择 Arc 或受支持的 Chromium 浏览器，勾选要导入的空间。导入 Dia 时，请使用下方的专用入口。
2. 打开「选择 Via 登录环境」。为每个来源选择「新建独立 Profile」、「Google 入口」或复用已有 Profile。前两项都会新建独立的登录环境，只有复用已有 Profile 才会共享它的所有网站登录。
3. 检查映射后继续。同一来源 Profile 下的空间共用一个目标。不同来源 Profile 可以选同一个 Google 入口，但不能合并到同一个已有 Profile。再次导入已关联的 Arc 空间时请选择该空间当前的 Profile。若提示冲突，请核对原空间和目标后再试。
4. 导入后，在新空间打开新标签核对网站自己的账号菜单。只要对应会话仍有效，就不需要为了这个空间再次登录。

新建的空间和 Profile 沿用来源中的名称，不自动添加浏览器前缀。空间重名时会加上编号。已有空间和 Profile 的名称保持不变。

这个选项仅导入空间和标签。Arc 的固定标签随空间保留。收藏、历史、归档、设置和扩展会跳过。选择登录环境不会读取来源浏览器的密码、Cookie 或登录令牌。有关检查范围请参阅[登录回归](LOGIN.md)。

## 从 Dia 导入全部空间

在 Dia 的 Settings → Advanced → Export Data 保存 Markdown 文件。选择「Via → 导入 Dia 工作区…」，选取文件并核对空间、分组、标签及收藏数量。点「导入全部空间」后，文件中的每个工作区都会新增一个 Space，同名空间自动编号。重复导入也会再新增一套，可在空间管理页删除多余的副本。

嵌套组保留为文件夹，未分组的普通标签放在 Today。默认每个新空间使用独立 Profile，收藏进入新收藏栏。如果改用已有登录，收藏会放进新空间的 Favorites 文件夹，原收藏栏保持不变。导出文件里的网址可能包含私人信息，核对完成后请妥善保管或删除。本次操作只导入快照，不会迁移网站登录。

## 使用本机 Google 账号入口

每个 Profile 可以指定一个主 Google 账号标识。共用这个 Profile 的空间显示同一头像。你可以在一个 Profile 中登录多个 Google 网站账号，选择头像不会改变网站默认账号。

### 在普通空间使用已保存的账号

- 点击头像，选「切换主 Google 账号」。新建 Profile、创建独立空间或导入时也可以选择已有入口。选择器列出来源 Profile，方便区分同名账号。主账号有照片时优先显示照片，只有名称时显示首字母。
- 选「在原 Profile 打开 Google」，再选一个账号。Via 会切到保存该账号的 Profile，在那里打开 Google 的账号选择页。Google 网页只能列出该登录环境中的可用账号。登录失效时，Google 可能要求重新验证。
- 如果要用 Google 登录第三方网站，在这个网站的 HTTPS 页面打开头像菜单，选「在原 Profile 打开本站首页」。Via 会打开原 Profile 中的新标签，仅带过去网站的来源地址。原页面、路径、查询参数和授权回调都留在原处。在新标签中重新点击网站的 Google 登录按钮。这个网站的会话也会保留在新标签所在的 Profile。
- 「解除主账号标识」只清除当前 Profile 的选择。「从本机移除账号入口」会同时解除其他 Profile 对该入口的引用。两者都不会退出网站。删除来源 Profile 会移除它的入口。

### 从已登录的 Via 页面选择

1. 在目标空间打开新标签，访问 Google 账号、Gmail 或 Drive。若页面已经显示目标账号，无需退出再登录。
2. 点击侧栏左上角头像，选择「使用当前 Google 账号…」。如果菜单项不可用，先点「登录或切换 Google 账号…」，用网页自己的账号菜单选好账号，等头像出现。
3. 核对预览。可把建议的邮箱改成昵称，再点「保存并设为主账号」。未能读到名称时请填入一个能认出的名字。
4. 在「设置 → Profiles」核对头像和来源。要记录另一个账号，先在网页切换，再选「保存当前账号或更新头像…」。同一个 Profile 中的不同账号请使用不同名称。

### 从其他浏览器选择名称和头像

点击头像，选择「导入 Google 账号标识…」，再选择 Chrome、Arc 或 Dia。Via 从选定浏览器的本机 Profile 列表寻找有 Google 账号信息的记录。选中后预览、确认。只有名称时显示首字母。这个入口指向接收标识的 Via Profile，首次使用时可能需要在 Via 登录。

有的网站已经登录，但浏览器本身没有登记 Google 账号。这时列表可能是空的。请使用上面的网页方式。此入口不读取其他浏览器的密码库、Cookie 或登录令牌。新 Profile 仍需在网页完成首次登录。

## 切换 Profile 和隐私

- 左键头像查看按 Profile 分组的空间，右键更换当前空间的默认 Profile。新标签采用新的登录环境，已加载的普通页面继续使用原来的登录。两者不同时，头像菜单会分别列出。
- 默认只尝试在当前、同一 Profile、非私密的受支持 Google 页面上辨认一个清晰可见的账号头像。菜单中的手动更新可以重新读取刚切换的账号。未绑定主账号时可右键「选择本机头像…」。
- 自动读取的网页头像只在窗口内存中暂存。主动选取时才尝试读取账号按钮上显示的邮箱。确认后，名称和缩略图保存在本机 Via 资料目录，属于个人资料，备份与导出时请妥善保护。标识不用于认证，不提供给 Via 的本地 Agent 接口。登出网站不会自动删除你确认的标识。

## Reuse a Via session when importing spaces

If a site is already signed in to a Via profile, choose that profile under **Choose profiles for sign-ins** when importing spaces. Spaces from one source profile share a destination. Different source profiles need separate destinations. They can use the same Google shortcut while keeping independent sessions. This option imports spaces and tabs, skipping favorites, history, archives, settings and extensions.

Via does not transfer passwords, cookies or sign-in tokens from the other browser. A new profile needs its own sign-in. The site may require reauthentication even with an existing Via profile.

## Import all Dia spaces

Use **Settings → Advanced → Export Data** in Dia. Choose **Via → Import Dia Workspaces…**, select the Markdown export and review the counts. **Import All Spaces** adds every workspace on each run. Matching names get a number. You can remove extra copies in Manage Spaces.

Nested groups become folders. Ungrouped tabs go to Today. Each space starts with a separate profile and its own favorites by default. If you choose an existing profile, imported favorites go into a Favorites folder in the new space, leaving the shared grid intact. Via imports a snapshot of the exported workspace. Website sessions stay in their original profiles. The export can contain private links. Store it securely or delete it after verification.

## Local Google shortcuts

Open a Google page in the profile where you signed in. Click the sidebar avatar, select the current account, check the picture and save. Repeat for each account you want to keep. Use distinct labels for accounts in the same profile. You can also import a local label and picture from Chrome, Arc or Dia. Website sign-in may still be required.

Choose a primary shortcut in the avatar menu, in Settings → Profiles, or when creating or importing a profile. All spaces using that profile show its primary picture. Other accounts stay available. Choosing a shortcut keeps the current website sessions isolated.

To use an existing Google login, choose the account’s original profile from the avatar menu. For third-party sign-in, open the current HTTPS site's homepage in that profile, then start sign-in there. Via leaves paths, queries and sign-in callbacks behind. The website's session stays in that profile. Google controls the accounts it offers and may ask you to sign in again.

Unbinding only clears the current selection. Forgetting an entry removes all references to it on this Mac. Neither signs you out. Private windows never offer shortcuts. The local agent cannot read this directory.
