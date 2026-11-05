#!/bin/bash
# 把「四象限」安装进 /Applications，这样能被 Spotlight / 启动台搜到，
# 不用每次都靠命令行手动启动 .build 里的构建产物。
#
# 用法：Scripts/install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="四象限.app"
SRC_APP=".build/${APP_NAME}"
DEST_APP="/Applications/${APP_NAME}"
BUNDLE_ID="com.tsc.menubar-quadrant"
EXEC_PATH="${DEST_APP}/Contents/MacOS/QuadrantApp"

echo "== 第 1 步：构建最新版本 =="
./Scripts/build-app.sh

if [ ! -d "$SRC_APP" ]; then
    echo "错误：构建产物 $SRC_APP 不存在，安装中止。" >&2
    exit 1
fi

echo ""
echo "== 第 2 步：处理 /Applications 里的旧版本 =="
if [ -d "$DEST_APP" ]; then
    if pgrep -f "$EXEC_PATH" > /dev/null 2>&1; then
        echo "检测到旧版本正在运行，先优雅退出它……"
        osascript -e "tell application id \"${BUNDLE_ID}\" to quit" > /dev/null 2>&1 || true

        # 最多等 5 秒，让它自己退出，避免拷贝到一半文件被占用
        for _ in $(seq 1 25); do
            if ! pgrep -f "$EXEC_PATH" > /dev/null 2>&1; then
                break
            fi
            sleep 0.2
        done

        if pgrep -f "$EXEC_PATH" > /dev/null 2>&1; then
            echo "优雅退出超时，强制结束旧进程……"
            pkill -f "$EXEC_PATH" || true
            sleep 0.5
        fi
        echo "旧版本已退出。"
    else
        echo "旧版本已存在，但当前没有在运行，直接覆盖。"
    fi

    echo "移除旧版本：$DEST_APP"
    rm -rf "$DEST_APP"
else
    echo "/Applications 下还没有安装过，直接安装。"
fi

echo ""
echo "== 第 3 步：拷贝到 /Applications =="
ditto "$SRC_APP" "$DEST_APP"
echo "已拷贝到：$DEST_APP"

echo ""
echo "== 第 4 步：重新签名 =="
# 拷贝/覆盖后签名可能失效（路径变了、资源分支被 ditto 重写），这里强制重签一次。
codesign --force --sign - "$DEST_APP"
echo "签名完成。"

echo ""
echo "== 安装完成 =="
echo "「四象限」已安装到：$DEST_APP"
echo ""
echo "打开方式（任选一种）："
echo "  1. Spotlight（⌘ + 空格）搜索「四象限」，回车打开；"
echo "  2. 启动台（Launchpad）里找到「四象限」图标点开；"
echo "  3. 终端里执行：open -a 四象限"
echo ""
echo "首次打开如果被 Gatekeeper 拦下（提示无法验证开发者），"
echo "在「访达」里右键点图标选「打开」确认一次即可，以后正常双击打开。"
