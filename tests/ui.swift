// 畫面整合測試：用假 K 線圖模擬滑鼠操作並輸出截圖。用法：ui <圖.png> <輸出資料夾>
import AppKit

@main struct UITest {
    static var bad = 0, good = 0
    static func check(_ ok: Bool, _ n: String) { if ok { good += 1 } else { bad += 1; print("❌ \(n)") } }
    static func near(_ a: Double, _ b: Double, _ e: Double) -> Bool { abs(a - b) <= e }
    static func shot(_ v: NSView, _ path: String) {
        v.layoutSubtreeIfNeeded()
        guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    static func pump(_ s: Double, until f: () -> Bool = { false }) { let e = Date() + s; while Date() < e, !f() { RunLoop.main.run(until: Date() + 0.02) } }
    static func buttons(_ v: NSView) -> [NSButton] { v.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons($0) } }

    static func main() {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.prohibited); NSApp.finishLaunching()
        let img = loadImage(URL(fileURLWithPath: CommandLine.arguments[1]))!, out = CommandLine.arguments[2]
        let doc = Document(image: img, scale: 1), ed = Editor(doc, near: nil), c = ed.canvas
        let root = ed.window!.contentView!
        root.layoutSubtreeIfNeeded()
        check(near(c.zoom, 1, 0.02), "一般大小不縮放（\(c.zoom)）")
        pump(40) { !doc.axes.isEmpty }
        check(doc.axes.first?.count == 5, "自動讀到 5 個刻度")
        func press(_ t: String) { buttons(root).first { $0.title == t }!.performClick(nil) }
        func drag(_ k: Kind, _ a: CGPoint, _ b: CGPoint, via: [CGPoint] = []) { c.tool = k; c.begin(a); via.forEach { c.move($0) }; c.move(b); c.end() }
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func price(_ i: Int = 0) -> Double { doc.axes[0].price(doc.shapes.last!.pts[i].y) }

        drag(.resistance, P(300, 102.5), P(300, 102.5)); check(near(price(), 608, 0.25), "壓力線價格 608（\(price())）")
        drag(.support, P(300, 268.5), P(300, 268.5)); check(near(price(), 548, 0.25), "支撐線價格 548（\(price())）")
        drag(.support, P(300, 268.5), P(300, 240.9)); check(doc.shapes.count == 2 && near(price(), 558, 0.6), "拖曳支撐線是移動，不重複新增")
        press("復原"); check(near(price(), 548, 0.5), "復原移動"); press("重做"); check(near(price(), 558, 0.6), "重做"); press("復原")
        drag(.brush, P(570, 130), P(583, 96), via: [P(574, 118), P(578, 104), P(580, 99)]); check(doc.shapes.last!.pts.count == 5, "手繪")
        shot(root, out + "/1-lines.png")

        // 翻亞當：540～580 由下往上拉 → 目標 620
        while doc.canUndo { press("復原") }
        check(doc.shapes.isEmpty, "全部復原")
        drag(.adam, P(120, 290.67), P(260, 180)); var a = doc.shapes.last!
        check(a.up && !a.down && near(doc.axes[0].price(adamTargets(a)[0].y), 620, 0.6), "由下往上拉 = 往上翻，目標 620")
        press("往下翻"); a = doc.shapes.last!; check(a.up && a.down && adamTargets(a).count == 2, "加上往下翻")
        press("往上翻"); press("往下翻"); check(doc.shapes.last!.down, "不能兩個方向都關")
        press("往上翻"); press("走勢一起翻")
        shot(root, out + "/2-adam.png")
        press("刪除"); check(doc.shapes.isEmpty, "刪除")
        drag(.adam, P(300, 100), P(420, 180)); check(doc.shapes.last!.down && !doc.shapes.last!.up, "由上往下拉 = 往下翻")
        press("往上翻"); c.edit { $0.times = 2 }
        shot(root, out + "/3-adam-out.png")
        press("刪除"); drag(.adam, P(50, 50), P(51, 51)); check(doc.shapes.isEmpty, "太小的框不留")

