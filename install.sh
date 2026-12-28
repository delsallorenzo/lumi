#!/bin/sh
# Builds lumi, installs it in ~/.local/bin and starts it at every login.
set -eu
cd "$(dirname "$0")"
[ -x /opt/homebrew/bin/m1ddc ] || { echo "m1ddc is missing: brew install m1ddc"; exit 1; }

bin="$HOME/.local/bin/lumi"
plist="$HOME/Library/LaunchAgents/local.lumi.plist"
mkdir -p "$HOME/.local/bin" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
swiftc -O main.swift -o "$bin.new"
"$bin.new" --test
mv "$bin.new" "$bin"

cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.lumi</string>
  <key>ProgramArguments</key><array><string>$bin</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/lumi.log</string>
</dict></plist>
PLIST

launchctl bootout "gui/$(id -u)/local.lumi" 2>/dev/null || true
sleep 1
launchctl bootstrap "gui/$(id -u)" "$plist"
echo "lumi is installed (the first start can take about 10 seconds). Log: ~/Library/Logs/lumi.log"
