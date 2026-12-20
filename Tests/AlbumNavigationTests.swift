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
        print("PASS year/month grouping, midnight, duplicate days, mosaic geometry and filmstrip limits")
    }
}
