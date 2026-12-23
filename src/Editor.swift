// 標註視窗：上面畫布、下面工具列；另有存檔、複製與辨識結果視窗。
import AppKit
import UniformTypeIdentifiers

final class Editor: NSWindowController, NSWindowDelegate {
    static var open: [Editor] = []
    let doc: Document, canvas: Canvas
    private var tools: [Kind: NSButton] = [:]
    private let status = NSTextField(labelWithString: "")
    private var bUndo: NSButton!, bRedo: NSButton!, bDelete: NSButton!
    private var bUp: NSButton!, bDown: NSButton!, bMirror: NSButton!, bTimes: NSPopUpButton!, adamRow: NSStackView!
    private var picks: [(x: CGFloat, y: Double, v: Double)]?
    private var notice: String?
    private var bTop: NSButton!
    private static var onTop: Bool {
        get { UserDefaults.standard.object(forKey: "onTop") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "onTop") }
    }

    static func show(_ d: Document, near r: CGRect? = nil) {
        if let e = open.first(where: { $0.doc.id == d.id }) { NSApp.activate(ignoringOtherApps: true); e.window?.makeKeyAndOrderFront(nil); return }
        let e = Editor(d, near: r); open.append(e)
        NSApp.activate(ignoringOtherApps: true); e.window?.makeKeyAndOrderFront(nil)
    }
    init(_ d: Document, near: CGRect?) {
        doc = d; canvas = Canvas(doc: d)
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = "標註"; w.delegate = self; w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .darkAqua)
        w.collectionBehavior = [.fullScreenAuxiliary]       // 看盤軟體全螢幕時也能疊在上面
        build(near); applyTop()
        canvas.onState = { [weak self] in self?.refresh() }
        doc.onChange = { [weak self] in self?.canvas.needsDisplay = true; self?.refresh() }
        if doc.axes.isEmpty { readAxis() }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func button(_ t: String, _ a: Selector, toggle: Bool = false) -> NSButton {
        let b = NSButton(title: t, target: self, action: a)
        b.bezelStyle = .rounded
        if toggle { b.setButtonType(.pushOnPushOff) }
        b.refusesFirstResponder = true
        return b
    }
    private func key(_ b: NSButton, _ k: String, _ m: NSEvent.ModifierFlags = .command) -> NSButton { b.keyEquivalent = k; b.keyEquivalentModifierMask = m; return b }
    private func row(_ v: [NSView]) -> NSStackView { let s = NSStackView(views: v); s.spacing = 5; s.orientation = .horizontal; return s }
    private func gap() -> NSView { let v = NSView(); v.widthAnchor.constraint(equalToConstant: 8).isActive = true; return v }

    private func build(_ near: CGRect?) {
        var r1: [NSView] = []
        for k in Kind.allCases {
            let b = button(k.title, #selector(pickTool(_:)), toggle: true)
            b.identifier = NSUserInterfaceItemIdentifier(k.rawValue); tools[k] = b
            if k == .rect { r1.append(gap()) }
            r1.append(b)
        }
        bUndo = key(button("復原", #selector(undo)), "z")
        bRedo = key(button("重做", #selector(redo)), "z", [.command, .shift])
        bDelete = button("刪除", #selector(remove))
        bTop = button("置頂", #selector(toggleTop), toggle: true); bTop.toolTip = "視窗保持在其他程式上面"
        let r2: [NSView] = [bUndo, bRedo, bDelete, gap(), button("重讀刻度", #selector(reread)), button("手動校正", #selector(calibrate)), gap(),
                            button("辨識文字", #selector(ocr)), bTop, button("釘住", #selector(pin)),
                            key(button("複製", #selector(copyImage)), "c"), key(button("存檔", #selector(saveImage)), "s")]
        bUp = button("往上翻", #selector(adamChanged), toggle: true); bDown = button("往下翻", #selector(adamChanged), toggle: true)
        bMirror = button("走勢一起翻", #selector(adamChanged), toggle: true)
        bTimes = NSPopUpButton(); bTimes.addItems(withTitles: ["1 倍", "2 倍", "3 倍"]); bTimes.target = self; bTimes.action = #selector(adamChanged)
        adamRow = row([NSTextField(labelWithString: "翻亞當："), bUp, bDown, bTimes, bMirror])
        status.textColor = .secondaryLabelColor; status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 翻亞當選項與狀態放同一列高度，選取時畫布不會跳動
        let last = NSView()
        for v in [adamRow, status] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false; last.addSubview(v)
            v.centerYAnchor.constraint(equalTo: last.centerYAnchor).isActive = true
        }
        last.heightAnchor.constraint(equalToConstant: 26).isActive = true
        status.leadingAnchor.constraint(equalTo: last.leadingAnchor).isActive = true
        adamRow.leadingAnchor.constraint(greaterThanOrEqualTo: status.trailingAnchor, constant: 12).isActive = true
        adamRow.trailingAnchor.constraint(equalTo: last.trailingAnchor).isActive = true

        let bar = NSStackView(views: [row(r1), row(r2), last])
        bar.orientation = .vertical; bar.alignment = .leading; bar.spacing = 7
        bar.edgeInsets = NSEdgeInsets(top: 9, left: 12, bottom: 9, right: 12)
        last.widthAnchor.constraint(equalTo: bar.widthAnchor, constant: -24).isActive = true
        let root = NSView()
        for v in [canvas, bar] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: root.topAnchor), canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor), canvas.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor), bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        bar.setContentHuggingPriority(.required, for: .vertical)
        guard let w = window else { return }
        let b = CGSize(width: max(r1.reduce(24) { $0 + $1.fittingSize.width + 5 }, 860), height: 112)
        w.contentView = root
        let scr = (NSScreen.screens.first { $0.frame.intersects(near ?? .null) } ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let img = CGSize(width: doc.size.width / doc.scale, height: doc.size.height / doc.scale)
        let k = min(1, scr.width * 0.96 / img.width, (scr.height * 0.95 - b.height - 30) / img.height)
        w.contentMinSize = CGSize(width: b.width, height: b.height + 160)
        w.setContentSize(CGSize(width: max(b.width, img.width * k), height: max(160, img.height * k) + b.height))
        var o = CGPoint(x: scr.midX - w.frame.width / 2, y: scr.midY - w.frame.height / 2)
        if let n = near { o = CGPoint(x: n.midX - w.frame.width / 2, y: n.maxY - w.frame.height + 28) }
        w.setFrameOrigin(CGPoint(x: max(scr.minX, min(o.x, scr.maxX - w.frame.width)), y: max(scr.minY, min(o.y, scr.maxY - w.frame.height))))
    }

    func refresh() {
        for (k, b) in tools { let on = k == canvas.tool; b.state = on ? .on : .off; b.bezelColor = on ? .controlAccentColor : nil }
        bUndo.isEnabled = doc.canUndo; bRedo.isEnabled = doc.canRedo; bDelete.isEnabled = canvas.selected != nil
        let s = doc.shapes.first { $0.id == canvas.selected && $0.kind == .adam }
        adamRow.isHidden = s == nil
        if let s { bUp.state = s.up ? .on : .off; bDown.state = s.down ? .on : .off; bMirror.state = s.mirror ? .on : .off; bTimes.selectItem(at: s.times - 1) }
        if let n = notice { status.stringValue = n }
        else if canvas.poly != nil { status.stringValue = "點下一個轉折，按右鍵結束（⌫ 退一點、Esc 取消）" }
        else if canvas.tool == .arrow, canvas.selected == nil { status.stringValue = "箭頭：逐點點擊畫波浪，按右鍵結束；直接拖曳則畫單一箭頭" }
        else if doc.axes.count > 1 {
            status.stringValue = "已讀到 \(doc.axes.count) 個圖的刻度，各自計價" + (gapText(doc.shapes, doc.axes).map { "　　" + $0 } ?? "")
        }
        else if let a = doc.axes.first {
            let src = a.count == 2 ? "已手動校正" : "已讀到 \(a.count) 個刻度"
            status.stringValue = "\(src)：\(formatPrice(a.low))～\(formatPrice(a.high))\(a.log ? "（對數）" : "")" + (gapText(doc.shapes, doc.axes).map { "　　" + $0 } ?? "")
        } else { status.stringValue = "沒有讀到價格刻度。要顯示價格，請按「手動校正」點兩個已知價位" }
        status.toolTip = status.stringValue
    }
    private func say(_ t: String, seconds: Double = 2.5) {
        notice = t; refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in if self?.notice == t { self?.notice = nil; self?.refresh() } }
    }
    private func readAxis() {
        notice = "正在讀取價格刻度…"
        let img = doc.image
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let a = Reader.axes(img)
            DispatchQueue.main.async {
                guard let self = self, self.picks == nil else { return }
                self.notice = nil; self.doc.axes = a; self.canvas.needsDisplay = true; self.refresh()
            }
        }
    }

    @objc private func pickTool(_ b: NSButton) { if let k = b.identifier.flatMap({ Kind(rawValue: $0.rawValue) }) { canvas.tool = k } }
    @objc private func undo() { canvas.commitText(); canvas.selected = nil; doc.undo() }
    @objc private func redo() { canvas.commitText(); canvas.selected = nil; doc.redo() }
    @objc private func remove() { canvas.deleteSelected() }
    @objc private func adamChanged() {
        if bUp.state == .off && bDown.state == .off { say("至少要選一個方向"); return }
        let (up, down, mirror, n) = (bUp.state == .on, bDown.state == .on, bMirror.state == .on, bTimes.indexOfSelectedItem + 1)
        canvas.edit { $0.up = up; $0.down = down; $0.mirror = mirror; $0.times = n }
    }
    @objc private func toggleTop() { Editor.onTop = bTop.state == .on; applyTop(); Editor.open.forEach { $0.applyTop() } }
    private func applyTop() { bTop.state = Editor.onTop ? .on : .off; window?.level = Editor.onTop ? .floating : .normal }
    @objc private func reread() { canvas.commitText(cancel: true); stopPicking(); readAxis(); refresh() }
    private func stopPicking() { picks = nil; canvas.onPick = nil; notice = nil }
    @objc private func calibrate() {
        canvas.commitText(cancel: true)
        if picks != nil { stopPicking(); refresh(); return }
        picks = []; notice = "校正：在圖上點第 1 個已知價位（再按一次「手動校正」取消）"; refresh()
        canvas.onPick = { [weak self] p in
            guard let self else { return false }
            self.canvas.askText(at: p, placeholder: "這個位置的價格") { [weak self] t in self?.picked(p, t) }
            return true
        }
    }
    private func picked(_ p: CGPoint, _ t: String) {
        guard picks != nil else { return }
        guard let v = parsePrice(t), v > 0 else { notice = "請輸入數字，例如 608.5。再點一次位置"; refresh(); return }
        picks?.append((p.x, Double(p.y), v))
        guard let k = picks, k.count == 2 else { notice = "校正：再點第 2 個價位，離第 1 個遠一點比較準"; refresh(); return }
        let old = doc.axis(at: k[0].x)
        stopPicking()
        if old != doc.axis(at: k[1].x) { say("校正失敗：兩個點要在同一個圖裡，請重來", seconds: 4) }
        else if var a = PriceAxis((k[0].y, k[0].v), (k[1].y, k[1].v), log: old?.log ?? false) {
            a.x0 = old?.x0; a.x1 = old?.x1
            if let i = doc.axes.firstIndex(where: { $0 == old }) { doc.axes[i] = a } else { doc.axes = [a] }
            canvas.needsDisplay = true; refresh() }
        else { say("校正失敗：上面的價格要比下面高，請重來", seconds: 4) }
    }
    @objc private func ocr() {
        say("辨識中…", seconds: 30)
        let img = doc.image
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let t = Reader.text(img)
            DispatchQueue.main.async { self?.notice = nil; self?.refresh(); TextPanel.show(t) }
        }
    }
    @objc private func pin() { canvas.commitText(); Store.save(doc); Pin.show(doc, at: window?.frame); window?.close() }
    @objc private func copyImage() { canvas.commitText(); Store.save(doc); say(copyToPasteboard(doc) ? "已複製" : "複製失敗") }
    @objc private func saveImage() { canvas.commitText(); Store.save(doc); exportPNG(doc, over: window) { [weak self] t in self?.say(t) } }

    func windowWillClose(_ n: Notification) {
        canvas.commitText()
        if !doc.shapes.isEmpty { Store.save(doc) }
        doc.onChange = nil
        Editor.open.removeAll { $0 === self }
    }
}

func copyToPasteboard(_ d: Document) -> Bool {
    guard let i = Renderer(doc: d).flatten(), let p = pngData(i, scale: d.scale) else { return false }
    NSPasteboard.general.clearContents()
    return NSPasteboard.general.setData(p, forType: .png)
}
func exportPNG(_ d: Document, over w: NSWindow?, done: @escaping (String) -> Void) {
    let s = NSSavePanel(); s.allowedContentTypes = [.png]; s.nameFieldStringValue = "截圖 \(d.id.prefix(15)).png"
    let finish: (NSApplication.ModalResponse) -> Void = { r in
        guard r == .OK, let u = s.url else { return }
        guard let i = Renderer(doc: d).flatten(), let p = pngData(i, scale: d.scale) else { done("存檔失敗"); return }
        do { try p.write(to: u); done("已存檔") } catch { done("存檔失敗：\(error.localizedDescription)") }
    }
    if let w { s.beginSheetModal(for: w, completionHandler: finish) } else { NSApp.activate(ignoringOtherApps: true); s.begin(completionHandler: finish) }
}

/// 辨識結果視窗。
final class TextPanel: NSObject {
    static var shared: TextPanel?
    private let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 320), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let tv = NSTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 260))
    static func show(_ t: String) {
        let p = shared ?? TextPanel(); shared = p
        p.tv.string = t.isEmpty ? "沒有辨識到文字。請框選大一點的範圍再試一次。" : t
        NSApp.activate(ignoringOtherApps: true); p.w.makeKeyAndOrderFront(nil)
    }
    override init() {
        super.init()
        w.title = "辨識結果"; w.level = .floating; w.isReleasedWhenClosed = false
        let s = NSScrollView(); s.hasVerticalScroller = true; s.documentView = tv
        tv.font = .systemFont(ofSize: 14); tv.autoresizingMask = .width; tv.isVerticallyResizable = true
        tv.maxSize = CGSize(width: 1e6, height: 1e6); tv.textContainerInset = NSSize(width: 8, height: 8)
        let b = NSButton(title: "複製文字", target: self, action: #selector(copyText)); b.bezelStyle = .rounded
        let v = NSView()
        for x in [s, b] as [NSView] { x.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(x) }
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: v.topAnchor), s.leadingAnchor.constraint(equalTo: v.leadingAnchor), s.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            b.topAnchor.constraint(equalTo: s.bottomAnchor, constant: 8), b.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12), b.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -10),
        ])
        w.contentView = v; w.setContentSize(CGSize(width: 420, height: 320)); w.center()
    }
    @objc private func copyText() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(tv.string, forType: .string) }
}
