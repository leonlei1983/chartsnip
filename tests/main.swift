// 純計算測試：價格刻度、翻亞當、格線定位、延伸線。
import CoreGraphics
import Foundation
var bad = 0, good = 0
func check(_ ok: Bool, _ n: String) { if ok { good += 1 } else { bad += 1; print("❌ \(n)") } }
func near(_ a: Double, _ b: Double, _ e: Double = 0.01) -> Bool { abs(a - b) < e }
func mark(_ v: Double, _ y: Double, _ x: Double = 600) -> Mark { Mark(v: v, y: y, minX: x, maxX: x + 40) }
let col = [mark(620, 68), mark(600, 124), mark(580, 180), mark(560, 236), mark(540, 292)]
var ax = PriceAxis.detect(col, width: 640)!
check(ax.count == 5 && !ax.log && near(ax.price(180), 580), "線性刻度")
ax = PriceAxis.detect(col + [mark(571.2, 30, 40), mark(9999, 100, 300), mark(5000, 320), mark(2500, 345)], width: 640)!
check(ax.count == 5 && near(ax.price(124), 600), "忽略成交量與雜訊數字")
ax = PriceAxis.detect(col + [mark(595, 138)], width: 640)!
check(ax.count == 6, "目前價標籤也算刻度")
let lg = [100.0, 125, 150, 200, 250, 300].map { mark($0, 400 - 300 * log($0 / 100)) }
ax = PriceAxis.detect(lg, width: 640)!
check(ax.log && near(ax.price(400 - 300 * log(1.75)), 175, 0.1), "對數刻度")
check(PriceAxis.detect([mark(1, 10), mark(2, 60), mark(3, 110)], width: 640) == nil, "越下面越大不是價格軸")
check(PriceAxis.detect([mark(600, 124), mark(580, 180)], width: 640) == nil, "兩個刻度不足以自動判定")
let man = PriceAxis((100, 600), (200, 500))!
check(near(man.price(150), 550), "兩點校正"); check(PriceAxis((100, 500), (200, 600)) == nil, "上下顛倒的校正要拒絕")
check(parsePrice("1,234.5") == 1234.5 && parsePrice("12/23") == nil && parsePrice("3.5%") == nil && parsePrice("13:30") == nil && parsePrice("-5") == nil, "數字解析")
var s = Shape(kind: .adam, pts: [CGPoint(x: 10, y: 200), CGPoint(x: 90, y: 150)])   // 價格 500...550
var t = adamTargets(s)
check(t.count == 1 && near(man.price(t[0].y), 600) && t[0].rect == CGRect(x: 10, y: 100, width: 80, height: 50), "往上翻：550 + 50 = 600")
s.down = true; s.times = 2; t = adamTargets(s)
check(t.count == 4 && near(man.price(t[1].y), 450) && near(man.price(t[2].y), 650) && near(man.price(t[3].y), 400), "往下翻與兩倍")
let e = extendRight(CGPoint(x: 100, y: 50), CGPoint(x: 0, y: 100), to: 300)
check(e.0.x == 0 && e.1 == CGPoint(x: 300, y: -50), "反向畫也往右延伸")
let sm = smoothPath([CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 20, y: 0), CGPoint(x: 40, y: 20)], minStep: 4)
check(sm.first == .zero && sm.last == CGPoint(x: 40, y: 20), "修順保留頭尾")
let g = gapText([Shape(kind: .resistance, pts: [CGPoint(x: 0, y: 100)]), Shape(kind: .support, pts: [CGPoint(x: 0, y: 200)])], [man])
check(g == "壓力 600.0 比支撐 500.0 高 20.0%", "壓力支撐距離")
// 數字往內擠、沒對齊格線（常見於看盤軟體）：格線 119/219/319/419，圖框 110/528，現價線 368
let off = [mark(42572, 119), mark(40632, 217), mark(38692, 322.6), mark(37741, 369.6), mark(36751, 426.5), mark(34811, 524.4), mark(79171, 601), mark(59378, 614)]
var many = detectAxes(off, width: 640) { _, _ in [110.5, 219.5, 319.5, 368.5, 419.5, 528.5] }
check(many.count == 1 && near(many[0].price(519.5), 34811, 3) && near(many[0].price(368.5), 37741, 3), "改用格線定位，不受數字位置影響")
many = detectAxes(off, width: 640) { _, _ in [] }
check(many.count <= 1, "沒有格線時退回數字位置")
// 三個圖並排，各有自己的刻度
func panel(_ x: Double, _ v: [Double]) -> [Mark] { zip(v, [113.8, 154.7, 201.6, 289.4]).map { mark($0.0, $0.1, x) } }
many = detectAxes(panel(310, [50265, 43209, 36152, 22040]) + panel(680, [50265, 46128, 41990, 33716]) + panel(1050, [40072, 39370, 38668, 37265]), width: 1104) { _, _ in [106.5, 158.5, 200.5, 242.5, 295.5] }
check(many.count == 3 && near(axisAt(many, 100)!.price(242.5), 29096, 5) && near(axisAt(many, 500)!.price(242.5), 37853, 5) && near(axisAt(many, 900)!.price(242.5), 37966, 5), "並排三個圖各自計價")
check(gapText([Shape(kind: .resistance, pts: [CGPoint(x: 100, y: 150)]), Shape(kind: .support, pts: [CGPoint(x: 900, y: 200)])], many) == nil, "不同圖的壓力支撐不互比")
// 0.2.0 的紀錄沒有 style 欄位，要能打開而且長得一樣
let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"support","pts":[[10,20]],"text":"","up":true,"down":false,"times":1,"mirror":false}]"#
let back = try? JSONDecoder().decode([Shape].self, from: Data(old.utf8))
check(back?.first?.style == nil && back?.first?.look == .base(.support), "舊紀錄可以打開，沿用原本樣子")
check(Kind.allCases.allSatisfy { k in Style.colors.contains { $0.hex == Style.base(k).color } && Style.widths.contains(Style.base(k).width) }, "各工具的預設都在選單裡")
print("Tests: \(good) passed, \(bad) failed"); exit(bad == 0 ? 0 : 1)
