#!/bin/bash
# chartsnip 統一入口：build | test | install | uninstall
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")"
T="arm64-apple-macos14.0"
APP=build/ChartSnip.app
DEST="/Applications/ChartSnip.app"
OLD="$HOME/Applications/ChartSnip.app"      # 0.2.0 以前裝在這裡

case "${1:-}" in
build)
  mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
  swiftc -target $T -O src/*.swift -o $APP/Contents/MacOS/ChartSnip
  cp deploy/Info.plist $APP/Contents/; cp deploy/AppIcon.icns $APP/Contents/Resources/
  codesign --force -s - --options runtime --entitlements deploy/entitlements.plist $APP
  codesign --verify --strict $APP && echo "編譯完成" ;;
test)
  mkdir -p build/ui
  swiftc src/Core.swift tests/main.swift -o build/tests &
  A=$!
  swiftc -parse-as-library -target $T src/{Core,Document,Render,Reader,Canvas,Editor,Pin,Capture}.swift tests/ui.swift -o build/uitest &
  B=$!
  wait $A; wait $B
  build/tests; build/uitest tests/chart.png build/ui ${2:-} ;;
install)
  [ -d $APP ] || { echo "請先執行：./run.sh build"; exit 1; }
  pkill -x ChartSnip 2>/dev/null && sleep 1 || true
  rm -rf "$DEST" "$OLD"; cp -R $APP "$DEST"
  open "$DEST" && echo "已安裝到「應用程式」並啟動，看右上角的裁切圖示" ;;
uninstall)
  pkill -x ChartSnip 2>/dev/null || true
  rm -rf "$DEST" "$OLD"
  echo "已移除程式。截圖紀錄還在 ~/Library/Containers/dev.leilab.chartsnip，不需要可自行刪除" ;;
*) echo "用法：$0 build|test|install|uninstall"; exit 64 ;;
esac
