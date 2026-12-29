// 畫布：滑鼠畫圖、選取、拖曳微調。畫面依視窗大小等比縮放，座標換算成圖片像素。
import AppKit

final class Canvas: NSView, NSTextFieldDelegate {
    let doc: Document
    var tool: Kind = .select { didSet { commitText(); if tool != .select { selected = nil }; onState?() } }
    var selected: UUID? { didSet { needsDisplay = true; onState?() } }
    var onState: (() -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    var onPick: ((CGPoint) -> Bool)?            // 校正價格時攔截點擊；回傳 true 表示已處理
    private var drag: (shape: Shape, handle: Int?, from: CGPoint, isNew: Bool)?
    private(set) var poly: Shape?               // 逐點畫到一半的箭頭，結束後才放進 doc
    private var tip: CGPoint?                   // 游標位置，只用來預覽下一段
    private var field: NSTextField?
    private var fieldDone: ((String) -> Void)?

    init(doc: Document) { self.doc = doc; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 圖片在畫面上的位置（等比置中）。
    var fit: CGRect {
        let k = min(bounds.width / doc.size.width, bounds.height / doc.size.height)
        let s = CGSize(width: doc.size.width * k, height: doc.size.height * k)
        return CGRect(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2, width: s.width, height: s.height)
    }
    var zoom: CGFloat { fit.width / doc.size.width }
    func toImage(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - fit.minX) / zoom, y: (p.y - fit.minY) / zoom) }
    private func clamp(_ p: CGPoint) -> CGPoint { CGPoint(x: max(0, min(doc.size.width, p.x)), y: max(0, min(doc.size.height, p.y))) }

    override func draw(_ dirty: NSRect) {
        NSColor(white: 0.08, alpha: 1).setFill(); bounds.fill()
        guard let c = NSGraphicsContext.current?.cgContext, zoom > 0 else { return }
        c.saveGState(); c.clip(to: fit)
        c.translateBy(x: fit.minX, y: fit.minY); c.scaleBy(x: zoom, y: zoom)
        var e = poly; if let t = tip { e?.pts.append(t) }
        Renderer(doc: doc).draw(selected: selected, extra: e)
        c.restoreGState()
    }