        drag(.channel, P(60, 290), P(150, 130)); shot(root, out + "/4-channel.png")
        while doc.canUndo { press("復原") }
        drag(.rect, P(300, 190), P(410, 300)); drag(.arrow, P(200, 90), P(298, 186)); drag(.mosaic, P(490, 110), P(590, 180))
        let mz = NSBitmapImageRep(cgImage: Renderer(doc: doc).flatten()!)
        check((490..<499).allSatisfy { near(mz.colorAt(x: $0, y: 114)!.redComponent, mz.colorAt(x: 490, y: 114)!.redComponent, 0.02) } && (500..<590).contains { !near(mz.colorAt(x: $0, y: 145)!.redComponent, NSBitmapImageRep(cgImage: img).colorAt(x: $0, y: 145)!.redComponent, 0.1) }, "馬賽克有蓋掉原圖")
        c.addText("這裡量縮止跌", at: P(90, 60)); shot(root, out + "/5-notes.png")

        // 折線箭頭：用真的滑鼠、鍵盤事件走一遍
        while doc.canUndo { press("復原") }
        func ev(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            let v = CGPoint(x: c.fit.minX + p.x * c.zoom, y: c.fit.minY + p.y * c.zoom)
            return NSEvent.mouseEvent(with: t, location: c.convert(v, to: nil), modifierFlags: [], timestamp: 0, windowNumber: ed.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func key(_ k: UInt16) -> NSEvent { NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: ed.window!.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: k)! }
        func click(_ p: CGPoint) { c.mouseDown(with: ev(.leftMouseDown, p)); c.mouseUp(with: ev(.leftMouseUp, p)) }
        c.tool = .arrow
        let wave = [P(40, 270), P(105, 160), P(150, 215), P(230, 120), P(330, 260)]
        wave.forEach(click); c.mouseMoved(with: ev(.mouseMoved, P(420, 180)))
        check(c.poly?.pts.count == 5 && doc.shapes.isEmpty, "逐點畫時還沒寫進圖"); shot(root, out + "/8-wave-drawing.png")
        c.rightMouseDown(with: ev(.rightMouseDown, P(420, 180)))
        check(c.poly == nil && doc.shapes.count == 1 && doc.shapes[0].pts.count == 5, "右鍵結束，留下 5 個點、不含游標位置")
        shot(root, out + "/9-wave.png")
        c.tool = .select; c.begin(P(128, 188)); c.end(); check(c.selected == doc.shapes[0].id, "點中間的線段選得到")
        press("復原"); check(doc.shapes.isEmpty, "整條折線一次復原")
        c.tool = .arrow; wave.prefix(3).forEach(click); c.keyDown(with: key(51)); check(c.poly?.pts.count == 2, "⌫ 退一點")
        c.keyDown(with: key(53)); check(c.poly == nil && doc.shapes.isEmpty, "Esc 取消折線")
        wave.prefix(3).forEach(click); press("方框"); check(doc.shapes.count == 1 && c.poly == nil, "換工具時自動結束折線")
        press("復原"); drag(.rect, P(300, 190), P(410, 300)); drag(.arrow, P(200, 90), P(298, 186)); check(doc.shapes.last?.pts.count == 2 && c.poly == nil, "拖曳仍是單一箭頭")
        c.tool = .arrow; check(ed.window!.level == .floating, "標註視窗預設置頂")
        press("置頂"); check(ed.window!.level == .normal, "可以取消置頂"); press("置頂")
        check(Overlay.grabEsc(), "Esc 可註冊成取消鍵"); Overlay.releaseEsc()

        let bs = buttons(root).filter { !$0.isHidden }.map { ($0.title, $0.convert($0.bounds, to: root)) }
        check(bs.count >= 22 && bs.allSatisfy { root.bounds.contains($0.1) }, "工具列按鈕都在視窗內")
        check(!bs.indices.contains { i in bs.indices.contains { $0 > i && bs[i].1.insetBy(dx: 1, dy: 1).intersects(bs[$0].1.insetBy(dx: 1, dy: 1)) } }, "工具列按鈕沒有重疊")
        if CommandLine.arguments.count > 3 {        // 真的顯示一下，讓外部拍下實際外觀
            NSApp.setActivationPolicy(.accessory); ed.window!.orderFrontRegardless(); pump(0.5)
            // 拍自己的視窗不需要螢幕錄製權限；新 SDK 移除了宣告，所以動態載入
            typealias F = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
               let i = unsafeBitCast(f, to: F.self)(.null, 8, UInt32(ed.window!.windowNumber), 1)?.takeRetainedValue() {
                try? pngData(i, scale: 1)?.write(to: URL(fileURLWithPath: out + "/0-window.png"))
            } else { print("拍不到視窗") }
            ed.window!.orderOut(nil)
            // 框選層：Esc 要關得掉
            let sc = NSScreen.main!, px = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
            Overlay.show([Shot(screen: sc, image: px, scale: 1)], []); Overlay.active.forEach { $0.alphaValue = 0.01 }; pump(0.2)
            Overlay.active.first?.sendEvent(key(53)); check(Overlay.active.isEmpty, "Esc 取消框選")
        }

        // 存檔再開、匯出、貼圖
        check(Store.save(doc), "儲存紀錄")
        let d2 = Store.load(doc.id); check(d2?.shapes == doc.shapes && d2?.axes == doc.axes, "重新開啟後圖形與刻度一致")
        let flat = Renderer(doc: doc).flatten(); check(flat?.width == img.width && flat?.height == img.height, "匯出大小與原圖相同")
        if let f = flat { let r = NSBitmapImageRep(cgImage: f); check(r.colorAt(x: 300, y: 240)!.redComponent > 0.8, "方框有畫進匯出圖"); try? pngData(f, scale: 1)?.write(to: URL(fileURLWithPath: out + "/6-export.png")) }
        try? FileManager.default.removeItem(at: Store.root.appendingPathComponent(doc.id))
        let pin = Pin(doc, flat!, nil); let f0 = pin.frame.width; pin.resize(to: 0.5, around: .zero); check(near(pin.frame.width / f0, 0.5, 0.02), "貼圖縮放")

        // 框選層：右下角視窗，檢查裁切位置（視圖左下原點 → 圖片左上原點）
        let scr = NSScreen.main!, k: CGFloat = 1
        let full = CGContext(data: nil, width: Int(scr.frame.width), height: Int(scr.frame.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        full.setFillColor(CGColor(srgbRed: 0.2, green: 0.2, blue: 0.25, alpha: 1)); full.fill(scr.frame.offsetBy(dx: -scr.frame.minX, dy: -scr.frame.minY)); full.draw(img, in: CGRect(x: 700, y: 100, width: 640, height: 360))
        let ov = OverlayView(Shot(screen: scr, image: full.makeImage()!, scale: k), [(CGRect(x: 700, y: 100, width: 640, height: 360), "看盤 App")])
        var got: CGImage?; ov.onDone = { i, _, _ in got = i }
        ov.pointerMoved(CGPoint(x: 900, y: 300)); shot(ov, out + "/7-overlay.png")
        check(ov.sel == CGRect(x: 700, y: 100, width: 640, height: 360), "自動框住視窗")
        ov.press(CGPoint(x: 900, y: 300)); ov.release()
        check(got?.width == 640 && got?.height == 360, "點一下就截整個視窗")
        if let g = got { let p = NSBitmapImageRep(cgImage: g), q = NSBitmapImageRep(cgImage: img)
            check([(100, 200), (300, 250), (500, 150), (606, 125)].allSatisfy { near(p.colorAt(x: $0.0, y: $0.1)!.redComponent, q.colorAt(x: $0.0, y: $0.1)!.redComponent, 0.06) }, "裁切位置正確") }
        got = nil; ov.press(CGPoint(x: 100, y: 100)); ov.dragTo(CGPoint(x: 300, y: 250)); ov.release(); check(got?.width == 200 && got?.height == 150, "自己拉範圍")
        print("UI Tests: \(good) passed, \(bad) failed"); exit(bad == 0 ? 0 : 1)
    }
}
