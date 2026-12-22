#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="FocusGuard"
BUNDLE_ID="com.focusguard.app"
APP_VERSION="${APP_VERSION:-1.0.0}"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  echo "==> Building $APP_NAME (release, universal arm64 + x86_64)..."
  # shellcheck disable=SC2086
  swift build -c release --arch arm64 --product "$APP_NAME" ${SWIFT_BUILD_FLAGS:-}
  # shellcheck disable=SC2086
  swift build -c release --arch x86_64 --product "$APP_NAME" ${SWIFT_BUILD_FLAGS:-}
  # shellcheck disable=SC2086
  ARM_BIN="$(swift build -c release --arch arm64 ${SWIFT_BUILD_FLAGS:-} --show-bin-path)/$APP_NAME"
  # shellcheck disable=SC2086
  X86_BIN="$(swift build -c release --arch x86_64 ${SWIFT_BUILD_FLAGS:-} --show-bin-path)/$APP_NAME"
  lipo -create "$ARM_BIN" "$X86_BIN" -output "$MACOS_DIR/$APP_NAME"
else
  echo "==> Building $APP_NAME (release)..."
  # shellcheck disable=SC2086
  swift build -c release --product "$APP_NAME" ${SWIFT_BUILD_FLAGS:-}
  # shellcheck disable=SC2086
  BIN_DIR="$(swift build -c release ${SWIFT_BUILD_FLAGS:-} --show-bin-path)"
  BIN_PATH="$BIN_DIR/$APP_NAME"
  if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: Binary not found at $BIN_PATH" >&2
    exit 1
  fi
  cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
fi
chmod +x "$MACOS_DIR/$APP_NAME"

# Generate a crisp Retina AppIcon.icns directly using CoreGraphics + Apple ICNS PNG chunks
swift - "$RESOURCES_DIR/AppIcon.icns" <<'SWIFT'
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outputPath = CommandLine.arguments[1]
let cs = CGColorSpaceCreateDeviceRGB()

func renderPNG(px: Int) -> Data {
    guard let ctx = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return Data() }

    let f = CGFloat(px)
    let inset = f * 0.06
    let rect = CGRect(x: inset, y: inset, width: f - inset * 2, height: f - inset * 2)
    let radius = f * 0.22
    let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()
    let colors = [
        CGColor(colorSpace: cs, components: [0.10, 0.72, 0.50, 1.0])!,
        CGColor(colorSpace: cs, components: [0.09, 0.40, 0.80, 1.0])!
    ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: f), end: CGPoint(x: f, y: 0), options: [])
    }
    ctx.restoreGState()

    let cx = f / 2.0
    let cy = f / 2.0
    for (ratio, alpha) in [(CGFloat(0.34), CGFloat(0.28)), (CGFloat(0.22), CGFloat(0.62))] {
        let r = f * ratio
        ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1, 1, 1, alpha])!)
        ctx.setLineWidth(max(1.5, f * 0.045))
        ctx.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }
    let dotR = f * 0.10
    ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 1, 1, 0.96])!)
    ctx.fillEllipse(in: CGRect(x: cx - dotR, y: cy - dotR, width: dotR * 2, height: dotR * 2))

    guard let img = ctx.makeImage() else { return Data() }
    let mutableData = NSMutableData()
    if let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) {
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
    }
    return mutableData as Data
}

let chunks: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
    ("ic11", 32),
    ("ic12", 64),
    ("ic13", 256),
    ("ic14", 512)
]

var body = Data()
var renderedCache: [Int: Data] = [:]
for (tag, px) in chunks {
    let png = renderedCache[px] ?? renderPNG(px: px)
    renderedCache[px] = png
    body.append(contentsOf: tag.utf8)
    var chunkLen = UInt32(8 + png.count).bigEndian
    withUnsafeBytes(of: &chunkLen) { body.append(contentsOf: $0) }
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
withUnsafeBytes(of: &totalLen) { icns.append(contentsOf: $0) }
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outputPath))
SWIFT

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>FocusGuard 需要读取你当前浏览器标签页的网址和标题，以判断当前是否在分心摸鱼，所有数据仅保存在本地。</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Done! App bundle created at:"
echo "    $APP_BUNDLE"
echo ""
echo "运行方式：open \"$APP_BUNDLE\""
echo "安装到应用程序目录：cp -R \"$APP_BUNDLE\" /Applications/"
