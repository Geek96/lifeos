#!/bin/bash
# 装派活 runner 的 LaunchAgent。用法：./install.sh [--no-load]
#   --no-load  只准备文件（编译启动器、复制 runner、生成 plist），不装进 launchd
# 会做：
#   1. 编译启动器到 ~/Library/Application Support/lifeos-dispatch/bin/lifeos-dispatch
#   2. 复制 runner.py 到同一个目录（launchd 不依赖仓库 / worktree 的路径；更新 runner 后重跑本脚本）
#   3. 生成 ~/Library/LaunchAgents/com.lifeos.dispatch-runner.plist 并 bootstrap
# 装完还要给启动器“完全磁盘访问权限”，见 README。
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Library/Application Support/lifeos-dispatch"
VAULT="${LIFEOS_VAULT:-$HOME/Desktop/SharedDocs/Obsidian/LifeOS}"
LABEL="com.lifeos.dispatch-runner"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

mkdir -p "$APP/bin" "$HOME/Library/Logs/lifeos-dispatch"
cc -O2 -o "$APP/bin/lifeos-dispatch" "$HERE/launcher.c"
codesign -s - -f "$APP/bin/lifeos-dispatch" 2>/dev/null || true
cp "$HERE/runner.py" "$APP/runner.py"
sed -e "s#__APP__#$APP#g" -e "s#__HOME__#$HOME#g" -e "s#__VAULT__#$VAULT#g" \
    "$HERE/com.lifeos.dispatch-runner.plist.template" > "$APP/$LABEL.plist"
plutil -lint "$APP/$LABEL.plist" >/dev/null

echo "启动器：$APP/bin/lifeos-dispatch"
echo "runner：$APP/runner.py"
if [ "${1:-}" = "--no-load" ]; then
  echo "（--no-load：没有装进 launchd；plist 在 $APP/$LABEL.plist）"
  exit 0
fi
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
cp "$APP/$LABEL.plist" "$PLIST"
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "已装：$PLIST"
echo "下一步：系统设置 → 隐私与安全性 → 完全磁盘访问权限 → + → 选 $APP/bin/lifeos-dispatch（Finder 里 Cmd+Shift+G 粘贴路径）"
echo "然后跑 ./tcc-check.sh 确认后台能读写派活目录。"
