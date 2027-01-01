import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main
enum AlbumNavigationTests {
    static func main() {
        var cal = Calendar(identifier:.gregorian)
        cal.timeZone = TimeZone(secondsFromGMT:8*3600)!
        func date(_ year:Int,_ month:Int,_ day:Int) -> Date {
            cal.date(from:DateComponents(year:year,month:month,day:day))!
        }
        let d = date(2026,1,1)
        let dates:[Date?] = [nil,d,d.addingTimeInterval(-1),d.addingTimeInterval(60),date(2026,2,1)]
        let timeline = AlbumTimeline(count:dates.count,calendar:cal) { dates[$0] }
        precondition(timeline.years.map { $0.days[0].year } == [2025,2026])
        precondition(timeline.months.flatMap(\.days).map(\.index) == [2,1,4])
        precondition(timeline.months.first?.days.first?.title == "2025年12月31日")
        precondition(timeline.years[1].days[0].contains(timeline.months[1].days[0],period:0))
        precondition(!timeline.years[1].days[0].contains(timeline.months[1].days[0],period:1))
        precondition(AlbumTimeline(count:0,calendar:cal) { _ in nil }.years.isEmpty)

        for n in 1...31 {
            let days = (1...n).map { date(2024,1,$0) }.reversed()
            let source = Array(days)
            let plan = AlbumTimeline(count:n,calendar:cal) { source[$0] }
            precondition(plan.months.filter(\.heading).count == 1)
            precondition(plan.months.flatMap(\.days).map(\.day) == Array(1...n))
            for row in plan.years+plan.months {
                for width:CGFloat in [320,375,393,430,568,852] {
                    let tiles = row.frames(width:width)
                    precondition(tiles.count == row.days.count)
                    for (i,tile) in tiles.enumerated() {
                        precondition(tile.width > 0 && tile.height > 0 && tile.minX >= 0 && tile.maxX <= width)
                        for other in tiles.dropFirst(i+1) { precondition(!tile.intersects(other)) }
                    }
                }
            }
        }

        for n in [0,1,2,11,12,1000,100000] {
            let strip = StripPosition(count:n,stride:27.01)
            precondition(strip.index(at:-92) == 0)
            precondition(strip.index(at:CGFloat(n+3)*strip.stride) == max(0,n-1))
            for i in 0..<n {
                let x = CGFloat(i)*strip.stride
                precondition(strip.index(at:x-13) == i)
                precondition(strip.target(x+13) == x)
            }
        }
        for centers:[CGFloat] in [[44,130,216],[216,130,44]] {
            for i in 0...2 {
                for j in 0...2 {
                    let x = centers[i], target = centers[j]
                    let side = AlbumPageMotion.entrance(from:x,to:target,reduced:false)
                    precondition(side == (x == target ? nil : (x < target ? .right : .left)))
                    precondition(AlbumPageMotion.entrance(from:x,to:target,reduced:true) == nil)
                }
            }
        }
        precondition(AlbumPageMotion.entrance(from:.nan,to:5,reduced:false) == nil)
        for height:CGFloat in [480,568,844,932] {
            for safeTop:CGFloat in [20,47,59] {
                for safeBottom:CGFloat in [0,34] {
                    for banner:CGFloat in [0,52] {
                        let header = safeTop+68+banner
                        let visible = AlbumVisibleArea(headerBottom:header,safeBottom:safeBottom)
                        let top = visible.clamped(-10000,contentHeight:2300,height:height)
                        let end = visible.clamped(10000,contentHeight:2300,height:height)
                        precondition(top < 0 && end > 0 && -top > header)
                        let first = visible.unobscured(CGRect(x:0,y:top,width:320,height:height))
                        let last = visible.unobscured(CGRect(x:0,y:end,width:320,height:height))
                        precondition(first.height > 0 && first.minY == 0 && last.maxY == 2300)
                        precondition(visible.clamped(10000,contentHeight:25,height:height) == top)
                    }
                }
            }
        }
        let slot = CGRect(x:-30,y:47,width:134,height:158)
        for size in [CGSize(width:720,height:1280),CGSize(width:240,height:100),CGSize(width:42,height:42)] {
            guard let rect = AlbumDockProjection.fill(size,tile:slot) else { fatalError() }
            precondition(abs(rect.midX-slot.midX)<0.001 && abs(rect.midY-slot.midY)<0.001)
            precondition(rect.insetBy(dx:-0.001,dy:-0.001).contains(slot))
            precondition(abs(rect.width/rect.height-size.width/size.height)<0.001)
        }
        precondition(AlbumDockProjection.fill(.zero,tile:slot) == nil)
        precondition(AlbumDockProjection.fill(slot.size,tile:.zero) == nil)
        print("PASS physical tab directions, reduced motion, floating header safe areas and lens crops")
        for direction in [AlbumPageMotion.Entrance.left,.right] {
            var previous:CGFloat = 0
            for step in 0...30 {
                let offsets = AlbumPageMotion.offsets(direction,elapsed:Double(step)/100,width:390)
                precondition(abs(abs(offsets.old-offsets.new)-390) < 0.001)
                precondition(abs(offsets.old) >= previous)
                precondition(direction == .left ? offsets.new <= 0 : offsets.new >= 0)
                previous = abs(offsets.old)
            }
            precondition(previous == 390)
        }
        for liquid in [false,true] {
            // Idle covers static, tap-to-switch and the entire landing animation.
            func checkGlass(_ state:AlbumDockTouch,pressed:Bool) {
                let optics = AlbumDockOptics(liquid:liquid,touch:state)
                precondition(optics.track == liquid)
                precondition(optics.slider == (liquid && pressed))
            }
            for initial in [AlbumDockTouch.holding(21),.dragging] {
                for inside in [true,false] {
                    var state = AlbumDockTouch.idle
                    checkGlass(state,pressed:false)
                    state = initial
                    checkGlass(state,pressed:true)
                    state.move(to:25)
                    checkGlass(state,pressed:true)
                    _ = state.finish(current:1,nearest:2,inside:inside)
                    checkGlass(state,pressed:false)
                    state = .holding(45)
                    state.move(to:85)
                    checkGlass(state,pressed:true)
                    _ = state.finish(current:2,nearest:0,inside:inside)
                    checkGlass(state,pressed:false)
                }
            }
        }
        for strip in [CGRect(x:0,y:0,width:258,height:64),CGRect(x:0,y:0,width:192,height:40)] {
            let slot = (strip.width-10)/3, height = strip.height-8
            for left in stride(from:CGFloat(5),through:strip.width-slot-5,by:0.25) {
                let lens = CGRect(x:left,y:4,width:slot,height:height)
                let sample = AlbumDockOptics.sampleRect(lens,in:strip,magnification:1.1)
                precondition(sample.minX >= 0 && sample.maxX <= 1 && sample.minY >= 0 && sample.maxY <= 1)
                precondition(abs(sample.midX*strip.width-lens.midX)<0.0001)
                precondition(abs(sample.midY*strip.height-lens.midY)<0.0001)
                precondition(abs(sample.width*strip.width*1.1-slot)<0.0001)
                precondition(abs(sample.height*strip.height*1.1-height)<0.0001)
            }
        }
        print("PASS continuous track, hold/drag-only optics, immediate release/cancel, centred photo and glyph crops")
        for from in 0...2 {
            for to in 0...2 {
                var touch = AlbumDockTouch.idle
                precondition(!touch.active)
                touch.move(to:150)
                precondition(!touch.active)
                touch = .holding(54)
                touch.move(to:57)
                precondition(touch.active && !touch.followsFinger)
                precondition(touch.finish(current:from,nearest:to,inside:true) == from)
                precondition(!touch.active)
                for afterHold in [false,true] {
                    for inside in [false,true] {
                        touch = afterHold ? .holding(54):.dragging
                        touch.move(to:40)
                        precondition(touch.followsFinger && touch.active)
                        let result = touch.finish(current:from,nearest:to,inside:inside)
                        precondition(result == (inside ? to:from))
                        precondition(!touch.active && !touch.followsFinger)
                        precondition(touch.finish(current:result,nearest:0,inside:true) == result)
                    }
                }
            }
        }
        print("PASS album tap, stationary hold, drag, hold-to-drag, abort and immediate release")
        for slot:CGFloat in [62,82.6667] {
            for i in 0...2 {
                let goal = CGFloat(i)*slot+slot/2
                precondition(AlbumDockMotion.duration(from:goal,to:goal,slot:slot,reduced:false) == 0)
                precondition(AlbumDockMotion.duration(from:goal+slot,to:goal,slot:slot,reduced:true) == 0)
                let small = AlbumDockMotion.duration(from:goal+slot*0.15,to:goal,slot:slot,reduced:false)
                let large = AlbumDockMotion.duration(from:goal+slot,to:goal,slot:slot,reduced:false)
                precondition(small > 0 && small < large && large < 0.27)
            }
            for x in stride(from:CGFloat(-32),through:slot*4,by:0.5) {
                let right = AlbumDockMotion.clamped(x,first:slot/2,last:slot*2.5)
                let left = AlbumDockMotion.clamped(x,first:slot*2.5,last:slot/2)
                precondition(left == right && left >= slot/2 && left <= slot*2.5)
            }
        }
        for w:CGFloat in [320,375,390,430] {
            let screen = CGRect(x:0,y:0,width:w,height:695)
            for rect in [CGRect(x:-37,y:48,width:134,height:158),CGRect(x:w-67,y:203,width:134,height:158),
                         CGRect(x:12,y:388,width:155,height:45)] {
                guard let g = AlbumCardGeometry(card:rect,viewport:screen) else { fatalError() }
                precondition(abs(g.aperture.width*g.scale-rect.width)<0.001)
                precondition(abs(g.aperture.height*g.scale-rect.height)<0.001)
                precondition(abs(screen.midX+g.offset.x-rect.midX)<0.001)
                precondition(abs(screen.midY+g.offset.y-rect.midY)<0.001)
                precondition(abs(g.radius*g.scale-21)<0.001)
            }
            precondition(AlbumCardGeometry(card:.zero,viewport:screen) == nil)
            precondition(AlbumCardGeometry(card:screen.offsetBy(dx:w+20,dy:0),viewport:screen) == nil)
        }
        print("PASS album dock landing, mirrored direction, card masks and return coordinates")
        print("PASS year/month grouping, midnight, duplicate days, mosaic geometry and filmstrip limits")
    }
}
