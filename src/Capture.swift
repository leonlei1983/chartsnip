// 截圖：先把所有螢幕拍下來凍結，再蓋一層讓使用者框選。
import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

struct Shot { let screen: NSScreen, image: CGImage, scale: CGFloat }

enum Capture {
    private static var busy = false

    static func start() {
        guard !busy, Overlay.active.isEmpty else { return }
        guard CGPreflightScreenCaptureAccess() else { Permission.ask(); return }
        busy = true
        // 視窗清單要在蓋上遮罩前取得；CG 座標是主螢幕左上原點
        let windows = windowRects()
        Task { @MainActor in
            defer { busy = false }
            do {
                let shots = try await shoot()
                if shots.isEmpty { throw CocoaError(.featureUnsupported) }
                Overlay.show(shots, windows)
            } catch { Permission.failed(error) }
        }
    }
    @MainActor private static func shoot() async throws -> [Shot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var out: [Shot] = []
        for s in NSScreen.screens {
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let d = content.displays.first(where: { $0.displayID == n }) else { continue }
            let c = SCStreamConfiguration()
            c.width = Int(s.frame.width * s.backingScaleFactor); c.height = Int(s.frame.height * s.backingScaleFactor)
            c.showsCursor = false; c.colorSpaceName = CGColorSpace.sRGB
            let i = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingWindows: []), configuration: c)
            out.append(Shot(screen: s, image: i, scale: CGFloat(i.width) / s.frame.width))
        }
        return out
    }
    /// 由前到後的視窗範圍（Cocoa 座標）。
    static func windowRects() -> [(rect: CGRect, name: String)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return list.compactMap { w in
            guard let layer = w[kCGWindowLayer as String] as? Int, layer >= 0, layer < 25,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.width > 40, r.height > 40 else { return nil }
            return (CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height), w[kCGWindowOwnerName as String] as? String ?? "")
        }
    }
}

enum Permission {
    static func ask() {
        CGRequestScreenCaptureAccess()          // 第一次會跳系統視窗，之後要到設定裡開
        let a = NSAlert()
        a.messageText = "需要螢幕錄製權限"
        a.informativeText = "macOS 規定截圖程式都要開啟，這是本工具唯一需要的權限。請在系統設定裡打開 ChartSnip，然後重新啟動它。"
        a.addButton(withTitle: "打開系統設定"); a.addButton(withTitle: "稍後")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn, let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(u) }
    }
    static func failed(_ e: Error) {
        let a = NSAlert(); a.messageText = "截圖失敗"
        a.informativeText = "\(e.localizedDescription)\n如果剛打開權限，請先重新啟動 ChartSnip。"
        NSApp.activate(ignoringOtherApps: true); a.runModal()
    }
}

// 用不搶焦點的面板：按快捷鍵時 macOS 不一定讓本程式變成使用中，一般視窗會收不到鍵盤
final class Overlay: NSPanel {
    static var active: [Overlay] = []
    static func show(_ shots: [Shot], _ windows: [(rect: CGRect, name: String)]) {
        active = shots.map { Overlay($0, windows) }
        grabEsc()
        NSApp.activate(ignoringOtherApps: true)
        active.forEach { $0.orderFrontRegardless() }
        let m = NSEvent.mouseLocation
        (active.first { $0.frame.contains(m) } ?? active.first)?.makeKeyAndOrderFront(nil)
        active.forEach { ($0.contentView as? OverlayView)?.hover() }
    }
    private static var esc: EventHotKeyRef?
    static let escID: UInt32 = 3
    /// 框選期間把 Esc 註冊成全域快捷鍵，鍵盤焦點在別的程式也能取消。
    @discardableResult static func grabEsc() -> Bool {
        esc != nil || RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x4353_4E50, id: escID), GetApplicationEventTarget(), 0, &esc) == noErr
    }
    static func releaseEsc() { if let e = esc { UnregisterEventHotKey(e); esc = nil } }
    static func dismiss() { releaseEsc(); active.forEach { $0.orderOut(nil) }; active = [] }

    init(_ s: Shot, _ windows: [(rect: CGRect, name: String)]) {
        super.init(contentRect: s.screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver; hidesOnDeactivate = false; isReleasedWhenClosed = false; animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        acceptsMouseMovedEvents = true
        let o = s.screen.frame.origin
        contentView = OverlayView(s, windows.map { ($0.rect.offsetBy(dx: -o.x, dy: -o.y), $0.name) })
        makeFirstResponder(contentView)
    }
    override var canBecomeKey: Bool { true }
}

/// 座標：視圖左下原點、單位是點。
final class OverlayView: NSView {
    private let shot: Shot, windows: [(rect: CGRect, name: String)]
    private var mouse: CGPoint?, from: CGPoint?, note = ""
    private(set) var sel: CGRect?, name = ""
    private let bitmap: NSBitmapImageRep
    var onDone: (CGImage, CGFloat, CGRect) -> Void = { i, k, r in Editor.show(Document(image: i, scale: k), near: r) }

