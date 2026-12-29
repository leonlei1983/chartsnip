// 資料模型與純計算：圖形、價格刻度、翻亞當、手繪修順。不碰畫面，可單獨測試。
import CoreGraphics
import Foundation

enum Kind: String, Codable, CaseIterable {
    case select, resistance, support, channel, adam, brush, rect, arrow, text, mosaic
    var title: String {
        switch self {
        case .select: return "選取"
        case .resistance: return "壓力"
        case .support: return "支撐"
        case .channel: return "通道"
        case .adam: return "翻亞當"
        case .brush: return "手繪"
        case .rect: return "方框"
        case .arrow: return "箭頭"
        case .text: return "文字"
        case .mosaic: return "馬賽克"
        }
    }
    var isLevel: Bool { self == .resistance || self == .support }
    var hasColor: Bool { self != .select && self != .mosaic }
    var hasLine: Bool { hasColor && self != .text }
}

enum Dash: String, Codable, CaseIterable {
    case solid, dash, dot, dashdot
    var title: String {
        switch self {
        case .solid: return "實線"
        case .dash: return "虛線"
        case .dot: return "點線"
        case .dashdot: return "點虛線"
        }
    }
    var round: Bool { self != .dash }
    /// 畫一段、空一段的長度（點）。圓頭會往兩端各多出半個線寬，所以空隙要跟著線寬放大。
    func pattern(_ w: CGFloat) -> [CGFloat] {
        let gap = max(4, w * 2.2)
        switch self {
        case .solid: return []
        case .dash: return [max(6, w * 3), max(4, w * 2)]
        case .dot: return [0, gap]
        case .dashdot: return [max(7, w * 3), gap, 0, gap]
        }
    }
}

/// 線的外觀。width 單位是點，color 是 0xRRGGBB。
struct Style: Codable, Equatable {
    var color: Int, width: CGFloat, dash = Dash.solid
    static let colors: [(name: String, hex: Int)] = [("紅", 0xFF5E57), ("橘", 0xF5A624), ("黃", 0xFFE14D), ("綠", 0x2EBF70), ("藍", 0x4D9EFF), ("紫", 0xB87AFF), ("白", 0xFFFFFF), ("黑", 0x111111)]
    static let widths: [CGFloat] = [1, 1.5, 2, 2.5, 3, 4, 6]
    /// 每種工具原本的樣子。
    static func base(_ k: Kind) -> Style {
        switch k {
        case .resistance: return Style(color: 0xFF5E57, width: 2)
        case .support: return Style(color: 0x2EBF70, width: 2)
        case .channel: return Style(color: 0x4D9EFF, width: 2)
        case .adam: return Style(color: 0xB87AFF, width: 2)
        default: return Style(color: 0xF5A624, width: 2.5)
        }
    }
    /// 亮度 0～1，用來決定上面的字要黑還是白。
    var luma: Double { (0.299 * Double(color >> 16 & 255) + 0.587 * Double(color >> 8 & 255) + 0.114 * Double(color & 255)) / 255 }
}

