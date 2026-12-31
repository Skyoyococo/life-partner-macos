# 用自己的 Codex 配置 Life Partner

[中文首页](../README.md) · [English](../README.en.md) · [按需求找功能](Features.md) · [上手图解](Start.md) · [隐私](../PRIVACY.md)

**个人非商业自用免费。** 在自己的 Mac 上[下载源码 ZIP](https://github.com/Skyoyococo/life-partner-macos/archive/refs/heads/main.zip) 并解压，或在终端克隆[官方仓库](https://github.com/Skyoyococo/life-partner-macos)。

```sh
git clone https://github.com/Skyoyococo/life-partner-macos.git
```

用本机 Codex 打开同时包含 `AGENTS.md`、`Package.swift`、`Scripts` 的项目文件夹，开始新对话。只想了解功能时，看文档即可。如果 Codex 只能访问远程环境，它可以讲解用法，但本机安装和操作需要能访问这台 Mac 的会话。

[Codex 会按项目目录读取 AGENTS.md](https://developers.openai.com/codex/guides/agents-md/)。直接下载了单个 Markdown 文件时，需要补齐整个项目。要推荐给朋友，可以分享官方仓库链接。商用、组织部署或另行分发请先取得书面许可。完整条款和例外见 [LICENSE](../LICENSE)。

## 选一句发给 Codex

**先看看能做什么**

```text
阅读 AGENTS.md 和 Docs/Features.md。
我是设计师，常要截图打码、压图和收集文件。
请用中文推荐最少需要开的模块，每项给一个具体操作和退出方法。
只做介绍，不构建、启动或改设置。
```

**先在 Mac 上试用**

```text
阅读 AGENTS.md，按 Docs/Codex.md 检查这台 Mac 的环境，
构建、验证并打开独立预览。
带我选「办公」，用示例依次练习长按轮盘、拖文件和双击截图。
保留现有应用、真实数据和快捷键。
```

**新装并配置日常使用**

```text
阅读 AGENTS.md 和 Docs/Codex.md。
我想在这台 Mac 上长期使用，日常只要喝水提醒、截图、划词翻译。
请检查是否已有安装，首次安装到 ~/Applications，启动正式应用并用轻量预设。
带我验证三个功能。
已有安装时先告诉我位置和版本，别覆盖。
需要系统授权时告诉我原因，让我自己点。
```

**想用手机控制 Mac**

```text
请先看 README 的「手机遥控」和 Docs/Tools-2.0.md 的配对步骤。
我只想用手机暂停视频、调音量、滚动网页。保留现有预设，只补缺少的模块。
先教我核对两边的六位数字和最少需要的权限，再教我如何断开。
我自己扫码和确认连接，不要把配对码、地址或密钥写进对话。
```

[看手机的遥控、记录、传输、屏幕四个页面](../README.md#手机遥控)

**已经装好了，只改一项**

```text
我想把小青的一个轮盘方向换成「随手便签」，保留其他方向、快捷键和快记布局。
请先确认我用的是哪个版本，教我怎么改、怎么试和怎么恢复。
```

## 先认清要打开的应用

| | 临时试用 | 需要长期使用 |
| --- | --- | --- |
| 文件名 | `Life Partner 预览.app` | `Life Partner.app` |
| 应用标识 | `local.wkbuddy.preview4` | `local.wkbuddy.mac` |
| 记录与设置 | 退出清空，练习使用内置样例 | 保存到本机，升级沿用已有数据 |
| 快捷键与集成 | 不注册全局按键，跳过守护、登录项、系统小组件和外部开发工具接入 | 启用相应模块后按需设置 |
| 如何确认 | 菜单栏小青 →「···」顶部写有「4.0 临时预览」 | 核对实际打开的应用路径与标识 |

练习里的截图和拖放使用样例。主动点击复制、另存或使用练习区外的工具仍可能影响本机。安装 Life Partner 无需提供 API 密钥，也不用接入「小青值班」或「AI 额度管家」。

## 一、检查环境

下面是给本地 Codex 的执行步骤。用户已经装好、只想调整设置时，直接看第四节。请先确认来源可信，检查要执行的脚本，不要粘贴身份令牌、聊天内容或个人文件。

在源码根目录依次检查，遇到失败先说明缺少哪项。

```sh
sw_vers -productVersion
uname -m
xcode-select -p
xcrun --sdk macosx --show-sdk-version
swift --version
/usr/bin/python3 --version
/usr/bin/python3 Scripts/source.py
```

- 应用部署目标为 macOS 14。项目使用 Swift 6 工具链及兼容的 macOS SDK。4.0 在 Apple Silicon 上验证，其他架构尚未实测。完整预览验证需要已登录的图形桌面。
- 缺开发工具时，向用户说明安装内容。用户希望安装时可用 `xcode-select --install` 打开系统安装界面，完成后复查。已有 Xcode 时先核对当前选中的工具链。常规构建不需要 Node、Homebrew 或第三方 Swift 包。
- 最后一项检查文件、版本和相对链接，应输出 `PASS source`。只在确认来源和文件内容后修复丢失的脚本执行位。若文件不全，请重新获取完整目录，避免改脚本跳过校验。

## 二、构建和试用

在源码根目录执行。它会构建应用、用临时数据跑测试并短暂打开自检窗口，耗时取决于 Mac。无需退出已安装的 Life Partner。

```sh
./Scripts/release.sh
```

1. 以成功退出和日志末尾的 `PASS local review` 为准。复制这一行给出的**实际应用路径**。第一次通常为 `dist/4.0.0/Life Partner 预览.app`，再次构建会新建带后缀的目录。不要猜最新目录。
2. 若用户只要构建，交付路径即可。要试用时，进入本次评审目录，执行下列命令。自检进程已退出，需要单独打开预览。

```sh
(
    set -eu
    test "$(plutil -extract CFBundleIdentifier raw 'Life Partner 预览.app/Contents/Info.plist')" = local.wkbuddy.preview4
    codesign --verify --strict --deep 'Life Partner 预览.app'
    open './Life Partner 预览.app'
)
```

3. 选「办公 → 试试小青」。长按小青等轮盘出现，滑动后松手。拖左下角示例文件到小青，停一下再选「谁在用」。双击小青，在打开的编辑器上画框。完成后从带「临时预览」标识的菜单退出。[查看图解](Start.md)
4. 预览任务到此完成。`./Scripts/release.sh --ci` 只验证构建。`swift run` 不会创建带完整资源和隔离标识的预览包。

## 三、正式新装或升级

仅用于明确要求保存数据的本地安装。先检查用户指明的位置、当前运行的应用路径、`~/Applications`、`/Applications`、旧项目的 `dist` 及本机是否已有 Life Partner 使用痕迹。无需读取账本内容。已安装时可直接打开已有应用完成配置。多个副本时先辨认正在用的那份。

**首次安装**　以下命令适用于确认无旧版、且用户希望安装到个人应用目录的情况。从第二节本次评审目录的 **归档** 子目录执行。只使用刚从可信源码构建的包。此版本采用本机临时签名，未做 Apple 公证，校验和用于检查文件一致性。

```sh
(
    set -eu
    target="$HOME/Applications"
    name="Life Partner.app"
    for existing in "$target/$name" "/Applications/$name" "$HOME/Library/Application Support/WKbuddy"; do
        if [ -e "$existing" ] || [ -L "$existing" ]; then
            echo "检测到已有应用或数据，请核对原安装位置。"
            exit 1
        fi
    done
    shasum -a 256 -c SHA256SUMS
    "./更新到 Life Partner 4.0.0.command" --verify
    mkdir -p "$target"
    stage="$(mktemp -d "$target/.life-partner.XXXXXXXX")"
    ditto -x -k "Life Partner 4.0.0.zip" "$stage"
    test "$(plutil -extract CFBundleIdentifier raw "$stage/$name/Contents/Info.plist")" = local.wkbuddy.mac
    codesign --verify --strict --deep "$stage/$name"
    mv -n "$stage/$name" "$target/"
    rmdir "$stage"
    codesign --verify --strict --deep "$target/$name"
    printf '已安装到 %s\n' "$target/$name"
)
```

仅在上述步骤成功且需要启动时执行 `open "$HOME/Applications/Life Partner.app"`。失败时报告出错的步骤和临时目录，不覆盖已有应用。正式版首次使用会在本机创建数据，即使退出也会保留。

**已有版本**　普通配置不需要重新安装。用户明确要升级时，遵循[升级与回滚说明](Release.md#以后需要正式更新时)。先核实临时任务、备份和原路径。更新脚本只更新它所在目录的应用，在「归档」里直接双击容易产生另一份副本。请勿代替用户强退进程。

## 四、按用途配置

在用户授权范围内操作内置界面。若当前 Codex 会话无法操作本机界面，就给出具体点击路径和成功标志，请用户操作这些界面步骤。4.0 没有用于应用预设的命令行参数，无需改 Swift 源码、偏好文件或数据库。

| 用户的需要 | 建议做法 | 验证 |
| --- | --- | --- |
| 截图、翻译、记水 | 首次选「轻量」。菜单栏点铃铛设置间隔和时段 | 快记能看到喝水、区域截图和划词翻译。在铃铛菜单用「立即提醒一次」试提醒 |
| 查看整机 CPU 和内存压力 | 构建 24 起，在「工具箱 → 模块管理」搜索「Mac 系统状态」并按需开关。无需替换快记卡片 | 打开菜单栏快记，等「采样中」变成百分比，点状态行查看两张趋势图。收起面板即停止采样。[看实图](Manual.md#mac-系统状态) |
| 常用窗口分屏、文件查询和字幕 | 选「办公」。需要保留原布局时只勾选缺少的模块 | 在「工具箱 → 模块管理」搜索「窗口魔法」，从设置试轮盘 |
| 想把五张记录卡放回首页 | 初次可选「生活」。已有配置走「··· → 自定义快记面板」，补回要用的卡片，点「完成」 | 重开菜单核对顺序，无需写入一条真实记录 |
| 只想额外用手机遥控 | 在「模块管理」开启「手机遥控」，按需开启子项 | 先确认工具箱出现入口。只在本人需要且网络可信时开始配对 |

- 菜单栏小青 →「··· → 选择预设与上手练习」可重新进入。「只看练习」保留现有设置。整套切换会改变模块开关，勾选「同时替换快记卡片和顺序」还会改布局。
- 「工具箱」点工具下的快捷键可以改键。4.0 正式版新装默认 ⌃⌥S 区域截图、⌃⌥D 划词翻译、⌃⌥B 剪贴板、⌃⌥P 召唤桌宠。读取界面上的现有绑定，保留用户已改或已清除的键。
- 选区截图可用无敏感内容的窗口验证，按 Esc 取消。翻译可用 `hello` 测试，再按原快捷键关闭。**成功翻译会保存完整原文与译文**。只想看演示可用[练习动图](Review/Practice.gif)。
- 录屏、辅助功能、相机、麦克风等由本人在 macOS 决定。遇到拦截时说明对应功能、所需权限和替代方法，不绕过系统安全设置。现有偏好可能在开启模块时恢复，请先说明涉及监听、自动查询或任务结束的影响。[权限与数据详情](../PRIVACY.md)

## 五、排障与交付

| 现象 | 先查哪里 |
| --- | --- |
| 构建成功却找不到应用 | 确认用了普通构建流程，查末行路径。检查是否误用了 `--ci` 或只运行了 `swift build` |
| 看不到窗口或刚刚关闭窗口 | 应用常驻菜单栏，点小青。确认当前是图形会话，核对打开的是哪个副本 |
| 设置重开后消失、快捷键按了没反应 | 先区分预览和正式版，再查模块开关、依赖、按键冲突和已保存的旧按键 |
| 点小青无法开启离席守护 | 预览版不支持。正式版先在「工具箱 → 模块管理」确认「桌宠与睡眠」和「离席守护」已开启，核对工具箱里当前的恢复快捷键，再右键桌宠选「单击 → 办公 → 离席守护」。保留其他手势。守护时屏幕仍可见，[操作与限制](Manual.md#办公助手)见手册 |
| 划词翻译没取到文本 | 试手动输入、右键「服务 → Life Partner 中英互译」。检查选区访问权限、macOS 15 及以上和中英语言包 |
| 只想学习一个功能 | 在[功能索引](Features.md)搜索名称，沿链接看例子。无需启动手机、摄像头、AI 客户端或修改外部配置 |

交付时简短说明实际完成的步骤、应用路径与版本、当前预设、已验证的动作、待用户决定的权限。没有观察到启动或配置结果时，明确标记为待验证。只提供与问题有关的报错，省略账户、路径中的个人信息、剪贴板和真实记录。
