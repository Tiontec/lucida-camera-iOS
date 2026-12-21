import Foundation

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
