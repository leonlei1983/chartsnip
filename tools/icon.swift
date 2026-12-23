// 產生應用程式圖示：swift tools/icon.swift <輸出.iconset>。全部用程式畫，沒有外部素材。
// 圖案：K 線被截圖框框住，波浪箭頭往上走。小尺寸只留 K 線與框。
import AppKit

func color(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
func draw(_ c: CGContext, small: Bool, k: CGFloat) {        // k＝實際像素比例，陰影不會自動跟著縮放
    let plate = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 24 * k, color: color(0, 0.35)); c.addPath(plate); c.setFillColor(color(0x141B2D)); c.fillPath(); c.restoreGState()
    c.saveGState(); c.addPath(plate); c.clip()
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0x2B3A5E), color(0x0F1524)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    c.restoreGState()

    // K 線：台股紅漲綠跌
    let red = color(0xFF5E57), green = color(0x2FC173)
    let bars: [(x: CGFloat, lo: CGFloat, hi: CGFloat, a: CGFloat, b: CGFloat, up: Bool)] = small
        ? [(352, 300, 560, 350, 500, true), (512, 340, 620, 390, 560, false), (672, 400, 740, 460, 690, true)]
        : [(336, 312, 500, 350, 452, true), (453, 372, 590, 420, 540, true), (571, 340, 560, 384, 508, false), (688, 420, 690, 470, 640, true)]
    let w: CGFloat = small ? 104 : 72
    for k in bars {
        c.setFillColor(k.up ? red : green)
        c.fill(CGRect(x: k.x - (small ? 14 : 7), y: k.lo, width: small ? 28 : 14, height: k.hi - k.lo))
        c.addPath(CGPath(roundedRect: CGRect(x: k.x - w / 2, y: k.a, width: w, height: k.b - k.a), cornerWidth: 10, cornerHeight: 10, transform: nil)); c.fillPath()
    }
    // 截圖框四角
    c.setStrokeColor(color(0xFFFFFF)); c.setLineWidth(small ? 58 : 34); c.setLineCap(.round); c.setLineJoin(.round)
    let r = CGRect(x: 222, y: 222, width: 580, height: 580), n: CGFloat = small ? 130 : 120
    for (x, y, dx, dy) in [(r.minX, r.minY, n, n), (r.maxX, r.minY, -n, n), (r.minX, r.maxY, n, -n), (r.maxX, r.maxY, -n, -n)] {
        c.move(to: CGPoint(x: x + dx, y: y)); c.addLine(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x, y: y + dy))
    }
    c.strokePath()
    if small { return }
    // 波浪箭頭
    let pts = [CGPoint(x: 300, y: 540), CGPoint(x: 438, y: 676), CGPoint(x: 540, y: 606), CGPoint(x: 664, y: 742)]
    c.setStrokeColor(color(0xFFB938)); c.setLineWidth(28)
    c.move(to: pts[0]); pts.dropFirst().forEach { c.addLine(to: $0) }; c.strokePath()
    let b = pts[3], t = atan2(b.y - pts[2].y, b.x - pts[2].x), tip = CGPoint(x: b.x + cos(t) * 34, y: b.y + sin(t) * 34)
    c.setFillColor(color(0xFFB938)); c.move(to: tip)
    for k in [0.5, -0.5] { c.addLine(to: CGPoint(x: tip.x - cos(t + k) * 86, y: tip.y - sin(t + k) * 86)) }
    c.closePath(); c.fillPath()
}

let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] { for k in [1, 2] {
    let px = pt * k
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    draw(c, small: px <= 64, k: CGFloat(px) / 1024)
    let r = NSBitmapImageRep(cgImage: c.makeImage()!)
    try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(pt)x\(pt)\(k == 2 ? "@2x" : "").png"))
} }
