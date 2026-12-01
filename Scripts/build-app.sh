#!/bin/bash
# 构建 .build/四象限.app。
#
# 桌面小组件需要两样东西：Xcode，和钥匙串里一张有效的「Apple Development」证书（系统要求小组件带
# 团队签名，临时签名的会被直接丢弃）。任何一样缺了就只构建 app 本体（临时签名），功能照常、没有小组件。
# 强制不带小组件：WIDGET=0 Scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
APP=".build/四象限.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/QuadrantApp "$APP/Contents/MacOS/QuadrantApp"
cp Info.plist "$APP/Contents/Info.plist"
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

XCODE="${XCODE_APP:-/Applications/Xcode.app}/Contents/Developer"
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | sed -nE 's/^ *[0-9]+\) ([0-9A-F]{40}) "Apple Development: .*/\1/p' | head -1)"

if [ "${WIDGET:-1}" = "1" ] && [ -x "$XCODE/usr/bin/xcodebuild" ] && [ -n "$IDENTITY" ]; then
    TEAM="$(security find-certificate -a -Z -p -c "Apple Development" \
        | awk -v id="$IDENTITY" '/^SHA-1 hash:/{on=($3==id)} on&&/BEGIN CERT/{p=1} p{print} /END CERT/{p=0}' \
        | openssl x509 -noout -subject | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p')"
    echo "构建桌面小组件（团队 ${TEAM}）……"
    LOG=".build/widget-build.log"
    if ! DEVELOPER_DIR="$XCODE" "$XCODE/usr/bin/xcodebuild" \
        -project Widget/QuadrantWidget.xcodeproj -target QuadrantWidget -configuration Release \
        SYMROOT="$PWD/.build/widget" OBJROOT="$PWD/.build/widget/obj" ARCHS="$(uname -m)" \
        CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM" PROVISIONING_PROFILE_SPECIFIER= \
        build > "$LOG" 2>&1; then
        grep -E "error:" "$LOG" >&2 || tail -20 "$LOG" >&2
        echo "小组件构建失败，完整日志：$LOG" >&2
        exit 1
    fi
    mkdir -p "$APP/Contents/PlugIns"
    # 扩展已由 xcodebuild 连同它自己的沙盒权限签好；拷进去后只签外层，不能用 --deep（会抹掉扩展的权限）
    ditto ".build/widget/Release/QuadrantWidget.appex" "$APP/Contents/PlugIns/QuadrantWidget.appex"
    codesign --force --sign "$IDENTITY" "$APP"
    # 构建目录里的扩展留着会被系统当成另一份小组件登记
    rm -rf ".build/widget/Release"
else
    echo "没有 Xcode 或 Apple Development 证书：不含桌面小组件。"
    codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "已生成 $APP"
