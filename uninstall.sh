#!/bin/sh
# Stops lumi (which gives the brightness keys back to macOS) and removes it.
launchctl bootout "gui/$(id -u)/local.lumi" 2>/dev/null
rm -f "$HOME/.local/bin/lumi" "$HOME/Library/LaunchAgents/local.lumi.plist" "$HOME/Library/Logs/lumi.log"
echo "lumi is removed"
