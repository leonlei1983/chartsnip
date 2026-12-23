// ChartSnip 進入點：選單列、全域快捷鍵。
import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private let recent = NSMenu()
    private let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    private var badKeys: [String] = []

    func applicationDidFinishLaunching(_ n: Notification) {
        editMenu()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "crop", accessibilityDescription: "截圖")
        hotKeys()
        let m = NSMenu()
        func add(_ t: String, _ a: Selector, _ k: String = "") {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = [.control, .option]; i.target = self; m.addItem(i)
        }
        for k in badKeys { let i = NSMenuItem(title: "快捷鍵 \(k) 已被其他程式占用", action: nil, keyEquivalent: ""); m.addItem(i) }
        add("框選截圖", #selector(snip), "a"); add("釘住剪貼簿圖片", #selector(pinClipboard), "v")
        add("隱藏／顯示所有貼圖", #selector(togglePins)); add("關閉所有貼圖", #selector(closePins)); m.addItem(.separator())
        let r = NSMenuItem(title: "最近的截圖", action: nil, keyEquivalent: ""); r.submenu = recent; recent.delegate = self; m.addItem(r)
        m.addItem(.separator()); add("結束", #selector(quit))
        item.menu = m
        Reader.warmUp()
        signal(SIGTERM, SIG_IGN)                // 更新安裝時先存好畫到一半的圖再結束
        term.setEventHandler { NSApp.terminate(nil) }; term.resume()
    }
    /// 沒有主選單時，文字欄位的複製貼上快捷鍵不會動。
    private func editMenu() {
        let main = NSMenu(), i = NSMenuItem(), e = NSMenu(title: "編輯")
        e.addItem(withTitle: "剪下", action: #selector(NSText.cut(_:)), keyEquivalent: "x"); e.addItem(withTitle: "複製", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        e.addItem(withTitle: "貼上", action: #selector(NSText.paste(_:)), keyEquivalent: "v"); e.addItem(withTitle: "全選", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        e.addItem(withTitle: "關閉視窗", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        i.submenu = e; main.addItem(i); NSApp.mainMenu = main
    }
    private func hotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, e, _ in
            var id = EventHotKeyID()
            GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let n = id.id
            DispatchQueue.main.async { let d = NSApp.delegate as? AppDelegate; if n == 1 { d?.snip() } else if n == Overlay.escID { Overlay.dismiss() } else { d?.pinClipboard() } }
            return noErr
        }, 1, &spec, nil, nil)
        for (n, k, t) in [(1, kVK_ANSI_A, "⌃⌥A"), (2, kVK_ANSI_V, "⌃⌥V")] {
            var ref: EventHotKeyRef?
            let s = RegisterEventHotKey(UInt32(k), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4353_4E50, id: UInt32(n)), GetApplicationEventTarget(), 0, &ref)
            if s != noErr { badKeys.append(t) }
        }
    }
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let ids = Store.list().prefix(10)
        if ids.isEmpty { m.addItem(NSMenuItem(title: "還沒有截圖", action: nil, keyEquivalent: "")); return }
        for id in ids {
            let c = Array(id)                       // yyyyMMdd-HHmmss-xxxx
            let t = c.count >= 13 ? "\(String(c[4..<6]))/\(String(c[6..<8])) \(String(c[9..<11])):\(String(c[11..<13]))" : id
            let i = NSMenuItem(title: t, action: #selector(openRecent(_:)), keyEquivalent: ""); i.target = self; i.representedObject = id; m.addItem(i)
        }
        m.addItem(.separator())
        let i = NSMenuItem(title: "清除所有紀錄…", action: #selector(clearRecent), keyEquivalent: ""); i.target = self; m.addItem(i)
    }
    @objc func snip() { Capture.start() }
    @objc func pinClipboard() {
        guard let i = NSImage(pasteboard: .general), let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil) else { NSSound.beep(); return }
        Pin.show(Document(image: c, scale: max(1, CGFloat(c.width) / max(1, i.size.width))))
    }
    @objc func togglePins() { Pin.toggleAll() }
    @objc func closePins() { Pin.closeAll() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func openRecent(_ i: NSMenuItem) { if let id = i.representedObject as? String, let d = Store.load(id) { Editor.show(d) } else { NSSound.beep() } }
    @objc func clearRecent() {
        let a = NSAlert(); a.messageText = "清除所有截圖紀錄？"; a.informativeText = "會刪除本機保存的最近截圖和畫線，不影響你另外存檔的圖片。無法復原。"
        a.addButton(withTitle: "取消"); a.addButton(withTitle: "清除")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertSecondButtonReturn { Store.clear() }
    }
    func applicationWillTerminate(_ n: Notification) { Editor.open.forEach { $0.canvas.commitText(); if !$0.doc.shapes.isEmpty { Store.save($0.doc) } } }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