/// 座標一律是圖片像素，左上角為原點。
struct Shape: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: Kind
    var pts: [CGPoint]
    var text = ""
    var up = true, down = false      // 翻亞當方向
    var times = 1                    // 翻幾倍
    var mirror = false               // 是否把走勢圖也翻過去
    var style: Style?                // 舊紀錄沒有這欄，沿用工具原本的樣子
    var look: Style { style ?? .base(kind) }
    var box: CGRect {
        guard let a = pts.first, let b = pts.dropFirst().first else { return .zero }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

/// 價格刻度：f(價格) = a + b·y。對數刻度時 f 是 ln。
struct PriceAxis: Codable, Equatable {
    var a: Double, b: Double, log: Bool
    var count: Int, low: Double, high: Double     // 讀到幾個刻度與範圍；手動校正時 count = 2
    var x0: Double?, x1: Double?                  // 一張截圖有多個圖並排時，這個刻度管的左右範圍
    func price(_ y: CGFloat) -> Double { let v = a + b * Double(y); return log ? exp(v) : v }

    /// 兩點校正。
    init?(_ p: (y: Double, v: Double), _ q: (y: Double, v: Double), log: Bool = false) {
        guard abs(p.y - q.y) >= 1, p.v > 0, q.v > 0, (p.v > q.v) == (p.y < q.y), p.v != q.v else { return nil }
        let (f, g) = log ? (Foundation.log(p.v), Foundation.log(q.v)) : (p.v, q.v)
        b = (g - f) / (q.y - p.y); a = f - b * p.y
        self.log = log; count = 2; low = min(p.v, q.v); high = max(p.v, q.v)
    }

    /// 從辨識到的數字找出價格刻度：同一直欄、越上面越大、間距一致，取符合最多的一組。
    static func detect(_ marks: [Mark], width: Double) -> PriceAxis? {
        var best: (axis: PriceAxis, err: Double)?
        for useLog in [false, true] {
            for i in marks.indices {
                for j in marks.indices where j > i {
                    let p = marks[i], q = marks[j]
                    guard aligned(p, q, width), abs(p.y - q.y) > 12,
                          let line = PriceAxis((p.y, p.v), (q.y, q.v), log: useLog) else { continue }
                    let f = { (v: Double) in useLog ? Foundation.log(v) : v }
                    let fit = marks.filter { aligned($0, p, width) && $0.v > 0 && abs((f($0.v) - line.a) / line.b - $0.y) < 3 }
                    guard Set(fit.map(\.v)).count >= 3 else { continue }
                    // 最小平方法
                    let n = Double(fit.count), my = fit.map(\.y).reduce(0, +) / n, mv = fit.map { f($0.v) }.reduce(0, +) / n
                    let sxx = fit.map { ($0.y - my) * ($0.y - my) }.reduce(0, +)
                    var ax = line
                    ax.b = fit.map { ($0.y - my) * (f($0.v) - mv) }.reduce(0, +) / sxx
                    ax.a = mv - ax.b * my
                    ax.count = fit.count; ax.low = fit.map(\.v).min()!; ax.high = fit.map(\.v).max()!
                    let err = fit.map { abs((f($0.v) - ax.a) / ax.b - $0.y) }.reduce(0, +) / n
                    // 對數要明顯比較準才採用
                    if let c = best {
                        let better = useLog && !c.axis.log
                            ? ax.count > c.axis.count || (ax.count == c.axis.count && ax.count >= 4 && err < c.err * 0.5 && c.err > 0.8)
                            : ax.count > c.axis.count || (ax.count == c.axis.count && err < c.err)
                        if !better { continue }
                    }
                    best = (ax, err)
                }
            }
        }
        return best?.axis
    }
    fileprivate static func aligned(_ p: Mark, _ q: Mark, _ w: Double) -> Bool {
        let t = max(6, w * 0.012)
        return abs(p.minX - q.minX) < t || abs(p.maxX - q.maxX) < t
    }
}
struct Mark { var v: Double, y: Double, minX: Double, maxX: Double }

/// 找出圖上每一欄刻度（多個圖並排就有多組），由左到右。lines(x0, x1)＝這段範圍內橫向格線的 y。
func detectAxes(_ marks: [Mark], width: Double, lines: (Double, Double) -> [Double]) -> [PriceAxis] {
    var left = marks, found: [(axis: PriceAxis, minX: Double, maxX: Double)] = []
    while found.count < 8 {
        var col: [Mark] = [], ax: PriceAxis?
        if let g = PriceAxis.gridColumn(left, width) {
            // 格線從左邊相鄰的那個圖右緣開始找；相鄰的圖不一定已經處理過，所以從原始數字欄找
            let from = PriceAxis.columnsLeft(of: g.minX, marks, width)
            ax = PriceAxis.snapped(g, lines(from, g.minX - 2))
            if ax != nil { col = g.marks }
        }
        if ax == nil, let d = PriceAxis.detect(left, width: width) {          // 沒有格線可對：用數字位置
            ax = d
            col = left.filter { $0.v >= d.low && $0.v <= d.high && abs(d.price($0.y) - $0.v) <= abs(d.price($0.y + 3) - d.price($0.y)) * 1.01 }
        }
        guard let a = ax, let lo = col.map(\.minX).min(), let hi = col.map(\.maxX).max() else { break }
        found.append((a, lo, hi))
        left.removeAll { $0.maxX > lo && $0.minX < hi }                       // 同一欄下面的成交量、KD 不再算
    }
    found.sort { $0.maxX < $1.maxX }
    guard found.count > 1 else { return found.map(\.axis) }
    return found.indices.map { i in
        var a = found[i].axis
        a.x0 = i == 0 ? 0 : found[i - 1].maxX; a.x1 = i == found.count - 1 ? width : found[i].maxX
        return a
    }
}
struct GridColumn { var top: Mark, step: Double, gap: Double, marks: [Mark], minX: Double }
extension PriceAxis {
    /// 等差的一欄數字：同一直欄、每格差一樣多、位置大致等距（容許數字沒有對齊格線）。
    static func gridColumn(_ marks: [Mark], _ w: Double) -> GridColumn? {
        var best: GridColumn?, bestErr = 0.0, bestScore = 0.0
        for p in marks { for q in marks where p.v > q.v && q.y - p.y >= 15 && aligned(p, q, w) { for m in 1...4 {
            let d = (p.v - q.v) / Double(m), s = (q.y - p.y) / Double(m)
            guard s >= 15 else { break }
            let hit = marks.filter { x in
                let k = (p.v - x.v) / d
                return aligned(p, x, w) && k > -0.03 && k < 15 && abs(k - k.rounded()) < 0.006 && abs(p.y + k.rounded() * s - x.y) < min(12, s * 0.2)
            }
            guard Set(hit.map(\.v)).count >= 3 else { continue }
            // 刻度是精確等差；放寬會把「目前價」誤認成一格。空格越多越可疑
            let slots = Int(((p.v - hit.map(\.v).min()!) / d).rounded()) + 1, score = Double(hit.count) - 0.5 * Double(slots - Set(hit.map(\.v)).count)
            let err = hit.map { abs(p.y + (p.v - $0.v) / d * s - $0.y) }.reduce(0, +) / Double(hit.count)
            if best != nil, score < bestScore || (score == bestScore && err >= bestErr) { continue }
            bestScore = score
            best = GridColumn(top: p, step: d, gap: s, marks: hit, minX: hit.map(\.minX).min()!); bestErr = err
        } } }
        return best
    }
    /// 左邊最近一欄刻度的右緣；沒有就是 0。
    static func columnsLeft(of x: Double, _ marks: [Mark], _ w: Double) -> Double {
        var rest = marks.filter { $0.maxX < x - 40 }, edge = 0.0
        while let g = gridColumn(rest, w) {
            let hi = g.marks.map(\.maxX).max()!
            edge = max(edge, hi); rest.removeAll { $0.maxX > g.minX && $0.minX < hi }
        }
        return edge
    }
    /// 看盤軟體常把數字往內擠，數字中心不等於價位；改用等距的格線定位，至少要對上 3 條。
    static func snapped(_ g: GridColumn, _ lines: [Double]) -> PriceAxis? {
        let lo = g.marks.map(\.v).min()!
        let n = Int(((g.top.v - lo) / g.step).rounded()), tol = min(12, g.gap * 0.2)
        var best: (score: Int, err: Double, a: Double, s: Double)?
        for i in 0..<n { for j in (i + 1)...n {
            for p in lines where abs(p - g.top.y - Double(i) * g.gap) < tol { for q in lines where abs(q - g.top.y - Double(j) * g.gap) < tol {
                let s = (q - p) / Double(j - i), a = p - Double(i) * s
                let on = (0...n).compactMap { k in lines.min { abs($0 - a - Double(k) * s) < abs($1 - a - Double(k) * s) }.flatMap { abs($0 - a - Double(k) * s) <= 1.2 ? $0 : nil } }
                guard on.count >= 3, s > 0 else { continue }
                // 中間多出來、對不上的線越多越可疑（例如把圖框當成格線）
                let score = on.count - lines.filter { $0 > on.first! && $0 < on.last! && !on.contains($0) }.count
                let miss = on.map { x in abs(x - a - ((x - a) / s).rounded() * s) }.reduce(0, +)       // 等距程度優先，再看離數字多遠
                let err = miss * 20 + g.marks.map { abs(a + (g.top.v - $0.v) / g.step * s - $0.y) }.reduce(0, +)
                if let b = best, score < b.score || (score == b.score && err >= b.err) { continue }
                best = (score, err, a, s)
            } }
        } }
        guard let b = best, b.score >= 1,
              var ax = PriceAxis((b.a, g.top.v), (b.a + (g.top.v - lo) / g.step * b.s, lo)) else { return nil }
        ax.count = Set(g.marks.map(\.v)).count
        return ax
    }
}
/// x 位置歸哪個圖的刻度管。
func axisAt(_ axes: [PriceAxis], _ x: CGFloat) -> PriceAxis? {
    axes.count < 2 ? axes.first : axes.first { Double(x) < ($0.x1 ?? .infinity) } ?? axes.last
}

/// 刻度文字 → 數字。百分比、日期、時間、有單位的不算。
func parsePrice(_ s: String) -> Double? {
    let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
    guard t.range(of: #"^\d{1,7}(\.\d{1,4})?$"#, options: .regularExpression) != nil else { return nil }
    return Double(t)
}
func formatPrice(_ v: Double) -> String {
    let d = v >= 1000 ? 0 : v >= 100 ? 1 : 2
    return String(format: "%.\(d)f", v)
}

/// 翻亞當：把區間原樣往上或往下疊。回傳每一翻的框與目標位置。
struct AdamTarget { var rect: CGRect, y: CGFloat, up: Bool, n: Int }
func adamTargets(_ s: Shape) -> [AdamTarget] {
    let r = s.box
    guard r.height > 0 else { return [] }
    var out: [AdamTarget] = []
    for n in 1...max(1, min(3, s.times)) {
        let d = r.height * CGFloat(n)
        if s.up { out.append(AdamTarget(rect: r.offsetBy(dx: 0, dy: -d), y: r.minY - d, up: true, n: n)) }
        if s.down { out.append(AdamTarget(rect: r.offsetBy(dx: 0, dy: d), y: r.maxY + d, up: false, n: n)) }
    }
    return out
}

/// 手繪修順：先去掉抖動的近點，再切角兩次。
func smoothPath(_ p: [CGPoint], minStep: CGFloat) -> [CGPoint] {
    guard p.count > 2, let first = p.first, let last = p.last else { return p }
    var q = [first]
    for x in p.dropFirst().dropLast() where hypot(x.x - q.last!.x, x.y - q.last!.y) >= minStep { q.append(x) }
    q.append(last)
    for _ in 0..<2 where q.count > 2 {
        var r = [q[0]]
        for (a, b) in zip(q, q.dropFirst()) {
            r.append(CGPoint(x: a.x * 0.75 + b.x * 0.25, y: a.y * 0.75 + b.y * 0.25))
            r.append(CGPoint(x: a.x * 0.25 + b.x * 0.75, y: a.y * 0.25 + b.y * 0.75))
        }
        r.append(q.last!); q = r
    }
    return q
}

func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y, l = dx * dx + dy * dy
    let t = l == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l))
    return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
}
/// 從 a 經過 b 往右延伸到圖片右緣（垂直線不延伸）。
func extendRight(_ p: CGPoint, _ q: CGPoint, to width: CGFloat) -> (CGPoint, CGPoint) {
    let (a, b) = p.x <= q.x ? (p, q) : (q, p)
    guard b.x - a.x > 1 else { return (a, b) }
    let k = (b.y - a.y) / (b.x - a.x)
    return (a, CGPoint(x: max(width, b.x), y: a.y + k * (max(width, b.x) - a.x)))
}

/// 最近的一組壓力與支撐差多少（只比同一個圖裡的）。
func gapText(_ shapes: [Shape], _ axes: [PriceAxis]) -> String? {
    var best: (hi: Double, lo: Double)?
    for r in shapes where r.kind == .resistance { for s in shapes where s.kind == .support {
        guard let a = axisAt(axes, r.pts[0].x), a == axisAt(axes, s.pts[0].x) else { continue }
        let hi = a.price(r.pts[0].y), lo = a.price(s.pts[0].y)
        if lo > 0, lo < hi, best == nil || hi - lo < best!.hi - best!.lo { best = (hi, lo) }
    } }
    guard let m = best else { return nil }
    return String(format: "壓力 %@ 比支撐 %@ 高 %.1f%%", formatPrice(m.hi), formatPrice(m.lo), (m.hi / m.lo - 1) * 100)
}
