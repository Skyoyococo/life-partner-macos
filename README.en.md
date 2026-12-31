<p align="center">
  <img src="Resources/Brand/Qing.png" width="76" alt="Qing, a little green snake curled up on your desktop">
</p>

<h1 align="center">Life Partner</h1>

<p align="center">
  <strong>Go refill your glass. Qing can watch the progress bar.</strong><br>
  A desktop pet for your workday on Mac. Hold to pick a tool, double-click for a screenshot, or drop a file to see which app has it open.
</p>

<p align="center">
  <a href="#try-it-on-your-mac">Try it with Codex</a> · <a href="Docs/Start.md">Walkthrough (中文)</a> · <a href="Docs/Features.md">Feature guide (中文)</a> · <a href="PRIVACY.en.md">Privacy</a> · <a href="README.md">简体中文</a>
</p>

<p align="center">
  <img src="Docs/Review/Practice.gif" width="680" alt="Holding Qing to select a tool, dragging a sample file to the wheel and annotating a screenshot"><br>
  <sub>Three gestures in 20 seconds. Recorded in the real practice window using sample content.</sub>
</p>

## That last 1% of a download

Go get that drink. Select the status line in your download window, and when it says “Complete,” Qing can bring a snapshot of it to your pointer.

Here are three things to try with the Office preset (办公).

1. **Watch for a change.** Open [帮我盯着](Docs/Manual.md#屏幕助手), select an area, choose 文字出现 and enter the text you expect. You can also watch for text to disappear or the image to change. Keep the Mac awake and any fixed screen region visible.
2. **Hide your email before sharing.** [Double-click Qing](Docs/Manual.md#截图和贴图) to capture the error. Choose 打码, draw over your email address and check the result before copying. Choose 取字 to extract the text instead.
3. **Leave yourself a way back.** Use [记住此刻](Docs/Tools-3.0.md#9-小青帮我记仇) to note “Check the third error.” After the meeting, choose 接着刚才 to return to the app you were using.

<p align="center">
  <img src="Docs/Tools32/drop.png" width="200" alt="The file wheel with the option to check which process is using a file">　　<img src="Docs/Watch.png" width="295" alt="An alert showing the selected area with the word Complete">
</p>

## Try it on your Mac

**4.0.0 · Build 24** · macOS 14+ · Swift, AppKit and SwiftUI · Tested on Apple Silicon. The UI is in Simplified Chinese. Chinese–English translation requires macOS 15 or later and Apple language packs.

> **Choose a preview or a regular installation.** The preview uses sample content for practice, discards trial data and settings on exit, and skips global shortcuts, Desk Guard (离席守护) and system widgets. To keep your data or use those features, follow the [regular installation guide](Docs/Codex.md#三正式新装或升级).

Open an authorized copy of the source in Codex **on your Mac**. Choose the folder containing `AGENTS.md` and `Package.swift`. Start a new conversation and paste this request.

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

Life Partner started with three buttons for water and bathroom breaks. The Daily life layout puts them in the menu bar. Click to log an event or double-click to remove the most recent one of that kind. These days Qing can also hold files, look up words and arrange windows.

| Preset | Modules | Good for |
| --- | ---: | --- |
| Light · 轻量, the default | 10 | Water, expenses, screenshots, word lookup and a file shelf |
| Office · 办公 | 31 | Window layouts, watching downloads, subtitle history and build alerts |
| Daily life · 生活 | 16 | Five log cards, backdated entries and end-of-day summaries |
| Full · 全功能 | 44 | Phone control, camera gestures, mouse buttons and keeping the Mac awake during tasks |

<p align="center">
  <img src="Docs/Review/WorkQuick.png" width="265" alt="Office quick actions in the menu bar">　<img src="Docs/Review/Catalog.png" width="435" alt="Module Manager with six groups, search, switches and memory usage">
</p>

Open 工具箱 → 模块管理 to switch [any module](Docs/Features.md) on or off. To watch a progress bar in Light, enable just 屏幕助手. Camera access, phone pairing and clipboard collection have their own start controls.

If your Mac slows down, click [CPU load and memory pressure](Docs/Manual.md#mac-系统状态) below the quick actions to see system-wide trends. Sampling stops when you close the panel.

## What does it cost to keep running?

On one Apple Silicon Mac with pet animation off, the median main process footprint across three runs of build 24 was **13.4 MiB** at cold start with just the menu bar and **30.4 MiB** with the quick panel showing system status. Five seconds after 12 cycles of opening and closing the details, it was **25.1 MiB**. Animation, screenshots and recognition tasks can use more. [Test conditions, animated pet measurements and full results](Docs/QA-4.0.md)

## Where does my data go?

Daily records stay on the Mac without additional app-level encryption. Successful selection and screenshot translations save **the full source and translation** to the vocabulary book, including unstarred entries. Everyday tools require no AI key. Phone control, quota checks and language downloads can use the network. [Privacy and controls](PRIVACY.en.md)

[User manual (中文)](Docs/Manual.md) · [All 44 modules (中文)](Docs/Features.md) · [Codex instructions](AGENTS.md) · [Building and verification](Docs/Release.md)

**Local review only. No public license has been granted.** Original code, characters, artwork and documentation remain all rights reserved. See [LICENSE](LICENSE) and the [third-party license](Resources/Phone/LICENSE.txt).
