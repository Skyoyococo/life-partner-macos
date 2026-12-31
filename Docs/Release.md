# 4.3 本地构建与交付

[回到首页](../README.md) · [隐私说明](../PRIVACY.md) · [4.0 验证基线](QA-4.0.md)

让本机 Codex 帮你试用、正式新装或配置时，从[配置指南](Codex.md)开始。下面记录打包和维护流程。

本仓库提供可在个人 Mac 上构建的源码。构建产生的安装包、更新脚本和角色包可供本人非商业自用。另行分发，包括免费转发安装包，需先取得书面许可。具体范围和例外见[个人非商业使用许可](../LICENSE)。

## Local review build

On a Mac with the Apple toolchain and SDK installed, run `./Scripts/release.sh` from the project directory. A fresh build of the curated source set produces an isolated preview and a separate archive under `dist/`. Open `Life Partner 预览.app` for the temporary session. The regular installer is for a later local upgrade. The script does not upload, sign into a service, notarize, install the app into a live folder or terminate an existing session.

## 一次生成本地成品

部署目标为 macOS 14。使用与本地验证相同或兼容的工具链，测试机为 Apple Silicon、Swift 6.4.2、macOS 27.2.1。需要 Apple 命令行开发工具或 Xcode、macOS SDK、系统 Python 3 和可用的图形登录会话。程序按当前 Mac 架构构建，此次只验证 arm64。更早系统和 Intel Mac 需要另行验证。构建主程序不要求 Node、外部 Swift 包或 AI 密钥。

```sh
swift --version
./Scripts/release.sh
```

1. 检查应用与扩展的标识、版本、相对链接、文件类型、私有目录痕迹和常见密钥格式。只选择受控的 Swift 源码、测试、脚本、资源、许可和文档。素材按文档引用收集。草稿、旧安装包、本机数据库、备份、调试缓存和 Git 元数据不会打入源码包。
2. 使用固定时间与文件权限生成 ZIP，在新的临时目录解包并再次校验。所有编译均在解包后的目录进行，避免误依赖开发目录。相同文件与工具环境下源码包应可复现。应用签名、压缩包时间等会随构建变化。
3. 跑 Swift 测试，在临时路径生成主程序、事件辅助程序和小组件。用同一主程序创建独立预览。校验本机临时签名、资源、版本、安装包摘要和事件辅助程序。
4. 仅在临时目录测试首次安装、重复安装和备份。模拟损坏的安装包、同名的其他应用、构建号更高的旧目标，逐项检查更新器能否拒绝覆盖。验证预览启动、模块及练习操作，绘制小组件样例。测试会短暂打开自己的界面。不会退出旧应用。
5. 成功后生成 `dist/4.3.0/`。同名目录存在时会另外选择带时间的目录，具体路径以最后一行输出为准。

| 位置 | 用途 |
| --- | --- |
| `Life Partner 预览.app` | 拥有独立标识 `local.wkbuddy.preview43` 的临时评审应用，可和原版并存。 |
| `先读我.txt`、`上手演示.gif` | 使用说明和真实练习界面录制，离线查看。 |
| `归档/Life Partner 4.3.0 Source.zip` | 本次验证用的源码、素材、测试及文档快照。 |
| `归档/Life Partner 4.3.0.zip` | 沿用 `local.wkbuddy.mac` 的正式应用构建，带扩展和辅助程序。尚未公证。 |
| `归档/更新到 Life Partner 4.3.0.command` | 仅供以后主动更新使用，替换脚本所在目录内的正式应用。评审时无需运行。 |
| `归档/SHA256SUMS` | 源码、安装包、角色包、更新脚本、许可与隐私文件的本地校验值。 |

在「归档」中运行 `shasum -a 256 -c SHA256SUMS` 检查文件一致性。单独校验应用压缩包可执行 `"./更新到 Life Partner 4.3.0.command" --verify`。这些校验不能为来源不明的下载提供发行者身份保证。

## 4.3 兼容性

沿用正式应用的包标识、账本和快捷键。已有配置升级时 本次新增的模块默认关闭。首次点击「4.3 新功能」只是筛选，不会启用工具。预览版使用独立标识，不会接管全局快捷键。跨版本回滚应保留升级前的支持目录和偏好备份，旧版本无法完整编辑新类型的经验条目。

## 分项验证

```sh
/usr/bin/python3 Scripts/source.py
swift test
./Scripts/check-welcome.sh
LP_RECORD_GUIDE=1 ./Scripts/check-welcome.sh
LP_OFFSCREEN=1 ./Scripts/check-tools.sh
LP_OFFSCREEN=1 ./Scripts/smoke.sh
./Scripts/measure.sh idle pet light office life full guide switches modules petWheel loop
./Scripts/measure.sh idle macStatusOff macStatus
./Scripts/measure.sh companion guideExport
```

