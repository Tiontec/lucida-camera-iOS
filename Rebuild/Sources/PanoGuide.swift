import Foundation

/// 画圈、对准、手动拍摄和拼接共用同一个目标编号。R 按行存储，相机朝 −z。
struct PanoGuide {
    enum Band: Equatable {
        case horizon, up(Double), down(Double), zenith, nadir

        var title: String {
            switch self {
            case .horizon: return "水平"
            case .up(let angle): return "仰 \(Int(angle.rounded()))°"
            case .down(let angle): return "俯 \(Int(angle.rounded()))°"
            case .zenith: return "天顶"
            case .nadir: return "天底"
            }
        }

        var role: String {
            switch self {
            case .horizon: return "h"
            case .up(let angle): return "up\(Int(angle.rounded()))"
            case .down(let angle): return "down\(Int(angle.rounded()))"
            case .zenith: return "zenith"
            case .nadir: return "nadir"
            }
        }
    }

    struct Target {
        let band: Band
        let direction: SIMD3<Double>
    }

    struct Aim {
        let index: Int
        let angle: Double
    }

    /// 屏幕中心为原点，向右、向下为正，四边为 ±1。
    struct Marker {
        let index: Int
        let x: Double
        let y: Double
        let edge: Bool
    }

    let horizontalCount: Int
    let ringCount: Int    // ±45° 每圈的目标数
    let autoTolerance: Double
    let targets: [Target]
    var captured: [Bool]
    private let tanX: Double
    private let tanY: Double
    private let manualTolerance: Double

    init(fovLong: Double, lon0: Double) {
        // 长焦的上下视野可能远小于 45°，在原来每段 45° 之间补圈，保留 ±45° 与两极。
        let fov = max(14, min(140, fovLong))
        let cover = fov * 0.6
        let divisions = 2 * Int(ceil(45 / (fov * 0.8)))
        horizontalCount = max(12, Int(ceil(360 / cover)))
        ringCount = max(6, Int(ceil(360 * cos(Double.pi / 4) / cover)))
        autoTolerance = min(4, fovLong * 0.12)
        tanY = tan(fovLong * Double.pi / 360)
        tanX = tanY * 0.75   // 竖拍 3:4
        manualTolerance = min(10, fovLong * 0.22)

        var result: [Target] = []
        func ring(_ band: Band, _ elevation: Double, _ count: Int) {
            for k in 0..<count {
                let lon = lon0 + 2 * Double.pi * Double(k) / Double(count)
                let d = SIMD3(cos(elevation) * sin(lon), sin(elevation), -cos(elevation) * cos(lon))
                result.append(Target(band: band, direction: d))
            }
        }
        ring(.horizon, 0, horizontalCount)
        for sign in [1.0, -1.0] {
            for k in 1..<divisions {
                let angle = 90 * Double(k) / Double(divisions)
                let elevation = angle * .pi / 180
                let count = max(6, Int(ceil(360 * cos(elevation) / cover)))
                ring(sign > 0 ? .up(angle) : .down(angle), sign * elevation, count)
            }
            ring(sign > 0 ? .zenith : .nadir, sign * .pi / 2, 1)
        }
        targets = result
        captured = Array(repeating: false, count: result.count)
    }

    /// 点乘相机坐标轴，相当于用 R 的转置把世界方向转回相机坐标。
    private func component(_ d: SIMD3<Double>, _ R: [Float], _ column: Int) -> Double {
        d.x * Double(R[column]) + d.y * Double(R[column + 3]) + d.z * Double(R[column + 6])
    }

    func nearest(_ R: [Float]) -> Aim? {
        var best: Int?
        var depth = -Double.infinity
        for i in targets.indices where !captured[i] {
            let z = -component(targets[i].direction, R, 2)
            if z > depth { depth = z; best = i }
        }
        guard let i = best else { return nil }
        return Aim(index: i, angle: acos(max(-1, min(1, depth))) * 180 / .pi)
    }

    /// 偏离目标时保留实际姿态作为补拍，不能把远处的空圈误标成已拍。
    func manualTarget(_ R: [Float]) -> Int? {
        guard let aim = nearest(R), aim.angle <= manualTolerance else { return nil }
        return aim.index
    }

    func markers(_ R: [Float]) -> [Marker] {
        var visible: [Marker] = []
        var above: Marker?, below: Marker?, closest: Marker?
        var upDepth = -Double.infinity, downDepth = -Double.infinity
        let best = nearest(R)?.index
        for (i, t) in targets.enumerated() {
            let z = -component(t.direction, R, 2)
            let x = component(t.direction, R, 0) / tanX
            let y = -component(t.direction, R, 1) / tanY
            let scale = max(abs(x), abs(y))
            if z > 0 && scale <= z {
                visible.append(Marker(index: i, x: x / z, y: y / z, edge: false))
            }
            // 画面外只提示最近目标及上下各一个方向。正后方没有唯一转向，默认向右。
            guard !captured[i] else { continue }
            let marker = Marker(index: i, x: scale > 1e-6 ? x / scale : 1,
                                y: scale > 1e-6 ? y / scale : 0, edge: scale > z)
            if i == best { closest = marker }
            guard z > 0 else { continue }
            if t.direction.y > 0 && z > upDepth { above = marker; upDepth = z }
            if t.direction.y < 0 && z > downDepth { below = marker; downDepth = z }
        }
        for hint in [closest, above, below] {
            guard let m = hint, m.edge, !visible.contains(where: { $0.index == m.index }) else { continue }
            visible.append(m)
        }
        return visible
    }
}
