#!/bin/zsh
# 打包三架构六资产（arm64 / x86_64 / 通用 × DMG + ZIP）并生成 SHA256SUMS 校验清单。
# 用法：./build.sh && ./package.sh
set -euo pipefail

cd "$(dirname "$0")"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
OUT="build/dist"

if [[ ! -d build/TokenTool.app ]]; then
    echo "缺少 build/TokenTool.app，请先执行 ./build.sh" >&2
    exit 1
fi

rm -rf "$OUT"
mkdir -p "$OUT"

package() {
    local app="$1"
    local suffix="$2"
    local base="TokenTool-${VERSION}${suffix}"
    local stage="$OUT/stage${suffix:-universal}"
    # 卷宗与压缩包里一律叫 TokenTool.app：带架构后缀的名字会让用户以为装了第二个应用，
    # 拖进「应用程序」也不会覆盖已有的 TokenTool，更新时找不到正确的那一份。
    rm -rf "$stage"
    mkdir -p "$stage"
    ditto "$app" "$stage/TokenTool.app"
    # 没有这个软链接，DMG 窗口里就没有「拖到 Applications」的目标，只能自己另开 Finder。
    ln -s /Applications "$stage/Applications"
    codesign --verify --deep --strict "$stage/TokenTool.app"
    # 文件系统固定 HFS+：新版 macOS 的 hdiutil 默认建 APFS 镜像，旧版 macOS（尤其 Intel 老机器）
    # 挂载 APFS 镜像有兼容风险；HFS+ 全版本可挂。
    hdiutil create -quiet -volname TokenTool -srcfolder "$stage" -ov -format UDZO -fs HFS+ "$OUT/${base}.dmg"
    # --norsrc 去掉扩展属性转成的 AppleDouble（._*）文件：没有它，第三方解压工具会把这些文件
    # 落进 .app 里，破坏代码签名校验，用户看到「已损坏，无法打开」。
    ditto -c -k --keepParent --norsrc "$stage/TokenTool.app" "$OUT/${base}.zip"
    rm -rf "$stage"
}

package build/TokenTool-arm64.app -arm64
package build/TokenTool-x86_64.app -x86_64
package build/TokenTool.app ""

cd "$OUT"
rm -f SHA256SUMS
shasum -a 256 TokenTool-*.dmg TokenTool-*.zip > SHA256SUMS
chmod 644 SHA256SUMS

echo "打包完成：$OUT"
cat SHA256SUMS
