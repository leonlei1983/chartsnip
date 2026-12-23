// 畫圖形。畫布、貼圖、匯出共用同一套，看到的就是存下來的。
import AppKit

extension NSColor {
    static let resist = NSColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1)
    static let supp = NSColor(srgbRed: 0.18, green: 0.75, blue: 0.44, alpha: 1)
    static let line = NSColor(srgbRed: 0.30, green: 0.62, blue: 1, alpha: 1)
    static let note = NSColor(srgbRed: 0.96, green: 0.65, blue: 0.14, alpha: 1)
    static let adam = NSColor(srgbRed: 0.72, green: 0.48, blue: 1, alpha: 1)
}

/// 前提：目前的 NSGraphicsContext 是左上原點，單位是圖片像素。
struct Renderer {
    let doc: Document
    var u: CGFloat { doc.scale }                       // 1 點 = 幾像素
    var W: CGFloat { doc.size.width }
    var H: CGFloat { doc.size.height }

    static func put(_ img: CGImage, in r: CGRect, mirrored: Bool = false, smooth: Bool = true) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.saveGState()
        c.interpolationQuality = smooth ? .high : .none
        if mirrored { c.draw(img, in: r) } else {
            c.translateBy(x: r.minX, y: r.maxY); c.scaleBy(x: 1, y: -1)
            c.draw(img, in: CGRect(origin: .zero, size: r.size))
        }
        c.restoreGState()
    }
    func draw(selected: UUID? = nil, extra: Shape? = nil) {
        Renderer.put(doc.image, in: CGRect(origin: .zero, size: doc.size))
        for s in doc.shapes where s.kind == .mosaic { shape(s) }     // 馬賽克永遠在最底，不會蓋掉畫線
        for s in doc.shapes where s.kind != .mosaic { shape(s) }
        if let e = extra { shape(e) }
        if let s = doc.shapes.first(where: { $0.id == selected }) { handles(s) }
    }
    func flatten() -> CGImage? {
        guard let c = CGContext(data: nil, width: doc.image.width, height: doc.image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: H); c.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()
    }

    private func stroke(_ pts: [CGPoint], _ c: NSColor, _ w: CGFloat = 2, dash: Bool = false) {
        guard let f = pts.first else { return }
        let p = NSBezierPath(); p.move(to: f); pts.dropFirst().forEach { p.line(to: $0) }
        p.lineWidth = w * u; p.lineJoinStyle = .round; p.lineCapStyle = dash ? .butt : .round
        if dash { p.setLineDash([6 * u, 4 * u], count: 2, phase: 0) }
        c.setStroke(); p.stroke()
    }
    /// 標籤：貼在 (x, y) 上方，超出圖片就推回圖內。
    private func label(_ t: String, x: CGFloat, y: CGFloat, _ c: NSColor, centered: Bool = false, rightAlign: Bool = false) {
        let a = NSAttributedString(string: t, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12 * u, weight: .semibold), .foregroundColor: NSColor.white])
        let z = a.size()
        var r = CGRect(x: rightAlign ? x - z.width - 10 * u : x, y: centered ? y - z.height / 2 - 2 * u : y - z.height - 5 * u, width: z.width + 10 * u, height: z.height + 4 * u)
        r.origin.x = max(2 * u, min(r.minX, W - r.width - 2 * u)); r.origin.y = max(2 * u, min(r.minY, H - r.height - 2 * u))
        c.withAlphaComponent(0.92).setFill(); NSBezierPath(roundedRect: r, xRadius: 4 * u, yRadius: 4 * u).fill()
        a.draw(at: CGPoint(x: r.minX + 5 * u, y: r.minY + 2 * u))
    }
    private func price(_ y: CGFloat, _ x: CGFloat) -> String {
        guard let v = doc.axis(at: x)?.price(y), v > 0, v.isFinite else { return "" }
        return " " + formatPrice(v)
    }
    private func shape(_ s: Shape) {
        switch s.kind {
        case .select: break
        case .resistance, .support:
            let y = s.pts[0].y, w = doc.span(at: s.pts[0].x), c: NSColor = s.kind == .resistance ? .resist : .supp
            stroke([CGPoint(x: w.0, y: y), CGPoint(x: w.1, y: y)], c)
            label(s.kind.title + price(y, s.pts[0].x), x: w.0 + 8 * u, y: y, c)
        case .channel:
            let e = extendRight(s.pts[0], s.pts[1], to: doc.span(at: s.pts[0].x).1); stroke([e.0, e.1], .line)
            let d = channelOffset(s); stroke([e.0, e.1].map { CGPoint(x: $0.x, y: $0.y + d) }, .line)
            let p = NSBezierPath(); p.move(to: e.0); p.line(to: e.1); p.line(to: CGPoint(x: e.1.x, y: e.1.y + d)); p.line(to: CGPoint(x: e.0.x, y: e.0.y + d)); p.close()
            NSColor.line.withAlphaComponent(0.10).setFill(); p.fill()
        case .adam: adam(s)
        case .brush: stroke(smoothPath(s.pts, minStep: 5 * u), .note, 2.5)
        case .rect: let p = NSBezierPath(rect: s.box); p.lineWidth = 2.5 * u; NSColor.note.setStroke(); p.stroke()
        case .arrow:
            // 折線箭頭：箭頭畫在最後一段
            guard let b = s.pts.last, let a = s.pts.last(where: { hypot($0.x - b.x, $0.y - b.y) > 0.5 }) else { break }
            let t = atan2(b.y - a.y, b.x - a.x), n = 13 * u
            stroke(s.pts.dropLast() + [CGPoint(x: b.x - cos(t) * n * 0.7, y: b.y - sin(t) * n * 0.7)], .note, 2.5)
            let p = NSBezierPath(); p.move(to: b)
            for k in [0.42, -0.42] { p.line(to: CGPoint(x: b.x - cos(t + k) * n, y: b.y - sin(t + k) * n)) }
            p.close(); NSColor.note.setFill(); p.fill()
        case .text: attributed(s).draw(at: s.pts[0])
        case .mosaic:
            let r = s.box.integral.intersection(CGRect(origin: .zero, size: doc.size)), k = 10 * u
            guard r.width >= 2, r.height >= 2, let crop = doc.image.cropping(to: r),
                  let c = CGContext(data: nil, width: max(1, Int(r.width / k)), height: max(1, Int(r.height / k)), bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            c.interpolationQuality = .medium
            c.draw(crop, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
            if let m = c.makeImage() { Renderer.put(m, in: r, smooth: false) }
        }
    }
    func attributed(_ s: Shape) -> NSAttributedString {
        let sh = NSShadow(); sh.shadowColor = .black; sh.shadowBlurRadius = 2 * u
        return NSAttributedString(string: s.text, attributes: [.font: NSFont.systemFont(ofSize: 17 * u, weight: .semibold), .foregroundColor: NSColor.note, .shadow: sh])
    }
    private func adam(_ s: Shape) {
        let r = s.box, right = doc.span(at: r.midX).1
        NSColor.adam.withAlphaComponent(0.14).setFill(); NSBezierPath(rect: r).fill()
        stroke([r.origin, CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), r.origin], .adam)
        let crop = s.mirror ? doc.image.cropping(to: r.integral.intersection(CGRect(origin: .zero, size: doc.size))) : nil
        for t in adamTargets(s) {
            if let crop, let c = NSGraphicsContext.current?.cgContext {
                c.saveGState(); c.setAlpha(0.6); Renderer.put(crop, in: t.rect, mirrored: t.n % 2 == 1); c.restoreGState()
            }
            stroke([t.rect.origin, CGPoint(x: t.rect.maxX, y: t.rect.minY), CGPoint(x: t.rect.maxX, y: t.rect.maxY), CGPoint(x: t.rect.minX, y: t.rect.maxY), t.rect.origin], .adam, 1.5, dash: true)
            if t.y >= 0, t.y <= H { stroke([CGPoint(x: r.minX, y: t.y), CGPoint(x: right, y: t.y)], .adam, 1.5) }
        }
        label("高" + price(r.minY, r.midX), x: r.maxX + 4 * u, y: r.minY, .adam, centered: true)
        label("低" + price(r.maxY, r.midX), x: r.maxX + 4 * u, y: r.maxY, .adam, centered: true)
        // 目標超出圖片時貼在邊緣；多個超出就一起列，不互相蓋住
        for up in [true, false] {
            let ts = adamTargets(s).filter { $0.up == up }
            let inside = ts.filter { $0.y >= 0 && $0.y <= H }, out = ts.filter { $0.y < 0 || $0.y > H }
            func name(_ t: AdamTarget) -> String {
                let a = doc.axis(at: r.midX), v = a?.price(t.y) ?? 0
                return (s.times > 1 ? "\(t.n) 倍" : "") + "目標" + (a != nil && v <= 0 ? " 低於 0" : price(t.y, r.midX))
            }
            for t in inside { label(name(t), x: r.maxX + 4 * u, y: t.y, .adam, centered: true) }
            if !out.isEmpty { label((up ? "↑ " : "↓ ") + out.map(name).joined(separator: "、") + "（超出圖面）", x: r.maxX - 2 * u, y: up ? 0 : H * 2, .adam, rightAlign: true) }
        }
    }
    static func handlePoints(_ s: Shape, _ doc: Document) -> [CGPoint] {
        switch s.kind {
        case .resistance, .support: let w = doc.span(at: s.pts[0].x); return [CGPoint(x: (w.0 + w.1) / 2, y: s.pts[0].y)]
        case .brush, .text, .select: return []
        default: return s.pts
        }
    }
    private func handles(_ s: Shape) {
        for p in Renderer.handlePoints(s, doc) {
            let o = NSBezierPath(ovalIn: CGRect(x: p.x - 5 * u, y: p.y - 5 * u, width: 10 * u, height: 10 * u))
            NSColor.white.setFill(); o.fill(); NSColor.line.setStroke(); o.lineWidth = 2 * u; o.stroke()
        }
    }
}
/// 通道第二條線和第一條的垂直距離，由第三個點決定。
func channelOffset(_ s: Shape) -> CGFloat {
    guard s.pts.count >= 3 else { return 0 }
    let a = s.pts[0], b = s.pts[1], c = s.pts[2]
    guard abs(b.x - a.x) > 0.5 else { return c.y - a.y }
    return c.y - (a.y + (b.y - a.y) / (b.x - a.x) * (c.x - a.x))
}
