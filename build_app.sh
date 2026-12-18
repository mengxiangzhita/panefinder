#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"
echo "Building PaneFinder v0.5.0 (release)..."
swift build -c release

APP_DIR="build/PaneFinder.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp ".build/release/PaneFinder" "$APP_DIR/Contents/MacOS/PaneFinder"

# Generate a crisp native macOS AppIcon.icns using Swift + AppKit + iconutil
ICONSET_DIR="build/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

cat > build/gen_icon.swift << 'SWIFT_EOF'
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments[1]
let sizes: [(String, CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func makeFolderBackPath(in rect: CGRect, radius: CGFloat) -> CGPath {
    let tabWidth = rect.width * 0.40
    let tabHeight = rect.height * 0.14
    let slope = rect.width * 0.06
    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY
    let bodyTop = maxY - tabHeight

    let p = CGMutablePath()
    p.move(to: CGPoint(x: minX + radius, y: minY))
    p.addLine(to: CGPoint(x: maxX - radius, y: minY))
    p.addQuadCurve(to: CGPoint(x: maxX, y: minY + radius), control: CGPoint(x: maxX, y: minY))
    p.addLine(to: CGPoint(x: maxX, y: bodyTop - radius))
    p.addQuadCurve(to: CGPoint(x: maxX - radius, y: bodyTop), control: CGPoint(x: maxX, y: bodyTop))
    p.addLine(to: CGPoint(x: minX + tabWidth + slope, y: bodyTop))
    p.addCurve(
        to: CGPoint(x: minX + tabWidth - slope * 0.35, y: maxY),
        control1: CGPoint(x: minX + tabWidth + slope * 0.3, y: bodyTop),
        control2: CGPoint(x: minX + tabWidth + slope * 0.15, y: maxY)
    )
    p.addLine(to: CGPoint(x: minX + radius, y: maxY))
    p.addQuadCurve(to: CGPoint(x: minX, y: maxY - radius), control: CGPoint(x: minX, y: maxY))
    p.addLine(to: CGPoint(x: minX, y: minY + radius))
    p.addQuadCurve(to: CGPoint(x: minX + radius, y: minY), control: CGPoint(x: minX, y: minY))
    p.closeSubpath()
    return p
}

func drawIcon(size s: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(s),
        pixelsHigh: Int(s),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return rep }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let cs = CGColorSpaceCreateDeviceRGB()

    // Apple HIG macOS icon grid: ~824x824 body inside 1024x1024 canvas
    let pad = s * 0.097
    let card = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let cardRadius = card.width * 0.225
    let cardPath = roundedRectPath(card, radius: cardRadius)

    // 1. Soft Dock drop shadow under the squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.016),
        blur: s * 0.032,
        color: CGColor(colorSpace: cs, components: [0.02, 0.08, 0.22, 0.34])!
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.07, 0.31, 0.78, 1.0])!)
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clipped squircle rich cobalt-to-midnight sapphire surface
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let bgColors = [
        CGColor(colorSpace: cs, components: [0.22, 0.62, 1.00, 1.0])!,
        CGColor(colorSpace: cs, components: [0.11, 0.43, 0.92, 1.0])!,
        CGColor(colorSpace: cs, components: [0.05, 0.23, 0.64, 1.0])!
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: card.minX + card.width * 0.15, y: card.maxY),
            end: CGPoint(x: card.maxX - card.width * 0.1, y: card.minY),
            options: []
        )
    }

    // Subtle top-left studio light bloom
    let bloomColors = [
        CGColor(colorSpace: cs, components: [0.55, 0.85, 1.0, 0.42])!,
        CGColor(colorSpace: cs, components: [0.30, 0.70, 1.0, 0.0])!
    ] as CFArray
    if let bloom = CGGradient(colorsSpace: cs, colors: bloomColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            bloom,
            startCenter: CGPoint(x: card.minX + card.width * 0.26, y: card.maxY - card.height * 0.12),
            startRadius: 0,
            endCenter: CGPoint(x: card.minX + card.width * 0.26, y: card.maxY - card.height * 0.12),
            endRadius: card.width * 0.78,
            options: []
        )
    }

    // Subtle bottom-right deep indigo vignette for depth
    let shadeColors = [
        CGColor(colorSpace: cs, components: [0.02, 0.09, 0.34, 0.36])!,
        CGColor(colorSpace: cs, components: [0.02, 0.09, 0.34, 0.0])!
    ] as CFArray
    if let shade = CGGradient(colorsSpace: cs, colors: shadeColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            shade,
            startCenter: CGPoint(x: card.maxX, y: card.minY),
            startRadius: 0,
            endCenter: CGPoint(x: card.maxX, y: card.minY),
            endRadius: card.width * 0.65,
            options: []
        )
    }

    // 3. Dimensional frosted macOS folder silhouette (back plate)
    let folderW = card.width * 0.74
    let folderH = card.height * 0.62
    let folderRect = CGRect(
        x: card.midX - folderW / 2,
        y: card.midY - folderH / 2 - card.height * 0.01,
        width: folderW,
        height: folderH
    )
    let folderRadius = card.width * 0.075
    let folderBackPath = makeFolderBackPath(in: folderRect, radius: folderRadius)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.045,
        color: CGColor(colorSpace: cs, components: [0.01, 0.07, 0.24, 0.45])!
    )
    ctx.addPath(folderBackPath)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.58, 0.84, 1.0, 0.92])!)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(folderBackPath)
    ctx.clip()
    let tabColors = [
        CGColor(colorSpace: cs, components: [0.74, 0.92, 1.0, 0.98])!,
        CGColor(colorSpace: cs, components: [0.42, 0.74, 0.99, 0.94])!
    ] as CFArray
    if let tabGrad = CGGradient(colorsSpace: cs, colors: tabColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            tabGrad,
            start: CGPoint(x: folderRect.midX, y: folderRect.maxY),
            end: CGPoint(x: folderRect.midX, y: folderRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // 4. Front frosted-glass multi-pane body inside the folder
    let bodyTopOffset = folderRect.height * 0.145
    let bodyRect = CGRect(
        x: folderRect.minX,
        y: folderRect.minY,
        width: folderRect.width,
        height: folderRect.height - bodyTopOffset
    )
    let bodyPath = roundedRectPath(bodyRect, radius: folderRadius)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.012),
        blur: s * 0.028,
        color: CGColor(colorSpace: cs, components: [0.02, 0.11, 0.35, 0.32])!
    )
    ctx.addPath(bodyPath)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.95, 0.98, 1.0, 0.95])!)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    let bodyColors = [
        CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.98])!,
        CGColor(colorSpace: cs, components: [0.89, 0.95, 1.0, 0.96])!,
        CGColor(colorSpace: cs, components: [0.80, 0.90, 1.0, 0.95])!
    ] as CFArray
    if let bodyGrad = CGGradient(colorsSpace: cs, colors: bodyColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bodyGrad,
            start: CGPoint(x: bodyRect.midX, y: bodyRect.maxY),
            end: CGPoint(x: bodyRect.midX, y: bodyRect.minY),
            options: []
        )
    }

    // 5. Crisp multi-pane tiles carved inside the frosted folder body
    let inset = bodyRect.width * 0.068
    let gap = bodyRect.width * 0.044
    let inner = bodyRect.insetBy(dx: inset, dy: inset)
    let leftW = (inner.width - gap) * 0.50
    let rightW = inner.width - gap - leftW
    let rightH = (inner.height - gap) * 0.50
    let tileR = bodyRect.width * 0.046

    let leftPane = CGRect(x: inner.minX, y: inner.minY, width: leftW, height: inner.height)
    let rightTopPane = CGRect(x: inner.minX + leftW + gap, y: inner.minY + rightH + gap, width: rightW, height: rightH)
    let rightBottomPane = CGRect(x: inner.minX + leftW + gap, y: inner.minY, width: rightW, height: rightH)

    // Left primary pane (active cobalt-tinted glass)
    let leftPath = roundedRectPath(leftPane, radius: tileR)
    ctx.saveGState()
    ctx.addPath(leftPath)
    ctx.clip()
    let lpColors = [
        CGColor(colorSpace: cs, components: [0.16, 0.54, 0.98, 0.96])!,
        CGColor(colorSpace: cs, components: [0.08, 0.36, 0.86, 0.98])!
    ] as CFArray
    if let lpGrad = CGGradient(colorsSpace: cs, colors: lpColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            lpGrad,
            start: CGPoint(x: leftPane.minX, y: leftPane.maxY),
            end: CGPoint(x: leftPane.maxX, y: leftPane.minY),
            options: []
        )
    }
    // Minimal file-row bars inside active left pane (readable down to 32px)
    if s >= 32 {
        let barPadX = leftPane.width * 0.16
        let barH = max(1.5, leftPane.height * 0.088)
        let barWidths: [CGFloat] = [0.68, 0.50, 0.62]
        let barAlphas: [CGFloat] = [0.92, 0.58, 0.42]
        for i in 0..<3 {
            let y = leftPane.maxY - leftPane.height * (0.28 + CGFloat(i) * 0.22) - barH / 2
            let bw = (leftPane.width - barPadX * 2) * barWidths[i]
            let r = CGRect(x: leftPane.minX + barPadX, y: y, width: bw, height: barH)
            ctx.addPath(roundedRectPath(r, radius: barH / 2))
            ctx.setFillColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, barAlphas[i]])!)
            ctx.fillPath()
        }
    }
    ctx.restoreGState()

    // Right-top secondary pane (soft ice-blue glass)
    let rtPath = roundedRectPath(rightTopPane, radius: tileR)
    ctx.saveGState()
    ctx.addPath(rtPath)
    ctx.clip()
    let rtColors = [
        CGColor(colorSpace: cs, components: [0.66, 0.84, 1.0, 0.85])!,
        CGColor(colorSpace: cs, components: [0.52, 0.75, 0.98, 0.88])!
    ] as CFArray
    if let rtGrad = CGGradient(colorsSpace: cs, colors: rtColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            rtGrad,
            start: CGPoint(x: rightTopPane.minX, y: rightTopPane.maxY),
            end: CGPoint(x: rightTopPane.maxX, y: rightTopPane.minY),
            options: []
        )
    }
    // Three subtle Finder-inspired color dots (red/amber/green accent) in top-right pane
    if s >= 64 {
        let dotD = rightTopPane.height * 0.19
        let dotGap = dotD * 0.55
        let dotY = rightTopPane.midY - dotD / 2
        let dotStartX = rightTopPane.minX + rightTopPane.width * 0.18
        let dotColors: [[CGFloat]] = [
            [1.00, 0.37, 0.34, 0.95],
            [1.00, 0.74, 0.18, 0.95],
            [0.20, 0.78, 0.45, 0.95]
        ]
        for (idx, rgba) in dotColors.enumerated() {
            let dr = CGRect(x: dotStartX + CGFloat(idx) * (dotD + dotGap), y: dotY, width: dotD, height: dotD)
            ctx.setFillColor(CGColor(colorSpace: cs, components: rgba)!)
            ctx.fillEllipse(in: dr)
        }
    }
    ctx.restoreGState()

    // Right-bottom secondary pane (deeper sapphire-tint glass)
    let rbPath = roundedRectPath(rightBottomPane, radius: tileR)
    ctx.saveGState()
    ctx.addPath(rbPath)
    ctx.clip()
    let rbColors = [
        CGColor(colorSpace: cs, components: [0.40, 0.69, 0.99, 0.88])!,
        CGColor(colorSpace: cs, components: [0.22, 0.53, 0.94, 0.92])!
    ] as CFArray
    if let rbGrad = CGGradient(colorsSpace: cs, colors: rbColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            rbGrad,
            start: CGPoint(x: rightBottomPane.minX, y: rightBottomPane.maxY),
            end: CGPoint(x: rightBottomPane.maxX, y: rightBottomPane.minY),
            options: []
        )
    }
    if s >= 32 {
        let barPadX = rightBottomPane.width * 0.18
        let barH = max(1.5, rightBottomPane.height * 0.17)
        let y1 = rightBottomPane.midY + barH * 0.35
        let y2 = rightBottomPane.midY - barH * 1.35
        let r1 = CGRect(x: rightBottomPane.minX + barPadX, y: y1, width: (rightBottomPane.width - barPadX * 2) * 0.75, height: barH)
        let r2 = CGRect(x: rightBottomPane.minX + barPadX, y: y2, width: (rightBottomPane.width - barPadX * 2) * 0.48, height: barH)
        ctx.addPath(roundedRectPath(r1, radius: barH / 2))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.84])!)
        ctx.fillPath()
        ctx.addPath(roundedRectPath(r2, radius: barH / 2))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.48])!)
        ctx.fillPath()
    }
    ctx.restoreGState()

    // Crisp glass edge highlight on front folder body
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.78])!)
    ctx.setLineWidth(max(1.0, s * 0.005))
    ctx.strokePath()
    ctx.restoreGState()

    // Outer squircle top specular inner rim (Apple glass signature)
    ctx.addPath(roundedRectPath(card.insetBy(dx: max(0.5, s * 0.004), dy: max(0.5, s * 0.004)), radius: cardRadius - max(0.5, s * 0.004)))
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.28])!)
    ctx.setLineWidth(max(1.0, s * 0.007))
    ctx.strokePath()

    ctx.restoreGState() // end squircle clip
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

for (filename, s) in sizes {
    let rep = drawIcon(size: s)
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: "\(outDir)/\(filename)"))
    }
}
SWIFT_EOF

swiftc -framework AppKit build/gen_icon.swift -o build/gen_icon
./build/gen_icon "$ICONSET_DIR"
rm -f build/gen_icon build/gen_icon.swift

iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh_CN</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>PaneFinder</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.panefinder.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>PaneFinder</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.5.0</string>
    <key>CFBundleVersion</key>
    <string>5</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>PaneFinder 需要控制访达与终端，用于在当前目录打开终端以及在移除需管理员权限的应用时调用系统授权。</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_DIR"
echo "Built v0.5.0: $(pwd)/$APP_DIR"