    // ---- 滑鼠 ----
    override func mouseDown(with e: NSEvent) {
        let hadField = field != nil
        window?.makeFirstResponder(self)
        begin(toImage(convert(e.locationInWindow, from: nil)), double: e.clickCount == 2, hadField: hadField, shift: e.modifierFlags.contains(.shift))
        // 沒有標題列：選取工具拖圖上空白處＝移動視窗
        if tool == .select, drag == nil, selected == nil, onPick == nil, !hadField { window?.performDrag(with: e) }
    }
    override func scrollWheel(with e: NSEvent) {
        guard field == nil, drag == nil else { return }
        let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 200 : e.scrollingDeltaY / 20
        if d != 0 { onZoom?(max(-0.3, min(0.3, d))) }
    }
    override func mouseDragged(with e: NSEvent) { move(toImage(convert(e.locationInWindow, from: nil)), shift: e.modifierFlags.contains(.shift)) }
    override func mouseUp(with e: NSEvent) { end() }
    override func rightMouseDown(with e: NSEvent) { if poly != nil { finishPoly() } else { super.rightMouseDown(with: e) } }
    override func mouseMoved(with e: NSEvent) { hover(toImage(convert(e.locationInWindow, from: nil)), shift: e.modifierFlags.contains(.shift)) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow], owner: self))
    }

    // ---- 折線箭頭：點一下加一個轉折，右鍵或 Enter 結束，⌫ 退一點，Esc 取消 ----
    func hover(_ raw: CGPoint, shift: Bool = false) {
        guard let last = poly?.pts.last else { return }
        tip = straight(clamp(raw), last, shift); needsDisplay = true
    }
    private func straight(_ p: CGPoint, _ from: CGPoint, _ on: Bool) -> CGPoint {
        !on ? p : abs(p.x - from.x) > abs(p.y - from.y) ? CGPoint(x: p.x, y: from.y) : CGPoint(x: from.x, y: p.y)
    }
    func finishPoly(cancel: Bool = false) {
        guard let s = poly else { return }
        poly = nil; tip = nil; needsDisplay = true
        if !cancel, s.pts.count >= 2 { doc.checkpoint(); doc.set(doc.shapes + [s]); selected = s.id }
        onState?()
    }

    func begin(_ raw: CGPoint, double: Bool = false, hadField: Bool = false, shift: Bool = false) {
        if let last = poly?.pts.last {
            let p = straight(clamp(raw), last, shift)
            if hypot(p.x - last.x, p.y - last.y) * zoom >= 4 { poly?.pts.append(p); tip = p; needsDisplay = true; onState?() }
            return
        }
        commitText()
        guard CGRect(origin: .zero, size: doc.size).insetBy(dx: -8, dy: -8).contains(raw) else { selected = nil; return }
        let p = clamp(raw), near = 9 / zoom
        if onPick?(p) == true { return }
        if hadField, tool == .text { return }                   // 點旁邊只是結束輸入，不要再開一個
        if let s = doc.shapes.first(where: { $0.id == selected }),
           let h = Renderer.handlePoints(s, doc).firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) < near }) {
            doc.checkpoint(); drag = (s, h, p, false); return
        }
        // 選取工具可抓任何圖形；壓力／支撐工具點在現有的線上也是移動，不重複新增
        if tool == .select || tool.isLevel, let s = hit(p, near), tool == .select || s.kind.isLevel {
            selected = s.id
            if double, s.kind == .text { editText(s); return }
            doc.checkpoint(); drag = (s, nil, p, false); return
        }
        if tool == .select { selected = nil; return }
        if tool == .text { askText(at: p) { [weak self] t in self?.addText(t, at: p) }; return }
        doc.checkpoint()
        var s = Shape(kind: tool, pts: tool.isLevel || tool == .brush ? [p] : [p, p]); s.style = Styles[tool]
        if tool == .channel { s.pts.append(p) }
        doc.set(doc.shapes + [s])
        drag = (s, nil, p, true)
    }
    func move(_ raw: CGPoint, shift: Bool = false) {
        guard let d = drag else { return }
        var p = clamp(raw), s = d.shape
        let dx = p.x - d.from.x, dy = p.y - d.from.y
        if d.isNew {
            switch s.kind {
            case .resistance, .support: s.pts = [p]
            case .brush: s.pts.append(p); drag?.shape = s
            default:
                if s.kind == .channel || s.kind == .arrow { p = straight(p, d.from, shift) }      // 按住 Shift 畫水平或垂直
                s.pts[1] = p
                if s.kind == .channel { s.pts[2] = CGPoint(x: (s.pts[0].x + p.x) / 2, y: (s.pts[0].y + p.y) / 2 + 50 * doc.scale) }
                if s.kind == .adam { s.up = p.y <= d.from.y; s.down = !s.up }    // 往上拉就往上翻
            }
        } else if let h = d.handle {
            if s.kind.isLevel { s.pts[0] = p } else {
                s.pts[h] = p
                if s.kind == .channel, h < 2 {          // 拉端點時第二條線維持同樣距離
                    let o = channelOffset(d.shape), m = CGPoint(x: (s.pts[0].x + s.pts[1].x) / 2, y: (s.pts[0].y + s.pts[1].y) / 2)
                    s.pts[2] = CGPoint(x: m.x, y: m.y + o)
                }
            }
        } else { s.pts = s.pts.map { CGPoint(x: $0.x + dx, y: $0.y + dy) } }
        doc.update(s)
    }
    func end() {
        guard let d = drag else { return }
        drag = nil
        if d.isNew, let s = doc.shapes.first(where: { $0.id == d.shape.id }) {
            let w = s.box.width * zoom, h = s.box.height * zoom
            let bad: Bool
            switch s.kind {
            case .resistance, .support: bad = false
            case .brush: bad = s.pts.count < 3
            case .adam, .rect, .mosaic: bad = h < 4 || w < 4
            default: bad = max(w, h) < 4
            }
            if bad {
                doc.set(doc.shapes.filter { $0.id != s.id })
                if s.kind == .arrow { poly = Shape(kind: .arrow, pts: [s.pts[0]], style: s.style); tip = nil }      // 只點一下＝開始逐點畫
            } else { selected = s.id }
        }
        doc.dropCheckpointIfUnchanged()
        needsDisplay = true; onState?()
    }
    private func hit(_ p: CGPoint, _ near: CGFloat) -> Shape? {
        doc.shapes.reversed().first { s in
            switch s.kind {
            case .select: return false
            case .resistance, .support: let w = doc.span(at: s.pts[0].x); return abs(s.pts[0].y - p.y) < near && p.x >= w.0 && p.x <= w.1
            case .channel:
                let e = extendRight(s.pts[0], s.pts[1], to: doc.span(at: s.pts[0].x).1), o = channelOffset(s)
                return distance(p, e.0, e.1) < near || distance(CGPoint(x: p.x, y: p.y - o), e.0, e.1) < near
            case .brush, .arrow: return zip(s.pts, s.pts.dropFirst()).contains { distance(p, $0, $1) < near }
            case .rect: return s.box.insetBy(dx: -near, dy: -near).contains(p) && !s.box.insetBy(dx: near, dy: near).contains(p)
            case .adam, .mosaic: return s.box.insetBy(dx: -near, dy: -near).contains(p)
            case .text: return CGRect(origin: s.pts[0], size: Renderer(doc: doc).attributed(s).size()).insetBy(dx: -near, dy: -near).contains(p)
            }
        }
    }

    // ---- 鍵盤與編輯 ----
    override func keyDown(with e: NSEvent) {
        if poly != nil {
            switch e.keyCode {
            case 53: finishPoly(cancel: true)
            case 36, 76: finishPoly()
            case 51, 117: poly!.pts.removeLast(); if poly!.pts.isEmpty { finishPoly(cancel: true) }; needsDisplay = true
            default: super.keyDown(with: e)
            }
        }
        else if e.keyCode == 51 || e.keyCode == 117 { deleteSelected() }
        else if e.keyCode == 53 {           // 一層一層退：取消選取 → 放下工具 → 關閉視窗
            if selected != nil { selected = nil } else if tool != .select { tool = .select } else { window?.close() }
        }
        else { super.keyDown(with: e) }
    }
    func deleteSelected() {
        guard let id = selected else { return }
        doc.checkpoint(); doc.set(doc.shapes.filter { $0.id != id }); selected = nil
    }
    func edit(_ f: (inout Shape) -> Void) {
        guard var s = doc.shapes.first(where: { $0.id == selected }) else { return }
        doc.checkpoint(); f(&s); doc.update(s); doc.dropCheckpointIfUnchanged(); onState?()
    }
    /// 顏色與線條要套用的對象：選取的圖形，沒有選取就是目前的工具。
    var styleKind: Kind { doc.shapes.first { $0.id == selected }?.kind ?? tool }
    var style: Style { poly?.look ?? doc.shapes.first { $0.id == selected }?.look ?? Styles[tool] }
    /// 改選取的圖形，並記成這個工具之後的預設。
    func setStyle(_ f: (inout Style) -> Void) {
        let k = styleKind; guard k.hasColor else { return }
        var s = style; f(&s); Styles[k] = s
        if poly != nil { poly?.style = s; needsDisplay = true } else { edit { $0.style = s } }
        onState?()
    }
    func addText(_ t: String, at p: CGPoint) {
        guard !t.isEmpty else { return }
        var s = Shape(kind: .text, pts: [p]); s.text = t; s.style = Styles[.text]
        doc.checkpoint(); doc.set(doc.shapes + [s])
    }
    private func editText(_ s: Shape) {
        askText(at: s.pts[0], initial: s.text) { [weak self] t in
            self?.selected = s.id
            if t.isEmpty { self?.deleteSelected() } else { self?.edit { $0.text = t } }
        }
    }
    /// 在圖上就地輸入；Enter 或點別處完成，Esc 取消。
    func askText(at p: CGPoint, initial: String = "", placeholder: String = "輸入文字", done: @escaping (String) -> Void) {
        commitText()
        let f = NSTextField(string: initial)
        f.placeholderString = placeholder; f.font = .systemFont(ofSize: 15); f.delegate = self
        let w: CGFloat = 190
        f.frame = CGRect(x: max(0, min(bounds.width - w, fit.minX + p.x * zoom)), y: max(0, min(bounds.height - 26, fit.minY + p.y * zoom)), width: w, height: 26)
        addSubview(f); field = f; fieldDone = done
        window?.makeFirstResponder(f)
    }
    func commitText(cancel: Bool = false) {
        finishPoly()
        guard let f = field, let done = fieldDone else { return }
        field = nil; fieldDone = nil
        let t = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        window?.makeFirstResponder(self); f.removeFromSuperview()
        if !cancel { done(t) }
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) { commitText(); return true }
        if sel == #selector(NSResponder.cancelOperation(_:)) { commitText(cancel: true); return true }
        return false
    }
}