    init(_ s: Shot, _ w: [(rect: CGRect, name: String)]) {
        shot = s; windows = w; bitmap = NSBitmapImageRep(cgImage: s.image)
        super.init(frame: CGRect(origin: .zero, size: s.screen.frame.size))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    func hover() {
        guard let w = window else { return }
        let p = w.convertPoint(fromScreen: NSEvent.mouseLocation)
        if bounds.contains(p) { pointerMoved(p) } else { mouse = nil; sel = nil; needsDisplay = true }
    }
    func pointerMoved(_ p: CGPoint) {
        mouse = p; note = ""
        let hit = windows.first { $0.rect.contains(p) }
        sel = (hit?.rect ?? bounds).intersection(bounds); name = hit?.name ?? "整個螢幕"
        needsDisplay = true
    }
    func press(_ p: CGPoint) { from = p; mouse = p }
    func dragTo(_ p: CGPoint) {
        guard let f = from else { return }
        mouse = CGPoint(x: max(0, min(bounds.width, p.x)), y: max(0, min(bounds.height, p.y)))
        guard hypot(mouse!.x - f.x, mouse!.y - f.y) > 4 else { return }
        sel = CGRect(x: min(f.x, mouse!.x), y: min(f.y, mouse!.y), width: abs(f.x - mouse!.x), height: abs(f.y - mouse!.y)); name = ""
        needsDisplay = true
    }
    func release() {
        guard from != nil else { return }
        from = nil
        guard let s = sel, s.width >= 5, s.height >= 5 else { return }
        finish(s)
    }
    private func finish(_ s: CGRect) {
        let k = shot.scale, o = window?.frame.origin ?? .zero
        let px = CGRect(x: s.minX * k, y: (bounds.height - s.maxY) * k, width: s.width * k, height: s.height * k).integral
            .intersection(CGRect(x: 0, y: 0, width: shot.image.width, height: shot.image.height))
        guard let c = shot.image.cropping(to: px) else { return }
        Overlay.dismiss()
        onDone(c, k, s.offsetBy(dx: o.x, dy: o.y))
    }
    override func mouseMoved(with e: NSEvent) { if window?.isKeyWindow == false { window?.makeKey() }; pointerMoved(e.locationInWindow) }
    override func mouseExited(with e: NSEvent) { if from == nil { mouse = nil; sel = nil; needsDisplay = true } }
    override func mouseDown(with e: NSEvent) { press(e.locationInWindow) }
    override func mouseDragged(with e: NSEvent) { dragTo(e.locationInWindow) }
    override func mouseUp(with e: NSEvent) { release() }
    override func rightMouseDown(with e: NSEvent) { Overlay.dismiss() }
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { Overlay.dismiss() }
        else if e.keyCode == 36 || e.keyCode == 76, let s = sel { from = nil; finish(s) }
        else if e.keyCode == 8, let h = colorHex() {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(h, forType: .string)
            note = "已複製 \(h)"; needsDisplay = true
        }
    }
    private func pixel(_ dx: Int = 0, _ dy: Int = 0) -> NSColor? {
        guard let m = mouse else { return nil }
        let x = Int(m.x * shot.scale) + dx, y = Int((bounds.height - m.y) * shot.scale) + dy
        guard x >= 0, y >= 0, x < bitmap.pixelsWide, y < bitmap.pixelsHigh else { return nil }
        return bitmap.colorAt(x: x, y: y)
    }
    func colorHex() -> String? {
        guard let c = pixel() else { return nil }
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    override func draw(_ d: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.interpolationQuality = .none
        c.draw(shot.image, in: bounds)
        let shade = NSBezierPath(rect: bounds)
        if let s = sel { shade.append(NSBezierPath(rect: s).reversed) }
        NSColor.black.withAlphaComponent(0.45).setFill(); shade.fill()
        if let s = sel {
            let p = NSBezierPath(rect: s.insetBy(dx: 1, dy: 1)); p.lineWidth = 2; NSColor.line.setStroke(); p.stroke()
            let k = shot.scale
            badge("\(Int((s.width * k).rounded())) × \(Int((s.height * k).rounded()))" + (name.isEmpty ? "" : "　\(name)"), at: CGPoint(x: s.minX, y: min(bounds.height - 24, s.maxY + 4)))
        }
        if let m = mouse { magnifier(m) }
    }
    private func badge(_ t: String, at p: CGPoint) {
        let a = NSAttributedString(string: t, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white]), z = a.size()
        let r = CGRect(x: max(0, min(bounds.width - z.width - 12, p.x)), y: p.y, width: z.width + 12, height: z.height + 4)
        NSColor.line.setFill(); NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        a.draw(at: CGPoint(x: r.minX + 6, y: r.minY + 2))
    }
    private func magnifier(_ m: CGPoint) {
        let n = 5, z: CGFloat = 11, w = z * CGFloat(2 * n + 1), h = w + 40
        var o = CGPoint(x: m.x + 18, y: m.y - h - 18)
        if o.x + w > bounds.width { o.x = m.x - w - 18 }
        if o.y < 0 { o.y = m.y + 18 }
        let box = CGRect(x: o.x, y: o.y, width: w, height: h)
        NSColor(white: 0.13, alpha: 0.96).setFill(); box.fill()
        for y in -n...n { for x in -n...n {
            guard let c = pixel(x, y) else { continue }
            c.setFill(); CGRect(x: o.x + CGFloat(x + n) * z, y: o.y + h - CGFloat(y + n + 1) * z, width: z, height: z).fill()
        } }
        let mid = NSBezierPath(rect: CGRect(x: o.x + CGFloat(n) * z, y: o.y + h - CGFloat(n + 1) * z, width: z, height: z)); mid.lineWidth = 2; NSColor.white.setStroke(); mid.stroke()
        let f = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        (colorHex() ?? "").draw(at: CGPoint(x: o.x + 7, y: o.y + 21), withAttributes: [.font: f, .foregroundColor: NSColor.white])
        (note.isEmpty ? "C 色碼　Esc 取消" : note).draw(at: CGPoint(x: o.x + 7, y: o.y + 4), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.lightGray])
        NSColor.gray.setStroke(); NSBezierPath(rect: box).stroke()
    }
}
