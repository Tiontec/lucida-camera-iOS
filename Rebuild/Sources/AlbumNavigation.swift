import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// 日期卡片仅保留原数组下标，不复制照片或按天复制全部条目。
struct AlbumDay: Equatable {
    let year: Int
    let month: Int
    let day: Int
    let index: Int
    var monthTitle: String { "\(year)年\(month)月" }
    var title: String { "\(monthTitle)\(day)日" }
    var key: Int { (year * 100 + month) * 100 + day }

    init?(_ date: Date?, at index:Int, calendar:Calendar) {
        guard let date = date else { return nil }
        let parts = calendar.dateComponents([.year,.month,.day],from:date)
        guard let y = parts.year, let m = parts.month, let d = parts.day else { return nil }
        year = y; month = m; day = d; self.index = index
    }

    func contains(_ other:AlbumDay, period:Int) -> Bool {
        year == other.year && (period == 0 || (month == other.month && (period == 1 || day == other.day)))
    }
}

struct AlbumPeriodRow {
    let days: [AlbumDay]
    let annual: Bool
    let heading: Bool

    /// 年封面、单张横幅、三格拼接或上宽下三格。每行最多展示六天，长月份接续展示。
    func frames(width:CGFloat) -> [CGRect] {
        let w = max(1,width-36), gap:CGFloat = 3
        let y:CGFloat = heading ? 44 : 0
        let u = (w - 2*gap)/3, b = 2*u + gap, q = u+gap
        func box(_ x:CGFloat,_ top:CGFloat,_ width:CGFloat,_ h:CGFloat) -> CGRect {
            CGRect(x:18+x,y:y+top,width:width,height:h)
        }
        func band(_ n:Int,_ top:CGFloat) -> [CGRect] {
            let x = (w+gap)/CGFloat(n)
            return (0..<n).map { box(CGFloat($0)*x,top,x-gap,u) }
        }
        switch days.count {
        case 1: return [box(0,0,w,annual ? w*0.75 : b)]
        case 2: return band(2,0)
        case 3,5,6:
            let trio = [box(0,0,u,u),box(0,q,u,u),box(q,0,b,b)]
            return days.count == 3 ? trio : trio + band(days.count-3,2*q)
        default: return [box(0,0,w,b)] + band(3,2*q)
        }
    }
}

struct AlbumTimeline {
    var years = [AlbumPeriodRow]()
    var months = [AlbumPeriodRow]()

    init(count:Int, calendar:Calendar, date:(Int)->Date?) {
        var unique = [Int:AlbumDay]()
        for index in 0..<count {
            if let d = AlbumDay(date(index),at:index,calendar:calendar), unique[d.key] == nil { unique[d.key] = d }
        }
        let days = unique.values.sorted { $0.key < $1.key }
        for d in days.reversed() where years.last?.days.first?.year != d.year {
            years.append(AlbumPeriodRow(days:[d],annual:true,heading:false))
        }
        years.reverse()
        var start = 0
        while start < days.count {
            var end = start+1
            while end < days.count && days[start].contains(days[end],period:1) { end += 1 }
            var offset = start
            while offset < end {
                // 七天拆为 4+3，避免单独留下一个孤立的大图。
                let next = end-offset == 7 ? offset+4 : min(offset+6,end)
                months.append(AlbumPeriodRow(days:Array(days[offset..<next]),annual:false,heading:offset == start))
                offset = next
            }
            start = end
        }
    }
}

/// 用内容坐标选中最接近中线的一张，首尾都有半屏留白。
struct StripPosition {
    let count:Int
    let stride:CGFloat
    func index(at x:CGFloat) -> Int {
        min(max(0,count-1),max(0,Int((x / max(1,stride)).rounded())))
    }
    func target(_ x:CGFloat) -> CGFloat { CGFloat(index(at:x)) * stride }
}

/// A stationary hold previews the touched button. A subsequent horizontal
/// drag may commit once, using the same recognizer that owns the hold.
enum AlbumDockTouch {
    case idle, holding(CGFloat), dragging

    var active:Bool {
        if case .idle = self { return false }
        return true
    }
    var followsFinger:Bool {
        if case .dragging = self { return true }
        return false
    }
    mutating func move(to x:CGFloat) {
        if case .holding(let start) = self, abs(x-start)>8 { self = .dragging }
    }
    mutating func finish(current:Int,nearest:Int,inside:Bool) -> Int {
        let choice = followsFinger && inside ? nearest:current
        self = .idle
        return choice
    }
}

/// 底座只由用户的玻璃样式控制，临时透镜只由已识别的长按或横拖控制。
/// 普通点按、切换动画、抬手后的归位均使用 idle。
struct AlbumDockOptics {
    let track:Bool
    let slider:Bool

    init(liquid:Bool,touch:AlbumDockTouch) {
        track = liquid
        slider = liquid && touch.active
    }

