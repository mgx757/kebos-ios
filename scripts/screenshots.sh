#!/bin/bash
# Screenshots of the demo screens in the iOS simulator, in English and Arabic,
# dark and light, into $1. Run after building the app into ./build.
set -euo pipefail
out="${1:?output folder}"
mkdir -p "$out"
app=$(find build/Build/Products -maxdepth 3 -name IShell.app | head -1)
udid=$(xcrun simctl list devices available | grep -m1 "iPhone" | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}')
echo "device $udid, app $app"
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$app"
bundle=com.mgx757.IShell

shot() { # name language locale appearance args...
  local name=$1 lang=$2 locale=$3 look=$4
  shift 4
  xcrun simctl ui "$udid" appearance "$look"
  xcrun simctl launch "$udid" "$bundle" -AppleLanguages "($lang)" -AppleLocale "$locale" "$@" >/dev/null
  sleep 5
  xcrun simctl io "$udid" screenshot "$out/$name.png"
  xcrun simctl terminate "$udid" "$bundle" >/dev/null || true
}

for look in dark light; do
  shot "pair-en-$look" en en_US "$look" -demo-pair
  shot "home-en-$look" en en_US "$look" -demo
  shot "terminal-en-$look" en en_US "$look" -demo -demo-terminal
done
shot pair-ar-dark ar ar_SA dark -demo-pair
shot home-ar-dark ar ar_SA dark -demo
shot terminal-ar-dark ar ar_SA dark -demo -demo-terminal
shot typing-en-dark en en_US dark -demo -demo-terminal -demo-typing
for pane in overview services docker processes logs; do
  shot "monitor-$pane-en-dark" en en_US dark -demo -demo-monitor -demoPane "$pane"
done
shot monitor-overview-ar-dark ar ar_SA dark -demo -demo-monitor -demoPane overview
shot monitor-services-ar-dark ar ar_SA dark -demo -demo-monitor -demoPane services
shot project-en-dark en en_US dark -demo -demoProject web
shot project-ar-dark ar ar_SA dark -demo -demoProject worker
shot approval-en-dark en en_US dark -demo -demo-approval
shot approval-en-light en en_US light -demo -demo-approval
shot approval-ar-dark ar ar_SA dark -demo -demo-approval
for tab in terminals servers activity settings; do
  shot "$tab-en-dark" en en_US dark -demo -demoTab "$tab"
  shot "$tab-ar-dark" ar ar_SA dark -demo -demoTab "$tab"
done
ls -la "$out"
