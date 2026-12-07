#!/bin/bash
# 实测 launchd 后台能不能读写派活目录（TCC）。
# 临时装一个只跑一次的 LaunchAgent：用启动器跑 `runner.py --check`，读结果，然后卸掉。
# 不会开工、不会调 claude 干活（--check 只查版本和登录态）。
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Library/Application Support/lifeos-dispatch"
LABEL="com.lifeos.dispatch-tcccheck"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
OUT="$APP/tcc-check.out"
mkdir -p "$APP/bin"
[ -x "$APP/bin/lifeos-dispatch" ] || cc -O2 -o "$APP/bin/lifeos-dispatch" "$HERE/launcher.c"
[ -f "$APP/runner.py" ] || cp "$HERE/runner.py" "$APP/runner.py"
rm -f "$OUT"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array>
<string>$APP/bin/lifeos-dispatch</string><string>/usr/bin/python3</string><string>-u</string><string>$APP/runner.py</string><string>--check</string>
</array>
<key>RunAtLoad</key><true/>
<key>StandardOutPath</key><string>$OUT</string>
<key>StandardErrorPath</key><string>$OUT</string>
</dict></plist>
PL
launchctl bootstrap "gui/$(id -u)" "$PLIST"
for i in $(seq 1 90); do
  sleep 1
  grep -q "推送：" "$OUT" 2>/dev/null && break
  grep -q "Error\|Traceback" "$OUT" 2>/dev/null && break
done
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
rm -f "$PLIST"
echo "==== launchd 下 runner.py --check 的输出 ===="
cat "$OUT" 2>/dev/null || echo "（没有输出）"
if grep -q "报告目录可写：是" "$OUT" 2>/dev/null; then
  echo "==== 结论：后台能读写派活目录 ===="
elif ! grep -q "派活目录" "$OUT" 2>/dev/null; then
  echo "==== 结论：卡在读派活目录上（多半是 macOS 弹了“lifeos-dispatch 想访问桌面文件夹”的授权框在等人点）。"
  echo "     在 Mac mini 屏幕上点“允许”，或者去 系统设置 → 隐私与安全性 → 完全磁盘访问权限 加上 $APP/bin/lifeos-dispatch，然后再跑一次本脚本 ===="
else
  echo "==== 结论：后台读写派活目录失败，多半是没给 $APP/bin/lifeos-dispatch 完全磁盘访问权限 ===="
fi