    /// 局部放大的中心必须始终对准手指，不能相对整条导航栏的中心缩放。
    static func sampleRect(_ lens:CGRect,in strip:CGRect,magnification:CGFloat) -> CGRect {
        let factor = max(1,magnification)
        let w = lens.width/factor, h = lens.height/factor
        return CGRect(x:(lens.midX-w/2-strip.minX)/strip.width,
                      y:(lens.midY-h/2-strip.minY)/strip.height,
                      width:w/strip.width,height:h/strip.height)
    }
}

/// Both rows settle from the currently displayed position. At the centre this is
/// a no-op. The end targets also work with reversed button order.
enum AlbumDockMotion {
    static func clamped(_ x:CGFloat, first:CGFloat, last:CGFloat) -> CGFloat {
        min(max(first,last),max(min(first,last),x))
    }
    static func duration(from:CGFloat,to:CGFloat,slot:CGFloat,reduced:Bool) -> TimeInterval {
        let delta = abs(to-from)/max(slot,1)
        return reduced || delta < 0.008 ? 0 : min(0.265,0.086+Double(delta)*0.105)
    }
}

/// A single uniform scale plus a moving aperture. Do not squeeze the grid to
/// the aspect ratio of the card, even if the tapped cover was partly offscreen.
struct AlbumCardGeometry {
    let scale:CGFloat
    let offset:CGPoint
    let aperture:CGRect
    let radius:CGFloat

    init?(card:CGRect,viewport:CGRect) {
        guard !card.isEmpty,!viewport.isEmpty,card.intersects(viewport),
              card.width.isFinite,card.height.isFinite,viewport.width.isFinite,viewport.height.isFinite else { return nil }
        let zoom = max(card.width/viewport.width,card.height/viewport.height)
        guard zoom > 0,zoom <= 1 else { return nil }
        scale = zoom
        offset = CGPoint(x:card.midX-viewport.midX,y:card.midY-viewport.midY)
        aperture = CGRect(x:(viewport.width-card.width/zoom)/2,y:(viewport.height-card.height/zoom)/2,
                          width:card.width/zoom,height:card.height/zoom)
        radius = min(21,card.height/2)/zoom
    }
}

/// 仅底栏的主标签按屏幕中的实际顺序横移。日期和卡片另有各自的动效。
enum AlbumPageMotion {
    enum Entrance { case left, right }
    static let duration:TimeInterval = 0.3

    /// The legacy track needs the exact same easing as the content push.
    /// Invert the cubic's time coordinate and sample its distance coordinate.
    static func offsets(_ side:Entrance,elapsed:TimeInterval,width:CGFloat) -> (old:CGFloat,new:CGFloat) {
        let distance = side == .right ? width : -width
        if elapsed <= 0 { return (0,distance) }
        if elapsed >= duration { return (-distance,0) }
        func bezier(_ t:Double,_ a:Double,_ b:Double) -> Double {
            let u = 1-t
            return 3*u*u*t*a + 3*u*t*t*b + t*t*t
        }
        let time = elapsed/duration
        var lo = 0.0, hi = 1.0
        for _ in 0..<14 {
            let t = (lo+hi)/2
            if bezier(t,0.22,0.25) < time { lo = t } else { hi = t }
        }
        let delta = distance*CGFloat(bezier((lo+hi)/2,0.76,1))
        return (-delta,distance-delta)
    }

    static func entrance(from x:CGFloat, to target:CGFloat, reduced:Bool) -> Entrance? {
        guard !reduced, x.isFinite, target.isFinite, x != target else { return nil }
        return target > x ? .right : .left
    }
}

/// 沉浸式布局中，滚动内容可以穿过顶栏，但首尾必须能完全移出控件遮挡范围。
struct AlbumVisibleArea {
    let top:CGFloat
    let bottom:CGFloat
    init(headerBottom:CGFloat,safeBottom:CGFloat) {
        top = max(0,headerBottom)+4
        bottom = max(0,safeBottom)+122
    }
    func unobscured(_ bounds:CGRect) -> CGRect {
        let lo = min(bounds.maxY, bounds.minY+top)
        return CGRect(x:bounds.minX,y:lo,width:bounds.width,height:max(0,bounds.maxY-bottom-lo))
    }
    func clamped(_ offset:CGFloat,contentHeight:CGFloat,height:CGFloat) -> CGFloat {
        max(-top,min(offset,contentHeight-height+bottom))
    }
}

/// 只在导航栏的可见范围重用小图。与 UIImageView.scaleAspectFill 一样居中裁切。
enum AlbumDockProjection {
    static func fill(_ size:CGSize, tile:CGRect) -> CGRect? {
        guard size.width > 0,size.height > 0,!tile.isEmpty,
              size.width.isFinite,size.height.isFinite else { return nil }
        let scale = max(tile.width/size.width,tile.height/size.height)
        return CGRect(x:tile.midX-size.width*scale/2,y:tile.midY-size.height*scale/2,
                      width:size.width*scale,height:size.height*scale)
    }
}
