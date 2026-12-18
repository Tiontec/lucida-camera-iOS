import Foundation

// 仅用于独立运行 PanoStitcher，不链接依赖 UIKit 的 PanoStore。
enum PanoError: Error { case message(String) }

@main
enum PanoGuideTests {
    static func pose(_ yaw: Double, _ pitch: Double) -> [Float] {
        let c = cos(yaw), s = sin(yaw), u = cos(pitch), v = sin(pitch)
        return [c, -s*v, -s*u, 0, u, -v, s, c*v, c*u].map { Float($0) }
    }

    static func alignment() throws {
        let fov = 72.0, w = 240,h = 320
        let tanL = tan(fov*Double.pi/360)
        func frame(_ actual:Double,_ offset:Double) -> PanoShot {
            var pixels = [UInt8](repeating:255,count:w*h*4)
            for j in 0..<h {
                for i in 0..<w {
                    let x = (Double(i)/Double(w-1)*2-1)*tanL*0.75
                    let y = (1-Double(j)/Double(h-1)*2)*tanL
                    let lon = actual+atan(x), lat = atan(y/sqrt(1+x*x))
                    let u = sin(lon*93+lat*29)+cos(lon*39-lat*81)
                    let v = sin(lon*144-lat*63)*cos(lat*126+lon*43)
                    let value = UInt8(128+33*u+44*v)
                    for c in 0..<3 { pixels[(j*w+i)*4+c] = value }
                }
            }
            return PanoShot(w:w,h:h,rgba:pixels,R:pose(actual+offset,0))
        }
        let error = 1.5*Double.pi/180
        let shots = [frame(0,0),frame(0.51,error),frame(1.02,-error)]
        let first = try PanoStitcher.stitch([shots[0]],fovLongDeg:fov,outW:384,preview:true,progress:nil)
        let next = try PanoStitcher.stitch(shots,fovLongDeg:fov,outW:384,preview:true,progress:nil)
        precondition(!first.known[0] && first.known[96*384+192])
        precondition(next.coverage > first.coverage && next.coverage < 1)
        print("PASS preview distinguishes gaps and grows coverage")
        let preview = PanoStitcher.Preview()
        let ids = ["first","second","third"]
        var count = 0
        let full = preview.render(ids,poses:shots.map { $0.R },degrees:fov) { count += 1; return shots[$0] }!
        precondition(count == 3 && full.known == next.known && abs(full.coverage-next.coverage) < 0.00001)
        let revised = [shots[0],frame(0.58,error),shots[2]]
        let partial = preview.render(ids,poses:revised.map { $0.R },degrees:fov) { count += 1; return revised[$0] }!
        let recomputed = PanoStitcher.Preview().render(ids,poses:revised.map { $0.R },degrees:fov) { revised[$0] }!
        precondition(count == 4 && preview.updated < 384*192 && partial.rgba == recomputed.rgba && partial.known == recomputed.known)
        let restored = preview.render(["first"],poses:[shots[0].R],degrees:fov) { _ in preconditionFailure("Cache miss") }!
        precondition(restored.known == first.known && restored.rgba == first.rgba)
        print("PASS preview updates only changed views and matches fresh blend after undo")
        let aligned = try SphereAlignment.refine(shots,tanL,{ _,_ in })
        for i in 1...2 {
            let r = aligned[i].R
            let residual = abs(atan2(Double(-r[2]),Double(r[8]))-Double(i)*0.51)*180/Double.pi
            print("yaw residual (degrees)",residual)
            precondition(residual < 0.7)
        }
        let flat = PanoShot(w:100,h:140,rgba:Array(repeating:120,count:100*140*4),R:pose(0.03,0))
        let same = try SphereAlignment.refine([flat,flat],tanL,{ _,_ in })
        precondition(same[1].R == flat.R)
        let black = PanoShot(w:100,h:140,rgba:Array(repeating:0,count:100*140*4),R:flat.R)
        let res = try PanoStitcher.stitch([flat,black],fovLongDeg:fov,outW:256,progress:nil)
        precondition(res.rgba[(64*256+128)*4] > 100)
        do {
            _ = try PanoStitcher.stitch(shots,fovLongDeg:fov,outW:256) { _,_ in false }
            preconditionFailure()
        } catch is PanoStitchCancelled {}
        print("PASS alignment, textureless fallback, ghost rejection, cancellation")
    }
    static func main() throws {
        try alignment()
        let level = pose(0, 0)
        var g = PanoGuide(fovLong: 72, lon0: 0)
        precondition(g.targets.count == 26)
        precondition(g.manualTarget(level) == 0)
        let up = g.targets.firstIndex { $0.band == .up(45) }!
        let down = g.targets.firstIndex { $0.band == .down(45) }!
        let edges = g.markers(level)
        precondition(edges.contains { $0.index == up && $0.edge && $0.y == -1 })
        precondition(edges.contains { $0.index == down && $0.edge && $0.y == 1 })
        for i in [0, 1, 2, 3, 10, 11] { g.captured[i] = true }
        // 回归截图中的 6/26，仰角距目标 30° 就应该有圈，不能等进入 4° 才显示。
        for sign in [1.0, -1.0] {
            let R = pose(0, sign * .pi / 12)
            let i = sign > 0 ? up : down
            precondition(g.nearest(R)?.index == i)
            precondition(g.markers(R).contains { $0.index == i && !$0.edge && $0.y * sign < -0.7 })
            precondition(g.manualTarget(R) == nil)
        }
        precondition(g.manualTarget(level) == nil)
        precondition(g.manualTarget(pose(0, 38 * .pi / 180)) == up)
        g.captured[up] = true
        precondition(g.manualTarget(pose(0, .pi / 4)) == nil)
        g.captured[up] = false
        precondition(g.manualTarget(pose(0, .pi / 4)) == up)
        print("PASS 6/26, edge hints, off-target manual shots, undo")

        for fov in [120.0, 72, 65, 57, 50, 38, 30, 28, 25, 20, 17, 15, 14] {
            let start = 2.95
            var guide = PanoGuide(fovLong: fov, lon0: start)
            var shots: [PanoShot] = []
            var top: PanoShot?, bottom: PanoShot?
            for (i, target) in guide.targets.enumerated() {
                let d = target.direction
                let R = pose(atan2(d.x, -d.z), asin(d.y))
                precondition(guide.nearest(R)?.index == i && guide.manualTarget(R) == i)
                let markers = guide.markers(R)
                precondition(markers.contains { $0.index == i && !$0.edge && hypot($0.x, $0.y) < 1e-5 })
                precondition(markers.allSatisfy { abs($0.x) <= 1 && abs($0.y) <= 1 })
                guide.captured[i] = true
                precondition(guide.manualTarget(R) == nil)
                let shot = PanoShot(w: 24, h: 32, rgba: Array(repeating: 127, count: 24*32*4),
                                    R: PanoStitcher.rotateYaw(R, -start))
                switch target.band {
                case .zenith: top = shot
                case .nadir: bottom = shot
                default: shots.append(shot)
                }
            }
            precondition(guide.nearest(level) == nil)
            precondition(guide.markers(level).allSatisfy { !$0.edge })
            let result = try PanoStitcher.stitchSpherical(shots, fovLongDeg: fov, zenith: top, nadir: bottom,
                                                          outW: 512, progress: nil)
            precondition(result.w == 512 && result.h == 256 && result.coverage > 0)
            precondition(result.coverage > 0.999)
            print("PASS FOV", fov, "targets", guide.targets.count, "coverage", result.coverage)
        }
    }
}
