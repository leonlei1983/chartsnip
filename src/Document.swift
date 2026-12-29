// 一張截圖＋圖形＋價格刻度；含復原與本機紀錄。
import AppKit

struct Saved: Codable { var shapes: [Shape]; var axis: PriceAxis?; var axes: [PriceAxis]?; var scale: CGFloat; var date: Date }     // axis 是舊格式

final class Document {
    let image: CGImage
    let scale: CGFloat                       // 每點幾像素（一般螢幕 1、Retina 2）
    let id: String
    var date = Date()
    private(set) var shapes: [Shape] = []
    var axes: [PriceAxis] = []               // 多個圖並排時每個圖一組
    private var past: [[Shape]] = [], future: [[Shape]] = []
    var onChange: (() -> Void)?
    var size: CGSize { CGSize(width: image.width, height: image.height) }
    func axis(at x: CGFloat) -> PriceAxis? { axisAt(axes, x) }
    /// 畫在 x 的橫線該畫多寬：多個圖並排時只畫在那個圖裡。
    func span(at x: CGFloat) -> (CGFloat, CGFloat) {
        guard axes.count > 1, let a = axis(at: x) else { return (0, size.width) }
        return (CGFloat(a.x0 ?? 0), CGFloat(a.x1 ?? Double(size.width)))
    }
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    init(image: CGImage, scale: CGFloat, id: String? = nil) {
        self.image = image; self.scale = scale
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
        self.id = id ?? f.string(from: Date()) + "-" + UUID().uuidString.prefix(4)
    }
    /// 開始一次操作前呼叫，之後的 set 都算同一步。
    func checkpoint() { past.append(shapes); if past.count > 100 { past.removeFirst() }; future = [] }
    func set(_ s: [Shape]) { shapes = s; onChange?() }
    func update(_ s: Shape) { if let i = shapes.firstIndex(where: { $0.id == s.id }) { shapes[i] = s; onChange?() } }
    func dropCheckpointIfUnchanged() { if past.last == shapes { past.removeLast() } }
    func undo() { if let p = past.popLast() { future.append(shapes); set(p) } }
    func redo() { if let f = future.popLast() { past.append(shapes); set(f) } }
}

/// 每種工具上次選的顏色與線條，下次畫沿用。
enum Styles {
    static let key = "styles"
    static subscript(_ k: Kind) -> Style {
        get { UserDefaults.standard.dictionary(forKey: key)?[k.rawValue].flatMap { $0 as? Data }.flatMap { try? JSONDecoder().decode(Style.self, from: $0) } ?? .base(k) }
        set {
            var d = UserDefaults.standard.dictionary(forKey: key) ?? [:]
            d[k.rawValue] = try? JSONEncoder().encode(newValue); UserDefaults.standard.set(d, forKey: key)
        }
    }
}

/// 本機紀錄：每張一個資料夾（原圖＋可再編輯的圖形），只留最近 50 張。
enum Store {
    static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ChartSnip/History")
    static let limit = 50

    @discardableResult static func save(_ d: Document) -> Bool {
        let dir = root.appendingPathComponent(d.id)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let img = dir.appendingPathComponent("image.png")
            if !FileManager.default.fileExists(atPath: img.path) {
                guard let p = pngData(d.image, scale: d.scale) else { return false }
                try p.write(to: img, options: .atomic)
            }
            let s = Saved(shapes: d.shapes, axes: d.axes, scale: d.scale, date: d.date)
            try JSONEncoder().encode(s).write(to: dir.appendingPathComponent("shapes.json"), options: .atomic)
            for old in list().dropFirst(limit) { try? FileManager.default.removeItem(at: root.appendingPathComponent(old)) }
            return true
        } catch { return false }
    }
    static func list() -> [String] {       // 新的在前
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted(by: >)
    }
    static func load(_ id: String) -> Document? {
        let dir = root.appendingPathComponent(id)
        guard let s = try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: dir.appendingPathComponent("shapes.json"))),
              let img = loadImage(dir.appendingPathComponent("image.png")) else { return nil }
        let d = Document(image: img, scale: s.scale, id: id)
        d.date = s.date; d.axes = s.axes ?? s.axis.map { [$0] } ?? []; d.set(s.shapes)
        return d
    }
    static func clear() { try? FileManager.default.removeItem(at: root) }
}
func loadImage(_ u: URL) -> CGImage? {
    guard let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(s, 0, nil)
}
func pngData(_ i: CGImage, scale: CGFloat) -> Data? {
    let r = NSBitmapImageRep(cgImage: i)
    r.size = NSSize(width: CGFloat(i.width) / scale, height: CGFloat(i.height) / scale)
    return r.representation(using: .png, properties: [:])
}
