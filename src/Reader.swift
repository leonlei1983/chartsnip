// 文字辨識（macOS 內建 Vision，本機處理）。
import AppKit
import Vision

enum Reader {
    static func run(_ img: CGImage) -> [VNRecognizedTextObservation] {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; r.recognitionLanguages = ["zh-Hant", "en-US"]
        do { try VNImageRequestHandler(cgImage: img).perform([r]) } catch { return [] }
        return r.results ?? []
    }
    static func text(_ img: CGImage) -> String {
        run(img).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
    static func axes(_ img: CGImage) -> [PriceAxis] {
        let W = Double(img.width), H = Double(img.height)
        let gray = Gray(img)
        let marks = run(img).compactMap { o -> Mark? in
            guard var s = o.topCandidates(1).first?.string else { return nil }
            var b = o.boundingBox
            // 圖上標的最低價緊鄰刻度時會被連成一串（1234512345），取右半邊
            let half = s.count / 2
            if s.count >= 8, s.count % 2 == 0, s.prefix(half) == s.suffix(half) { s = String(s.suffix(half)); b = CGRect(x: b.midX, y: b.minY, width: b.width / 2, height: b.height) }
            guard let v = parsePrice(s) else { return nil }
            let box = CGRect(x: b.minX * W, y: (1 - b.maxY) * H, width: b.width * W, height: b.height * H)
            return Mark(v: v, y: gray?.inkCenter(box) ?? Double(box.midY), minX: b.minX * W, maxX: b.maxX * W)
        }
        return detectAxes(marks, width: W) { gray?.lines($0, $1) ?? [] }
    }
    /// 第一次載入模型要十幾秒，啟動時先在背景跑一次。
    static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            let i = NSImage(size: NSSize(width: 80, height: 30), flipped: false) { r in
                NSColor.white.setFill(); r.fill(); "123.0".draw(at: NSPoint(x: 8, y: 6), withAttributes: [.font: NSFont.systemFont(ofSize: 16)]); return true
            }
            if let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil) { _ = run(c) }
        }
    }
}

/// 灰階像素。辨識框的上下緣會差 1～2 像素，改用數字筆畫的實際上下緣算中心，價格比較準。
struct Gray {
    let w: Int, h: Int
    private var px: [UInt8]
    init?(_ i: CGImage) {
        w = i.width; h = i.height; px = [UInt8](repeating: 0, count: w * h)
        let (cw, ch) = (w, h)
        let ok = px.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.draw(i, in: CGRect(x: 0, y: 0, width: cw, height: ch)); return true
        }
        if !ok { return nil }
    }
    /// 橫向細線的中心 y：整列中位數明顯不同於上下兩側。
    func lines(_ from: Double, _ to: Double) -> [Double] {
        let x0 = max(0, Int(from)), x1 = min(w, Int(to))
        guard x1 - x0 > 40, h > 10 else { return [] }
        let med = (0..<h).map { y -> Int in
            var hist = [Int](repeating: 0, count: 256), n = 0
            for x in x0..<x1 { hist[Int(px[y * w + x])] += 1 }
            for v in 0..<256 { n += hist[v]; if n * 2 >= x1 - x0 { return v } }
            return 0
        }
        var out: [Double] = [], y = 1
        while y < h - 6 {
            var t = 0                                   // 線粗 1～5 像素
            while t < 5, abs(med[y + t] - med[y - 1]) >= 5 { t += 1 }
            if t > 0, abs(med[y + t] - med[y - 1]) < 5 { 
                let d = (0..<t).map { Double(abs(med[y + $0] - med[y - 1])) }       // 用亮度加權，反鋸齒的線也準
                out.append(Double(y) + 0.5 + zip(d.indices, d).map { Double($0) * $1 }.reduce(0, +) / d.reduce(0, +))
                if t >= 3 { out += [Double(y) + 0.5, Double(y + t) - 0.5] }        // 目前價的亮線可能黏著格線，兩側也列為候選
                y += t + 1
            } else { y += 1 }
        }
        return out
    }
    func inkCenter(_ r: CGRect) -> Double? {
        let x0 = max(0, Int(r.minX)), x1 = min(w, Int(r.maxX.rounded(.up))), y0 = max(0, Int(r.minY) - 3), y1 = min(h, Int(r.maxY.rounded(.up)) + 3)
        guard x1 - x0 > 4, y1 - y0 > 4 else { return nil }
        var hist = [Int](repeating: 0, count: 256)
        for y in y0..<y1 { for x in x0..<x1 { hist[Int(px[y * w + x])] += 1 } }
        let bg = hist.indices.max { hist[$0] < hist[$1] }!
        let top = hist.indices.filter { hist[$0] > 0 }.map { abs($0 - bg) }.max()!
        guard top > 40 else { return nil }
        // 有筆畫的列；整列都是的是格線，不算
        let rows = (y0..<y1).filter { y in
            let n = (x0..<x1).filter { abs(Int(px[y * w + $0]) - bg) > top / 2 }.count
            return n > 0 && n * 100 < (x1 - x0) * 85
        }
        guard let a = rows.first, let b = rows.last, b - a + 1 >= 5, Double(b - a) < Double(r.height) * 1.3 else { return nil }
        return Double(a + b + 1) / 2
    }
}
