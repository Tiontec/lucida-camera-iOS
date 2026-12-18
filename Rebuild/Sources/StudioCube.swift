import Foundation

struct StudioCube {
    let profile:StudioProfile
    private let hue:[(Double,Double,Double)]
    private let curves:[[Double]]
    private let ref:[Double]
    private let contrast,skin,boost:Double
    private let centers:[Double] = [0,30,60,120,180,240,275,315,360]
    init(_ p:StudioProfile) {
        profile = p
        hue = (StudioProfile.hues+["红"]).map { name in
            (Double(p[name+"色相"])*0.3,Double(p[name+"饱和度"])/100,Double(p[name+"明度"])/200)
        }
        curves = StudioProfile.channels.map { name in
            [0,0.25+Double(p[name+"暗部"])/200,0.5+Double(p[name+"中间调"])/200,0.75+Double(p[name+"亮部"])/200,1]
        }
        let amount = Double(p["参考浓度"])/100
        ref = ["红偏移","绿偏移","蓝偏移"].map { Double(p[$0])/250*amount }
        contrast = 1+Double(p["明暗对比"])/120*amount
        skin = Double(p["肤色保护"])/100
        boost = Double(p["动态范围"])/100
    }
    private func curve(_ x:Double,_ i:Int)->Double {
        let k = min(4,max(0,x*4)),lo = min(3,Int(k))
        return curves[i][lo]+(curves[i][lo+1]-curves[i][lo])*(k-Double(lo))
    }
    func rgb(_ r:Double,_ g:Double,_ b:Double)->[Float] {
        let hi = max(r,g,b),lo = min(r,g,b),delta = hi-lo
        var h = 0.0,l = (hi+lo)/2
        var sat = delta > 0 ? delta/max(0.00001,1-abs(2*l-1)):0
        if delta > 0 {
            if r == hi { h = (g-b)/delta } else if g == hi { h = 2+(b-r)/delta } else { h = 4+(r-g)/delta }
            h *= 60; if h < 0 { h += 360 }
        }
        let protect = skin*max(0,1-abs(27-h)/26)*min(1,sat*4)
        let i = (1...8).first { h <= centers[$0] } ?? 8
        let t = (h-centers[i-1])/(centers[i]-centers[i-1])
        let a = hue[i-1],c = hue[i]
        if delta > 0 {
            h += a.0+(c.0-a.0)*t
            l += (a.2+(c.2-a.2)*t)*min(1,sat*5)*min(1,delta*8)
            sat = min(1,max(0,sat*(1+a.1+(c.1-a.1)*t)))
        }
        h = (h+360).truncatingRemainder(dividingBy:360)
        l = min(1,max(0,l))
        let chroma = (1-abs(2*l-1))*sat
        let x = chroma*(1-abs((h/60).truncatingRemainder(dividingBy:2)-1))
        let base = l-chroma/2
        let color:[[Double]] = [[chroma,x,0],[x,chroma,0],[0,chroma,x],[0,x,chroma],[x,0,chroma],[chroma,0,x]]
        let row = color[min(5,Int(h/60))],source = [r,g,b]
        var out = [Float]()
        for ch in 0..<3 {
            var v = curve(curve(base+row[ch],0),ch+1)
            v += boost*0.55*v*(1-v)*(1-2*v)
            v = (v-0.5)*contrast+0.5+ref[ch]
            v += (source[ch]-v)*protect
            out.append(Float(min(1,max(0,v))))
        }
        return out
    }
    func table(_ n:Int)->Data {
        var bytes = [Float](); bytes.reserveCapacity(n*n*n*4)
        let m = Double(n-1)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            bytes += rgb(Double(r)/m,Double(g)/m,Double(b)/m)
            bytes.append(1)
        }}}
        return bytes.withUnsafeBytes { Data($0) }
    }
}
