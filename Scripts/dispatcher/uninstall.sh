#!/bin/bash
# 卸载派活 runner 的 LaunchAgent。保留状态、日志和登录 token（在 ~/Library/Application Support/lifeos-dispatch
# 和 ~/Library/Logs/lifeos-dispatch），要彻底清掉自己删这两个目录。
set -uo pipefail
LABEL="com.lifeos.dispatch-runner"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null && echo "已停止 $LABEL" || echo "$LABEL 没在跑"
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist" && echo "已删 ~/Library/LaunchAgents/$LABEL.plist"
echo "（完全磁盘访问权限里的 lifeos-dispatch 可以在系统设置里手动移除）"
