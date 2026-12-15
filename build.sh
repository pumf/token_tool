#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"

BUILD="build"
mkdir -p "$BUILD"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Info.plist)"
UNIVERSAL_APP="$BUILD/TokenTool.app"
ARM_APP="$BUILD/TokenTool-arm64.app"
INTEL_APP="$BUILD/TokenTool-x86_64.app"

rm -rf "$UNIVERSAL_APP" "$ARM_APP" "$INTEL_APP" \
    "$BUILD/TokenTool-arm64" "$BUILD/TokenTool-x86_64"

for arch in arm64 x86_64; do
    swiftc -O -parse-as-library \
        -target "${arch}-apple-macos12.0" \
        -framework SwiftUI -framework AppKit -framework Combine -framework UserNotifications -framework Carbon \
        Localization.swift Analytics.swift Providers.swift Persistence.swift Diagnostics.swift Models.swift CollectorRunner.swift HotKey.swift UsageStore.swift Views.swift Export.swift Update.swift CLIStatus.swift TokenToolIntents.swift Theme.swift PanelChrome.swift SettingsWindow.swift TokenToolApp.swift \
        -o "$BUILD/TokenTool-${arch}"
done

lipo -create "$BUILD/TokenTool-arm64" "$BUILD/TokenTool-x86_64" \
    -output "$BUILD/TokenTool-universal"

# 桌面小组件扩展（WidgetKit）：通用二进制，嵌进 .app/Contents/PlugIns 后由系统发现。
WIDGET_APPEX="$BUILD/TokenToolWidget.appex"
for arch in arm64 x86_64; do
    swiftc -O -parse-as-library \
        -target "${arch}-apple-macos12.0" \
        -framework WidgetKit -framework SwiftUI \
        Widget/TokenToolWidget.swift \
        -o "$BUILD/TokenToolWidget-${arch}"
done
lipo -create "$BUILD/TokenToolWidget-arm64" "$BUILD/TokenToolWidget-x86_64" \
    -output "$BUILD/TokenToolWidget-universal"
rm -rf "$WIDGET_APPEX"
mkdir -p "$WIDGET_APPEX/Contents/MacOS"
cp "$BUILD/TokenToolWidget-universal" "$WIDGET_APPEX/Contents/MacOS/TokenToolWidget"
cp Widget/Info.plist "$WIDGET_APPEX/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "$WIDGET_APPEX/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER}" "$WIDGET_APPEX/Contents/Info.plist"
codesign --force --sign - "$WIDGET_APPEX" >/dev/null
rm -f "$BUILD"/TokenToolWidget-arm64 "$BUILD"/TokenToolWidget-x86_64 "$BUILD/TokenToolWidget-universal"

assemble_app() {
    local app="$1" binary="$2"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$binary" "$app/Contents/MacOS/TokenTool"
    cp Info.plist "$app/Contents/Info.plist"
    # 「获取信息」文案跟随真实版本号，避免手写的版本说明长期停留在旧版本。
    /usr/libexec/PlistBuddy -c "Set :CFBundleGetInfoString TokenTool ${VERSION} · MIT License" \
        "$app/Contents/Info.plist"
    cp collector.py "$app/Contents/Resources/collector.py"
    cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
    cp LICENSE "$app/Contents/Resources/LICENSE.txt"
    mkdir -p "$app/Contents/Resources/en.lproj" "$app/Contents/Resources/zh_CN.lproj"
    cp en.lproj/Localizable.strings "$app/Contents/Resources/en.lproj/Localizable.strings"
    cp en.lproj/Localizable.strings "$app/Contents/Resources/zh_CN.lproj/Localizable.strings"
    mkdir -p "$app/Contents/PlugIns"
    ditto "$WIDGET_APPEX" "$app/Contents/PlugIns/TokenToolWidget.appex"
    codesign --force --sign - "$app" >/dev/null
}

assemble_app "$UNIVERSAL_APP" "$BUILD/TokenTool-universal"
assemble_app "$ARM_APP" "$BUILD/TokenTool-arm64"
assemble_app "$INTEL_APP" "$BUILD/TokenTool-x86_64"

rm -f "$BUILD/TokenTool-arm64" "$BUILD/TokenTool-x86_64" "$BUILD/TokenTool-universal"

echo "built $UNIVERSAL_APP"
echo "built $ARM_APP"
echo "built $INTEL_APP"