- `companion` 依次打开 11 个新面板，交替执行关窗和直接停用，检查 110 次对象释放。`guideExport` 使用 24 张合成界面图运行教程导出，检查第 25 步限制、PDF 和关闭后的回收。两个场景都不要求相机或录屏。
- `macStatusOff` 和 `macStatus` 在相同快记布局下分别关闭和开启系统状态，测试开关 12 次、详情刷新和视图释放。`./Scripts/check-welcome.sh` 会额外检查状态栏入口、返回、编辑暂停和模块停用。
- 单独验证满一分钟后的状态曲线时，可在本地运行下面的命令。调试程序使用内存账本，用自己的弹窗显示当前机器的汇总指标，约 65 秒后验证旧样本已经移出，并在指定目录输出两张图。每次需要分享图片时，请先核对图中显示的日期、内存容量和系统负载。

```sh
swift build
mkdir -p .build/mac-status
LIFEPARTNER_SMOKE_DIR="$PWD/.build/mac-status" LP_WELCOME=macStatus "$(swift build --show-bin-path)/LifePartner"
```

- 练习录制使用实际视图和测试手势。指针根据测试事件坐标绘制。图像写入 `.build/welcome/`，不会截取真实桌面。审核后再更新 `Docs/Review/` 下对应的文件。
- 扩展回归测试使用图形会话、本机回环 WebKit 以及临时文件。`LP_OFFSCREEN=1` 使用内存画面，避免依赖其他窗口和录屏权限。跨进程辅助功能测试以测试进程为对象。实机授权与手机网络需另验。
- 性能脚本用优化编译和独立程序运行，记录主进程物理占用、空闲 CPU 和资源释放。不要把测量程序作为安装包交付。让性能脚本与正式打包分开运行。
- 角色资源与手机脚本已随源码提供。`Scripts/make-little-qing.cjs` 和 `Scripts/phone-cipher.sh` 仅在维护素材或依赖时使用，重建工具可能需要 npm 下载。日常打包无需执行。

要单独检查某次构建，可把所有脚本指向同一临时位置。

```sh
export LIFEPARTNER_OUTPUT="$PWD/.build/local-candidate"
./Scripts/build.sh
./Scripts/preview.sh
./Scripts/package.sh
./Scripts/check-release.sh --launch-preview
./Scripts/widget-check.sh
```

## 以后需要正式更新时

等确认版本后，先保存所有未导出的贴图、背包及临时任务，从原版菜单退出并备份整个应用支持目录。只在你控制的可写目录里操作。把安装包、同名 `.sha256` 文件及对应的 `.command` 放到旧版 `Life Partner.app` 所在目录。脚本会先检查，备份应用，再安装并启动。`--install-only` 可只安装不启动。它不会强制终止进程，不会跨目录查找旧版。将脚本留在「归档」中执行会在归档目录安装另一份应用。

回滚前应退出新版本，单独保留当前数据和应用，解压相应旧应用备份。更新脚本的备份只含应用。需要恢复旧数据时另用升级前的数据备份，避免覆盖升级后产生的记录。登录项、辅助功能、录屏等授权由系统管理，版本或签名变化可能需要复查。

## 签名与手动验证工作流

默认只做本机临时签名。`release.sh` 主动清除自定义签名环境变量，不向 Apple 提交任何内容。本次没有经过 Developer ID 公证。在其他 Mac 上，系统可能拒绝打开，WidgetKit 也可能不加载扩展。不要关闭系统安全保护。

如需对外分发应用安装包，应先取得相应授权、核实素材与第三方声明，检查扩展的沙盒和文件权限、开发者证书与分发配置。仅单独执行 `build.sh` 且显式设置 `LIFEPARTNER_SIGN_IDENTITY` 时，脚本才尝试使用指定身份、强化运行时和安全时间戳。时间戳请求可能联网。公开发行还需单独完成 [Apple 的签名与公证步骤](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) 与独立设备验证。

仓库提供[手动验证配置](../.github/workflows/verify.yml)，配置仅使用 [workflow_dispatch](https://docs.github.com/en/actions/using-workflows/manually-running-a-workflow)，读取权限，使用[官方运行环境列表](https://github.com/actions/runner-images)中的 `xcode-27` 标签和 [checkout](https://github.com/actions/checkout)。不会由 push 或定时任务触发，没有上传产物、打标签或发布步骤。`./Scripts/release.sh --ci` 可在本地复核对应路径，它跳过需要桌面会话的预览启动、练习和小组件渲染。尚未在托管环境执行。
