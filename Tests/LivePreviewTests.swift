import Foundation

@main
enum LivePreviewTests {
    static func main() throws {
        let p = StudioProfile()
        precondition(p.albumHDR)
        var display = p
        display.albumHDR = false
        let restored = try JSONDecoder().decode(StudioProfile.self,from:JSONEncoder().encode(display))
        precondition(restored.valid && !restored.albumHDR && restored.look.values.isEmpty)
        display.replaceLook(p)
        precondition(!display.albumHDR)
        display.albumHDR = true
        precondition(display == p)
        print("PASS HDR display default, plan round-trip, reset and color isolation")
        let choices = StudioProfile.choices["实况翻页预览"]!
        precondition(choices == LivePreviewMode.allCases.map { $0.title })
        precondition(LivePreviewMode(rawValue:p["实况翻页预览"]) == .second)
        for mode in LivePreviewMode.allCases {
            var profile = p
            profile["实况翻页预览"] = mode.rawValue
            let copy = try JSONDecoder().decode(StudioProfile.self,from:JSONEncoder().encode(profile))
            precondition(copy.valid && copy == profile && copy.look.values.isEmpty)
        }
        print("PASS preview setting defaults, plan round-trip, color isolation")
        let normal = LivePreviewMode.second
        precondition(normal.window(start:0,duration:3,photoTime:1.5) == 1.0..<2.0)
        precondition(LivePreviewMode.secondAndHalf.window(start:0,duration:3,photoTime:1.5) == 0.75..<2.25)
        precondition(normal.window(start:0,duration:5,photoTime:1.25) == 0.75..<1.75)
        precondition(normal.window(start:2,duration:3,photoTime:2.25) == 2.0..<3.0)
        precondition(normal.window(start:2,duration:3,photoTime:4.99) == 4.0..<5.0)
        for time:Double? in [nil, .nan, .infinity, -1, 9] {
            precondition(normal.window(start:1,duration:3,photoTime:time) == 2.0..<3.0)
        }
        for d in [0.0, -2, .infinity, .nan] {
            precondition(normal.window(start:0,duration:d,photoTime:1) == nil)
        }
        for mode in [LivePreviewMode.system,.off,.full] {
            precondition(mode.window(start:0,duration:3,photoTime:1.5) == nil)
        }
        var count = 0
        for mode in [normal,.secondAndHalf] {
            for length in [0.25,0.8,1.0,1.5,2.0,3.0,4.15,10.0,13.0] {
                for step in 0...100 {
                    let photo = Double(step)*length/100
                    let range = mode.window(start:0,duration:length,photoTime:photo)!
                    precondition(range.lowerBound >= 0 && range.upperBound <= length)
                    precondition(range.upperBound - range.lowerBound < length)
                    precondition(range.lowerBound <= photo+0.000001 && range.upperBound >= photo-0.000001)
                    count += 1
                }
            }
        }
        print("PASS centered 1s and 1.5s, nonzero start, missing marker, edge clamp, short clips:",count)
        var gate = LivePagePlayback()
        func next(_ ready:Bool = true,_ tap:Bool = false,_ mode:LivePreviewMode = .second,_ auto:Bool = true) -> LivePreviewMode? {
            gate.playback(ready:ready,tapped:tap,mode:mode,autoplay:auto)
        }
        precondition(next() == nil)
        gate.select(true)
        precondition(next(false) == nil && next() == .second)
        gate.select(true)
        precondition(next() == nil && next(true,true) == .full)
        gate.select(false)
        precondition(next(true,true) == nil)
        gate.select(true)
        precondition(next(false,true) == nil && next() == .full && next() == nil)
        gate.select(false); gate.select(true)
        precondition(next(false,true) == nil)
        gate.select(false)
        precondition(next() == nil)
        gate.select(true)
        precondition(next() == .second)
        for mode in LivePreviewMode.allCases {
            gate.select(false); gate.select(true)
            precondition(next(true,false,mode) == (mode == .off ? nil:mode))
            precondition(next(true,true,mode) == .full)
            gate.select(false); gate.select(true)
            precondition(next(true,false,mode,false) == nil && next(true,true,mode,false) == .full)
        }
        print("PASS page settling, manual override, taps during load, swipe cancellation, autoplay preferences")
    }
}
