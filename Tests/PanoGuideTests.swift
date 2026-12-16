import Foundation

// 仅用于独立运行 PanoStitcher，不链接依赖 UIKit 的 PanoStore。
enum PanoError: Error { case message(String) }

@main
enum PanoGuideTests {
    static func pose(_ yaw: Double, _ pitch: Double) -> [Float] {
        let c = cos(yaw), s = sin(yaw), u = cos(pitch), v = sin(pitch)
        return [c, -s*v, -s*u, 0, u, -v, s, c*v, c*u].map { Float($0) }
    }

    static func main() throws {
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
