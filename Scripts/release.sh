#!/bin/bash
# Produce a local, isolated review build from exactly the allowlisted source archive.
# No Git operations, Apple service requests, credential lookup or app replacement.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 || ( $# == 1 && "$1" == --ci ) ]] || { echo 'usage: ./Scripts/release.sh [--ci]' >&2; exit 2; }
mode="${1:-review}"
unset LIFEPARTNER_SIGN_IDENTITY LIFEPARTNER_OUTPUT LP_TEST_QUOTA_LIVE LP_WELCOME LP_CATALOG
unset LIFEPARTNER_GUARD_EDITOR LIFEPARTNER_CHECK_GUARD LIFEPARTNER_FOCUS_ONLY LIFEPARTNER_SMOKE_DIR
unset LP_COMPANION LP_FAST LP_RECORD_GUIDE LP_TOOLS32 LP_EDITION LP_PARTNER LP_JOURNAL LP_PHONE LP_STUDIO LP_WORKBENCH
unset LIFEPARTNER_LIVE_ONLY LP_CAPTION LP_PINS LP_MOTION
root="$PWD"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info.plist)"
mkdir -p .build
stage="$(mktemp -d "$root/.build/LifePartnerRelease.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
archive="Life Partner $version Source.zip"
src="$stage/Life Partner $version Source"
out="$stage/binaries"
result="$stage/review"
shelf="$result/归档"
/usr/bin/python3 Scripts/source.py --zip "$stage/$archive"
ditto -x -k "$stage/$archive" "$stage"
export LIFEPARTNER_OUTPUT="$out"
(
    cd "$src"
    # A second scan checks that extraction retained scripts, licenses, media and links.
    /usr/bin/python3 Scripts/source.py
    for file in Scripts/*.sh Scripts/update.command.in; do bash -n "$file"; done
    swift test
    ./Scripts/build.sh
    ./Scripts/preview.sh
    ./Scripts/package.sh
    if [[ "$mode" == --ci ]]; then
        ./Scripts/check-release.sh
    else
        ./Scripts/widget-check.sh
        ./Scripts/check-release.sh --launch-preview
        ./Scripts/check-welcome.sh
    fi
)
if [[ "$mode" == --ci ]]; then
    echo 'PASS isolated build. No upload step.'
    exit 0
fi
# Publish only into a new directory in this local checkout, never a live app folder.
mkdir -p "$shelf" "$root/dist"
mv "$out/Life Partner 预览.app" "$result/"
mv "$out/"*.zip "$out/"*.zip.sha256 "$out/"*.command "$stage/$archive" "$shelf/"
cp "$src"/{LICENSE,PRIVACY.md,PRIVACY.en.md} "$shelf/"
cp "$src"/Docs/Review/Practice.gif "$result/上手演示.gif"
cat > "$result/先读我.txt" <<END
Life Partner ${version}（构建 ${build}）  ·  本地评审

双击「Life Partner 预览」即可试用。左侧有小青和示例文件。
可先选「办公 → 试试小青」，依次体验长按、拖放和双击。
选「直接使用」可打开快记，点卡片下方的「CPU 负载 / 内存压力」看整机趋势。
收起面板即停止采样。在「工具箱 → 模块管理」中搜索「Mac 系统状态」可关闭这行。

打开菜单栏小青的「··· → 5.0 新功能」，可逐项启用 14 个工具。
在模块管理里点工具名称旁的问号，即可离线查看用法。
可以先试「桌宠串门 → 本机演练」或「分享配置 → 试用示例」。苹果系统权限按需由本人决定。
预览不会与同伴联网或控制播放器。更多用法请读源码包内的 Docs/Tools-5.0.md。

预览的账本和设置随退出清空。练习不会读取真实文件或截取桌面。
预览不注册全局快捷键，也不连接正式应用的小组件、登录项或开发工具。
如果主动运行练习以外的工具，仍可能请求系统权限、写入剪贴板或保存文件。
点菜单栏小青的「···」，确认顶端写着「5.0 临时预览」，再退出。

「归档」包含本机架构的临时签名应用包、源码和校验文件。
请先保留原版。试用期间不用执行更新脚本。应用未经 Apple 公证。
个人非商业自用免费。商用、组织部署或另行分发需先取得书面许可。
完整条款和例外见「归档/LICENSE」。推荐给朋友请分享官方仓库链接。
https://github.com/Skyoyococo/life-partner-macos
END
(
    cd "$shelf"
    shasum -a 256 ./*.zip ./*.sha256 ./*.command LICENSE PRIVACY*.md > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)
dest="$root/dist/$version"
if [[ -e "$dest" || -L "$dest" ]]; then dest="$root/dist/$version-review-$(date +%Y%m%d-%H%M%S)-$$"; fi
[[ ! -e "$dest" && ! -L "$dest" ]]
mv "$result" "$dest"
echo "PASS local review: $dest/Life Partner 预览.app"
