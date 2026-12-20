import Foundation

struct NightBalance {
    let dark:Double
    let bright:Double
    var ev:Double { dark*0.12-min(0.38,bright*0.8) }
    var shadow:Double { dark*0.31 }
    var highlight:Double { max(0.42,0.84-bright) }
    init(rgba:[UInt8]) {
        let count = rgba.count/4
        guard count > 0 else { dark = 0; bright = 0; return }
        var sum = 0, highlights = 0
        for i in stride(from:0,to:count*4,by:4) {
            let luma = (Int(rgba[i])*54 + Int(rgba[i+1])*183 + Int(rgba[i+2])*19) >> 8
            sum += luma
            if luma >= 208 { highlights += 1 }
        }
        let meanLuma = Double(sum)/(Double(count)*255)
        bright = Double(highlights)/Double(count)
        dark = max(0,min(1,(0.49-meanLuma)/0.38))*max(0,1-bright*2)
    }
}
