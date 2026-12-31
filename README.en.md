<h1 align="center"><img src="Resources/Brand/Qing.png" width="46" align="middle" alt="Qing"> Life Partner</h1>

<p align="center">
  <strong>A desktop pet and menu bar toolbox for your Mac</strong><br>
  Control your Mac from your phone, double-click Qing to capture text, or let her watch a download while you take a break.<br>
  <sub><a href="#license">Source available · Free for personal, noncommercial use</a> · Commercial use, organizational use and redistribution require written permission.</sub>
</p>

<p align="center">
  <a href="#phone-remote">Phone remote</a> · <a href="#see-qing-at-work">Screenshots and demos</a> · <a href="#all-58-modules">58 modules</a> · <a href="#try-it-on-your-mac">Setup</a> · <a href="Docs/Codex.md">Codex guide</a> · <a href="README.md">简体中文</a>
</p>

| Feature | What you can do |
| --- | --- |
| 📱 [Phone remote](#phone-remote) | Scan to pair, pause video, adjust volume, scroll, move the pointer or send a photo from your phone. |
| 💧 [Daily logs](Docs/Manual.md#快速记录) | Log water, bathroom breaks and cigarettes. Track expenses, set water reminders and see a daily receipt. |
| 📸 [Screenshots](Docs/Manual.md#截图和贴图) | Annotate, redact, extract text, read QR codes, translate, copy or pin an image above other windows. |
| 👀 [Screen watcher](Docs/Manual.md#屏幕助手) | Get an alert when a status changes or text appears or disappears. Float a live crop in a separate window. |
| 📖 [Translation](Docs/Manual.md#划词翻译和单词本) | Translate between English and Chinese, listen to English, review words and revisit on-screen subtitles. |
| 📋 [Clipboard and files](Docs/Features.md#桌面与文件) | Search copied text, queue pastes, park files with Qing or check which app is using one. |
| 🪟 [Windows](Docs/Tools-3.2.md#小青窗口魔法) | Pair an editor and a browser in a 2:1 split, restore layouts or switch input sources per app. |
| 🐍 [Pet and wheel](Docs/Features.md#小青与轮盘) | Assign click actions and per-app wheels. Summon Qing to your pointer with a shortcut. |
| 🎧 [Hands-free controls](Docs/Features.md#遥控与守护) | Use camera gestures, mute on headphone disconnect or block accidental clicks while away. |
| 📊 [Mac status](Docs/Manual.md#mac-系统状态) | Inspect CPU load, memory pressure, cache and swap. Sampling stops when you close the panel. |
| 🛠️ [Developer tools](Docs/Features.md#任务与开发) | Check Codex and Claude Code quotas, get task alerts, format JSON and look up local ports. |

**58 modules and 96 tool entries, including five editable routines.** A new installation starts with 10 modules. Search 工具箱 → 模块管理 to enable individual features. Put your favorites in the menu bar, desktop widgets or Qing’s wheel.

### New in 5.0

Open the snake's menu and choose **··· → 5.0 新功能** to see the 14 additions. Upgrading keeps your previous settings and starts these additions switched off. You can also open the new section from the module manager sidebar. Click a question mark for offline help in Chinese. [Step-by-step instructions in Chinese](Docs/Tools-5.0.md)

| When you want to… | Try |
| --- | --- |
| Explain a change to Codex | Mark several points on a screenshot, add instructions and export a review checklist. |
| Leave a build and a download running | Combine their completion events and ask Qing to tell you when both are done. |
| Catch the end of a video | Choose an episode limit or add a specific player button to the paired phone. |
| Show someone how you work | Create a guide, compare a shared wheel layout or invite a nearby colleague to a short break. |

<p align="center">
  <img src="Docs/Tools50/50-requests.png" width="420" alt="Annotate a screenshot and check off the requested changes">
  <img src="Docs/Tools50/50-visits.png" width="267" alt="Vote on lunch and take a break with another Qing"><br>
  <sub>Numbered requests and pet visits, shown with a sample image and the local rehearsal. Click to enlarge.</sub>
</p>

## Phone remote

Lean back and pause a video without reaching for the keyboard. To scroll a long article, place the Mac pointer over it and swipe on the phone. **The remote runs in a mobile browser. No companion app is required.**

<p align="center">
  <img src="Docs/Review/PhoneControl.png" width="178" alt="Media buttons and touch area">
  <img src="Docs/Review/PhoneLife.png" width="178" alt="Daily logs and expenses">
  <img src="Docs/Review/PhoneTransfer.png" width="178" alt="Text, photo and file exchange">
  <img src="Docs/Review/PhoneScreen.png" width="178" alt="Watched regions, subtitles and screenshot requests"><br>
  <sub>Control · Log · Transfer · Screen. The actual 4.0 phone interface rendered in WebKit on a Mac with sample data. Click to enlarge.</sub>
</p>

### Pair your phone

1. Enable 手机遥控 in 工具箱 → 模块管理. Connect both devices to the same trusted private Wi-Fi network.
2. Open 手机遥控 in the toolbox and click 开启配对. Scan the QR code with your phone and compare the six digits on the two devices.
3. If they match, choose 一致，允许连接 on your Mac, then 收起面板. When done, use the phone icon in the menu bar and choose 断开并关闭.

Only media and scrolling are selected initially. Sending input requires macOS Accessibility permission. Enable other actions individually on your Mac. Disconnecting resets them. Keep the pairing code private.

| Tab | After you allow access |
| --- | --- |
| **遥控 · Control** | Scroll, move and tap. Adaptive controls can seek in a video, turn a page or switch browser tabs. |
| **记录 · Log** | Record drinks, breaks and expenses in the same ledger as the Mac. Edit the time or undo on the Mac. |
| **传输 · Transfer** | Send plain text either way, put a photo in Qing’s file shelf or retrieve a file shared by the Mac. |
| **屏幕 · Screen** | Check watcher counts, revisit subtitles and see a region selected on the Mac. Each main-screen capture requires separate approval on the Mac. |

<details>
<summary><strong>See the unfolded layout and video controls</strong></summary>

On a wide screen, the media controls and touch area sit side by side. You can also select a supported player as the target.

<p align="center">
  <img src="Docs/Review/PhoneWide.png" width="496" alt="Side-by-side controls and touch area on a wide screen">
  <img src="Docs/Tools3/movie.png" width="204" alt="Video-specific controls, including skip and speed">
</p>

[Permissions and transfer limits](Docs/Tools-2.0.md#手机遥控) · [Adaptive controls](Docs/Tools-3.0.md#4-手机遥控随应用换键) · [Player selection](Docs/Tools-3.1.md#视频阅读和计时)

</details>

## See Qing at work

### Pick a tool without reaching for a shortcut

Hold Qing for about 0.35 seconds, slide to a tool and release. Drop a file to park it or hover until the wheel appears and choose 谁在用 to see who has it open. Double-click to capture a region. Right-click to customize the gestures.

<p align="center">
  <img src="Docs/Review/Practice.gif" width="460" alt="Using the wheel, dropping a file and annotating a screenshot">
  <img src="Docs/Tools32/drop.png" width="246" alt="The file wheel with Who is using it selected"><br>
  <sub>20 seconds in the practice window using a sample file and built-in screenshot.</sub>
</p>

Press **⌃⌥P** to bring Qing to your pointer. Choose a different character or [design a pet with AI](Docs/Manual.md#让-ai-做自己的角色).

### Send an error screenshot without your contact details

Use **⌃⌥S** to select the area and choose 自动打码. Cover anything missed before copying or dragging the result into another app. Choose 取字 if you need editable text. [More image tools](Docs/Tools-2.0.md#截图与图像工具) include scrolling capture, GIFs, a color picker and table extraction.

<p align="center">
  <img src="Docs/ShotTools.png" width="340" alt="Sample screenshot before redaction">
  <img src="Docs/ShotPrivacy.png" width="340" alt="Redacted sample phone and email, with the QR code still visible"><br>
  <sub>Check the entire image before sharing. In this example the QR code is still visible.</sub>
</p>

### Go refill your glass. Qing can watch the progress bar.

Select the status area. Choose 帮我盯着 → 文字出现 and enter the text you expect, such as <code>Complete</code>. Qing can bring a snapshot to your pointer when it appears. For a live view of part of a video, choose 动态贴图.

<p align="center">
  <img src="Docs/Watch.png" width="253" alt="Watcher alert showing Complete">
  <img src="Docs/Dynamic.png" width="340" alt="Live crop with a pause button">
</p>

Keep your Mac awake and any fixed screen area visible. Heading to a meeting? Use [记住此刻](Docs/Tools-3.0.md#9-小青帮我记仇) to leave yourself a next step and 接着刚才 to switch back.

### From your first glass of water to your end-of-day receipt

Click a counter to add one and double-click to undo the last event of that kind. Track expenses, estimate cigarette costs by brand and price, and set reminder intervals. Type or say “早上九点喝水，午饭 26 元” to backfill a morning drink and lunch after checking the draft. A new day starts at midnight. Past entries stay available.

<p align="center">
  <img src="Docs/Review/MacSummary.png" width="216" alt="Menu bar quick actions and Mac status">
  <img src="Docs/Review/MacDetail.png" width="216" alt="CPU load and memory pressure details">
  <img src="Docs/Tools3/receipt.png" width="278" alt="A receipt with optional fields and sample totals"><br>
  <sub>Quick actions · System details · Customizable daily receipt</sub>
</p>

[Quick panel](Docs/Manual.md#快速记录) · [Backfill](Docs/Tools-3.1.md#生活记录与提醒) · [Smoking intervals](Docs/Manual.md#吸烟记录与间隔) · [Widgets](Docs/Manual.md#桌面小组件)

### Pair your windows and keep an eye on tasks

Hold **⌥** while pressing Qing to arrange windows. After connecting build or client events, Qing can alert you about failures, completed tasks or pending confirmations. AI 额度管家 shows available quota and reset times.

<p align="center">
  <img src="Docs/Tools32/wheel.png" width="244" alt="Eight-way window arrangement wheel">
  <img src="Docs/Tools32/quota.png" width="446" alt="Sample Codex and Claude Code quota windows and reset times"><br>
  <sub>Window layout wheel and sample quota data. Client integrations and automatic checks require separate setup.</sub>
</p>

[Window pairs](Docs/Tools-3.2.md#小青窗口魔法) · [Task events](Docs/Tools-3.0.md#1-小青值班) · [Quota](Docs/Tools-3.2.md#ai-额度管家)

## All 58 modules

Expand a group to see what each module does. The links use the names you can search for in the Chinese UI. [Preset and shortcut guide](Docs/Features.md)

<details>
<summary><strong>Qing and the wheel · 9</strong></summary>

- [Qing's wardrobe · 小青养成](Docs/Tools-5.0.md#小青养成) Unlock six accessories through daily activities and a customizable evening schedule.
- [Pet visits · 桌宠串门](Docs/Tools-5.0.md#桌宠串门) Pair with a trusted colleague on your LAN for a coffee, a lunch vote or a shared break.

- [桌宠与睡眠](Docs/Manual.md#桌宠和手势)　Pick a character, change click actions or give Qing a nap.
- [桌宠音量旋钮](Docs/Tools-3.1.md#按应用换方向或用鼠标侧键)　Scroll over Qing to adjust the system volume.
- [小青快捷轮盘](Docs/Tools-3.0.md#2-小青快捷轮盘)　Hold, slide and release to launch a tool from a six-way wheel.
- [按应用切换轮盘](Docs/Tools-3.1.md#按应用换方向或用鼠标侧键)　Use different wheel actions in each app.
- [鼠标侧键与中键](Docs/Tools-3.1.md#按应用换方向或用鼠标侧键)　Open the wheel with a side or middle mouse button.
- [背包、便签与书签](Docs/Tools-2.0.md#快捷键蛇尾书签和桌宠背包)　Park files, jot down a note or save your reading position.
- [拖放轮盘](Docs/Tools-3.1.md#拖到桌宠上)　Drop text, images or files to see matching actions.

</details>

<details>
<summary><strong>Desktop and files · 12</strong></summary>

- [Context reminders · 条件提醒](Docs/Tools-5.0.md#条件提醒) Get a reminder when you return to a selected app, document or project, or reconnect a disk.
- [Carry-over case · 临时行李箱](Docs/Tools-5.0.md#临时行李箱) Keep only selected temporary items across a restart and pick what to retrieve before expiry.

- [Mac 系统状态](Docs/Manual.md#mac-系统状态)　Check CPU and memory pressure over the last minute.
- [小青窗口魔法](Docs/Tools-3.2.md#小青窗口魔法)　Tile, center, pair and restore windows.
- [文件占用查询](Docs/Tools-3.2.md#文件占用查询)　See which visible processes have a file, folder or volume open.
- [剪贴板历史](Docs/Manual.md#办公助手)　Opt into text history and search, translate or decode copied text.
- [连续粘贴](Docs/Tools-3.0.md#7-连续粘贴)　Queue several snippets and paste one per ⌃⌥V.
- [边缘抽屉](Docs/Tools-3.1.md#工位上的三个设置)　Tuck panels into a screen edge and hover to peek.
- [下载收件](Docs/Tools-3.0.md#5-下载收件)　Watch a folder for new files, then preview or park them.
- [工作现场存档](Docs/Tools-3.0.md#6-工作现场存档)　Save named window layouts and restore them after a meeting.
- [小青帮我记仇](Docs/Tools-3.0.md#9-小青帮我记仇)　Bookmark the app and next step when interrupted.
- [自动切换输入法](Docs/Tools-3.1.md#工位上的三个设置)　Set a preferred input source per app.

</details>

<details>
<summary><strong>Screenshots and translation · 10</strong></summary>

- [Numbered requests · 圈图提需求](Docs/Tools-5.0.md#圈图提需求) Mark multiple changes on a screenshot, dictate notes and export an annotated checklist for review.
- [Step-by-step guides · 图文教程](Docs/Tools-5.0.md#图文教程) Capture one step at a time and export a guide as Markdown, HTML and PDF.

- [截图与贴图](Docs/Manual.md#截图和贴图)　Capture, annotate, read text and QR codes, redact, translate or pin.
- [截图拖出附件](Docs/Tools-3.1.md#截图拖出附件)　Drag a completed screenshot into an app as a file.
- [屏幕助手](Docs/Manual.md#屏幕助手)　Watch a region, float a live crop or capture a scrolling page or GIF.
- [双语字幕](Docs/Tools-2.0.md#屏幕助手)　Translate visible subtitles on screen.
- [刚才那句](Docs/Tools-3.0.md#8-刚才那句)　Revisit recent lines, look up words and hear their pronunciation.
- [划词与单词本](Docs/Manual.md#划词翻译和单词本)　Toggle translation with ⌃⌥D, hear English and review unstarred terms too.
- [图像处理](Docs/Tools-2.0.md#截图与图像工具)　Compress, compare or frame images, extract tables and create QR codes.
- [自动阅读](Docs/Tools-3.1.md#视频阅读和计时)　Auto-scroll approved browsers at your own pace.

</details>

<details>
<summary><strong>Life and logs · 9</strong></summary>

- [Time price tags · 时间价签](Docs/Tools-5.0.md#时间价签) Convert a price to working time, add a wish or leave the purchase for tomorrow.
- [Saved fixes · 经验记忆](Docs/Tools-5.0.md#经验记忆) Pair a problem with a solution and an optional screenshot, then search similar errors locally.

- [生活提醒](Docs/Manual.md#喝水提醒)　Schedule hydration reminders and set a separate smoking interval goal.
- [一句话补记](Docs/Tools-3.1.md#生活记录与提醒)　Backfill several events from a single Chinese sentence.
- [按住说话补记](Docs/Tools-3.1.md#生活记录与提醒)　Dictate entries and review times and amounts before saving.
- [打工小票](Docs/Tools-2.0.md#睡眠打工小票和组合)　Make a daily, weekly or monthly receipt and hide private items.
- [打工结算与心愿](Docs/Tools-3.0.md#11-打工结算与心愿)　Estimate earnings using your own rules and track a savings goal.
- [私人记忆](Docs/Tools-3.0.md#12-私人记忆)　Tag snippets and find them by keyword.
- [摸鱼小游戏](Docs/Tools-3.0.md#10-小青的休息室)　Play Snake or a vocabulary matching game while you wait.

</details>

<details>
<summary><strong>Remote control and Desk Guard · 10</strong></summary>

- [Read a phone screen · 手机举屏识别](Docs/Tools-5.0.md#手机举屏识别) Show your phone to the Mac camera or open an image. Check extracted codes, prices and text locally.
- [Episode limit · 看完这一集](Docs/Tools-5.0.md#看完这一集) Stop QuickTime or VLC near the end of a selected episode. A separate browser mode watches visible text.
- [Media coordination · 媒体协调](Docs/Tools-5.0.md#媒体协调) Pause a playing song for a video and ask before resuming the same track on the same output.
- [Move a player button · 按钮搬家](Docs/Tools-5.0.md#按钮搬家) Give a paired phone temporary access to selected controls in the original foreground window.

- [手机遥控](Docs/Tools-2.0.md#手机遥控)　Pair a browser to control the Mac, log expenses or exchange text.
- [随应用换键](Docs/Tools-3.0.md#4-手机遥控随应用换键)　Switch phone controls to fit the active app.
- [锁定播放器](Docs/Tools-3.1.md#视频阅读和计时)　Keep controlling a supported player when you switch windows.
- [摄像头手势](Docs/Manual.md#手势遥控)　Map Mac camera gestures to playback, volume and scrolling.
- [耳机防外放](Docs/Tools-3.0.md#3-耳机防外放)　Try to mute or pause when headphones disconnect.
- [离席守护](Docs/Manual.md#办公助手)　Block accidental clicks with Qing in the regular app. The desktop stays visible. Lock macOS to protect sensitive content.

</details>

<details>
<summary><strong>Tasks and developer tools · 8</strong></summary>

- [Grouped waits · 组合等待](Docs/Tools-5.0.md#组合等待) Combine task events, screen watches and download arrivals. Choose any or all and a timeout.
- [Share settings · 分享配置](Docs/Tools-5.0.md#分享配置) Compare selected module switches, shortcuts, wheels, tiles and pet gestures before importing.

- [小青值班](Docs/Tools-3.0.md#1-小青值班)　Get build, Codex and Claude Code status alerts after connecting them.
- [任务防休眠](Docs/Tools-3.1.md#工位上的三个设置)　Keep the Mac awake for active tasks with a time limit.
- [AI 额度管家](Docs/Tools-3.2.md#ai-额度管家)　Check remaining quota, reset times and 30-day trends.
- [开发工具](Docs/Tools-2.0.md#开发工具和剪贴板)　Format JSON, convert timestamps and colors, compare text or check local ports.
- [组合动作](Docs/Tools-2.0.md#睡眠打工小票和组合)　Run a sequence of actions from one shortcut.
- [定时动作](Docs/Tools-3.1.md#视频阅读和计时)　Schedule an action, such as stopping scrolling after 20 minutes.

</details>

## Try it on your Mac

**5.0.0 · Build 28** · macOS 14+ · Swift, AppKit and SwiftUI · Tested on Apple Silicon. The UI is in Simplified Chinese. Chinese–English translation requires macOS 15 or later and Apple language packs.

> **Choose a preview or a regular installation.** The preview uses sample content for practice, discards trial data and settings on exit, and skips global shortcuts, Desk Guard (离席守护) and system widgets. To keep your data or use those features, follow the [regular installation guide](Docs/Codex.md#三正式新装或升级).

[Download the source ZIP](https://github.com/Skyoyococo/life-partner-macos/archive/refs/heads/main.zip) and extract it, or clone the [official repository](https://github.com/Skyoyococo/life-partner-macos). You build the app locally on your Mac. Please read the [license](#license) first.

In Codex **on your Mac**, open the folder containing `AGENTS.md` and `Package.swift`. Start a new conversation and paste this request.

```text
Read AGENTS.md and follow Docs/Codex.md. Check this Mac, then build and open
the isolated preview. Show me the Office preset, the three practice gestures
and the screen watcher. Explain in English using the Chinese button names.
Leave my existing app, data and shortcuts intact.
```

For a tour without running anything, ask **“I write code and annotate screenshots. Which tools would help me? Just explain, no installation.”**

You can also build from the project root with Apple's Swift 6 toolchain, a compatible macOS SDK, system Python 3 and a graphical desktop session.

```sh
./Scripts/release.sh
```

Open **Life Partner 预览.app** at the path shown on the last line. Choose 办公 → 试试小青 to practice. This build is signed ad hoc for local review and has not been notarized.

## Pick what you need

| Preset | Modules | Good for |
| --- | ---: | --- |
| Light · 轻量, the default | 10 | Water, expenses, screenshots, word lookup and a file shelf |
| Office · 办公 | 37 | Window layouts, watching downloads, subtitle history and build alerts |
| Daily life · 生活 | 19 | Five log cards, backdated entries and end-of-day summaries |
| Full · 全功能 | 58 | Phone control, camera gestures, mouse buttons and keeping the Mac awake during tasks |

<p align="center">
  <img src="Docs/Review/WorkQuick.png" width="265" alt="Office quick actions in the menu bar">　<img src="Docs/Review/Catalog.png" width="435" alt="Module Manager with six groups, search, switches and memory usage">
</p>

To watch a progress bar in Light, enable just 屏幕助手. Camera access, phone pairing and clipboard collection have their own start controls.

## What does it cost to keep running?

Across three cold starts per mode on one Apple Silicon Mac, build 28 used a median **14.9 MiB** with just the menu bar, **17.9 MiB** with the Light preset and animated pet, and **22.8 MiB** with all modules enabled and the pet animated. In a separate run the main process settled at **42.2 MiB** five seconds after 140 cycles of opening and closing the new tools. Image editing and exports can use more. The OCR process is measured separately. [Footprints, CPU variation and peak usage](Docs/QA-5.0.md)

## Where does my data go?

Daily records stay on the Mac without additional app-level encryption. Successful selection and screenshot translations save **the full source and translation** to the vocabulary book, including unstarred entries. Everyday tools require no AI key. Phone control, pet visits, quota checks and language downloads can use the network. [Privacy and controls](PRIVACY.en.md)

[User manual (中文)](Docs/Manual.md) · [All 58 modules (中文)](Docs/Features.md) · [Codex instructions](AGENTS.md) · [Building and verification](Docs/Release.md)

## License

**Source available. Personal, noncommercial use of this version will always be free.** You can study, build, install and privately modify Life Partner on your Mac. You can also ask Codex to configure it or customize your desktop pet.

| What you want to do | What the license allows |
| --- | --- |
| Log a drink at your desk, remind yourself to take a break or control your own media player | Free for personal, noncommercial use, including at work |
| Recommend it to a friend | Share the [official repository](https://github.com/Skyoyococo/life-partner-macos) so they can download their own copy. Viewing and forking on GitHub are covered by [GitHub’s terms](https://docs.github.com/en/site-policy/github-terms/github-terms-of-service#5-license-grant-to-other-users) |
| Charge for installation, use it for client work, integrate it into a commercial product, or use or deploy it on behalf of an organization | Get written permission first |
| Redistribute source, builds, modified versions, documentation or pet artwork, even for free | Get written permission first, subject to legal exceptions and separate permissions |

You can customize Qing in your personal copy. Do not present a modified build as official or reuse Qing and the icons in other products, asset packs or merchandise without permission.

For commercial or other permission requests, [open a GitHub issue](https://github.com/Skyoyococo/life-partner-macos/issues/new) for [Skyoyococo](https://github.com/Skyoyococo). Outline the version, intended use, user count and distribution method. Issues are public. Leave out private contact details, client information and contracts. Submitting a request does not grant permission.

Read the [Life Partner Personal Noncommercial Use License 1.0](LICENSE#L71) for the full terms and exceptions. Third-party components keep their own licenses, including the [MIT license for @noble/ciphers](Resources/Phone/LICENSE.txt) used by the phone remote.
