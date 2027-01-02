import Foundation

/// 手势、转盘、相机各有自己的位置。只向相机发送已计算好的这一帧，不排队播放旧手势。
struct ZoomMotion {
    private let range: ClosedRange<CGFloat>
    private(set) var camera: CGFloat
    private(set) var dial: CGFloat
    private(set) var target: CGFloat
    private var velocity: CGFloat = 0
    private var followingDial = false
    private var longTap = false

    init(lower: CGFloat, upper: CGFloat, initial: CGFloat) {
        let low = max(0.01, lower), high = max(low, upper)
        range = low...high
        let start = min(high, max(low, initial))
        camera = start
        dial = start
        target = start
    }

    /// 点按时可以立刻点亮目标档位，实际视场从当前帧接续。
    var selection: CGFloat { followingDial ? dial : target }
    var isMoving: Bool { camera != target || dial != target }

    mutating func tap(_ value: CGFloat) {
        followingDial = false
        target = bounded(value)
        dial = camera
        // 跨越多档时按视场的相对变化分配速度，避免前几帧冲过 1× 和长焦切换区。
        longTap = max(target / camera, camera / target) >= 8
    }

    mutating func follow(_ value: CGFloat) {
        followingDial = true
        target = bounded(value)
    }

    private func bounded(_ x: CGFloat) -> CGFloat {
        min(range.upperBound, max(range.lowerBound, x))
    }

    /// 按实际显示时间积分。小步只用于移动的转盘目标和大跨度限速，阻尼本身使用解析解。
    mutating func advance(_ elapsed: TimeInterval) {
        guard elapsed > 0, isMoving else { return }
        // Do not replay a long display stall as a single large move through the wide lens.
        let nearWide = range.lowerBound < 1 && min(target,camera) < 1.12
        let dt = CGFloat(min(elapsed, nearWide ? 1.0 / 24 : 0.075))
        let steps = max(1, Int(ceil(dt * 240)))
        let h = dt / CGFloat(steps)
        for _ in 0..<steps {
            if followingDial {
                // 对数刻度的短跟随，时间常数 26 ms。旋钮先响应，画面随后追上。
                dial = bounded(target * exp(log(dial / target) * exp(-h / 0.026)))
                if abs(dial - target) < target * 0.0002 { dial = target }
                let inward = dial > camera
                advanceCamera(toward: dial, slow: inward ? 7.3 : 11, fast: inward ? 48 : 35, dt: h)
            } else if longTap {
                // 以 log(倍率) 积分。速度在相邻手势间始终换算回倍率/秒。
                let w: CGFloat = target > camera ? 9.4 : 10.6
                let gap = log(target / camera)
                let v = gap == 0 ? 0 : gap * min(w, max(0, velocity / camera / gap))
                let slope = w * gap - v
                let decay = exp(-w * h)
                let delta = gap - (gap + slope * h) * decay
                let step = min(10.5 * h, max(-10.5 * h, delta))
                camera = min(max(camera,target), max(min(camera,target), camera * exp(step)))
                velocity = camera * (step == delta ? (v + w * slope * h) * decay : step / h)
                dial = camera
            } else {
                // 实测点按的主体缩放（10% 至 90%）约 0.33 / 0.28 秒。
                // 临界阻尼的归一化响应为 1 - (1 + w t) exp(-w t)。
                let w: CGFloat = target > camera ? 10 : 12
                advanceCamera(toward: target, slow: w, fast: w, dt: h)
                dial = camera
            }
        }
        if (!followingDial || dial == target) && abs(camera - target) <= target * 0.00065 {
            camera = target
            dial = target
            velocity = 0
        }
    }

    private mutating func advanceCamera(toward goal: CGFloat, slow a: CGFloat, fast b: CGFloat, dt: CGFloat) {
        let gap = goal - camera
        guard gap != 0 else { velocity = 0; return }
        // 同向续接速度，反向立即刹住旧方向。限制初速，保证解不越过新目标。
        let v = gap * min(b, max(0, velocity / gap))
        let decay: CGFloat = exp(-a * dt)
        let residual: CGFloat
        let speed: CGFloat
        if a == b {
            let slope = a * gap - v
            residual = (gap + slope * dt) * decay
            speed = (v + a * slope * dt) * decay
        } else {
            let slowPart: CGFloat = (b * gap - v) * decay / (b - a)
            let fastDecay: CGFloat = exp(-b * dt)
            let fastPart: CGFloat = (v - a * gap) * fastDecay / (b - a)
            residual = slowPart + fastPart
            speed = a * slowPart + b * fastPart
        }
        // 扩展到 30× / 100× 时仍限制每秒的视角变化比例，避免第一帧跳过大段焦距。
        let rate: CGFloat = followingDial && range.lowerBound < 1
            ? WideZoom.rate(at: camera, maximum: 18)
            : (followingDial ? 18 : 10.5)
        let factor = exp(rate * dt)
        let next = min(max(camera, goal), max(min(camera, goal), goal - residual))
        let limited = min(camera * factor, max(camera / factor, next))
        velocity = limited == next ? speed : (gap > 0 ? rate : -rate) * limited
        camera = bounded(limited)
    }
}

/// 圆弧位移按对数倍率累加。慢移时可微调，快扫时使用设置中的快速变焦档位。
struct ZoomGesture {
    private var position: CGFloat
    private var velocity: CGFloat = 0
    private var sampleTime: TimeInterval
    private let low: CGFloat
    private let high: CGFloat
    private let stops: [CGFloat]
    private let width: CGFloat
    private let fastGain: CGFloat

    init(zoom: CGFloat, lower: CGFloat, upper: CGFloat, logStops: [CGFloat],
         width: CGFloat, sweep: CGFloat, time: TimeInterval) {
        position = log(zoom)
        low = log(lower)
        high = log(upper)
        stops = logStops
        self.width = max(1, width)
        fastGain = log(max(1, sweep)) / 0.347
        sampleTime = time
    }

    /// 超过边缘的回弹只画在刻度上，绝不传给相机。
    var edgeOffset: CGFloat {
        let excess = position - min(high, max(low, position))
        return 0.075 * tanh(excess / 0.12)
    }

    mutating func move(points: CGFloat, time: TimeInterval) -> CGFloat {
        let dt = CGFloat(min(0.1, max(1.0 / 240.0, time - sampleTime)))
        sampleTime = time
        let distance = points / width
        let speed = abs(distance) / dt
        let u = min(1, max(0, (speed - 0.22) / 0.85))
        let gain = 1 / CGFloat(0.31) + (fastGain - 1 / CGFloat(0.31)) * u * u * (3 - 2 * u)
        let delta = distance * gain
        if delta * velocity < 0 { velocity = 0 }
        velocity += (delta / dt - velocity) * (1 - exp(-dt / 0.035))
        if (position < low && delta > 0) || (position > high && delta < 0) {
            position = min(high, max(low, position))
        }
        position = min(high + 0.18, max(low - 0.18, position + delta))
        let x = min(high, max(low, position))
        // 在主刻度附近轻微减速，越过边缘后连续恢复原比例。
        if let stop = stops.first(where: { abs($0 - x) < 0.04 }) {
            // 1× sits exactly on the optical crossover. Keep release snapping but let a
            // continuous drag pass through without the strong pause of the other detents.
            let wide = low < 0 && abs(stop) < 0.0001
            let width: CGFloat = wide ? 0.018 : 0.04
            let strength: CGFloat = wide ? 0.35 : 0.75
            let d = x - stop
            let weight = 1 - min(1, abs(d) / width)
            return exp(stop + d * (1 - strength * weight * weight))
        }
        return exp(x)
    }

    func released(at time: TimeInterval, cancelled: Bool) -> CGFloat {
        let x = min(high, max(low, position))
        if cancelled { return exp(x) }
        if let stop = stops.first(where: { abs($0 - x) < 0.04 }) { return exp(stop) }
        // 只延续松手前很短的一段速度，停住再放手不漂移。
        let travel = time - sampleTime < 0.065 ? min(0.065, max(-0.065, velocity * 0.012)) : 0
        let end = min(high, max(low, x + travel))
        return exp(stops.first(where: { abs($0 - end) < 0.025 }) ?? end)
    }
}

enum WideZoom {
    static func rate(at zoom: CGFloat, maximum: CGFloat) -> CGFloat {
        let u = min(1, max(0, (zoom - 1.12) / 0.38))
        return 3.2 + (maximum - 3.2) * u * u * (3 - 2 * u)
    }

    /// A virtual camera can pause delivery during a lens handoff. Resume from its last
    /// actual field of view, using a bounded step per *delivered* frame, not per UI tick.
    static func next(current: CGFloat, target: CGFloat, fps: Int) -> CGFloat {
        guard current > 0, target > 0, min(current,target) < 1.5 else { return target }
        let factor = exp(rate(at: current, maximum: 18) / CGFloat(max(24, fps)))
        if current > 1.12 && target < 1.12 { return max(1.12, current / factor) }
        return min(current * factor, max(current / factor, target))
    }
}

/// 每个镜头至多有一个待执行的硬件写入。会话忙时用新值覆盖旧值，最后一帧不会丢。
final class ZoomMailbox {
    private let lock = NSLock()
    private var latest: CGFloat = 1
    private var pending = false
    private var awaitingFrame = false
    private var frameScheduled = false
    private var generation = 0

    var value: CGFloat {
        get { lock.lock(); defer { lock.unlock() }; return latest }
        set { lock.lock(); latest = newValue; awaitingFrame = false; generation &+= 1; lock.unlock() }
    }

    func follow(_ zoom: CGFloat) {
        lock.lock()
        latest = zoom
        awaitingFrame = true
        generation &+= 1
        lock.unlock()
    }

    /// Coalesce display updates at the capture cadence. The closure returns true when
    /// the optical crossover needs another step, even if the finger has already lifted.
    @discardableResult
    func frame(on queue: DispatchQueue, apply: @escaping (CGFloat) -> Bool) -> Bool {
        lock.lock()
        guard awaitingFrame && !frameScheduled else {
            let active = awaitingFrame || frameScheduled
            lock.unlock()
            return active
        }
        frameScheduled = true
        lock.unlock()
        queue.async { [self] in
            lock.lock()
            guard awaitingFrame else { frameScheduled = false; lock.unlock(); return }
            let z = latest, token = generation
            awaitingFrame = false
            lock.unlock()
            let again = apply(z)
            lock.lock()
            if token == generation { awaitingFrame = again }
            frameScheduled = false
            lock.unlock()
        }
        return true
    }

    func send(_ zoom: CGFloat, on queue: DispatchQueue, apply: @escaping (CGFloat) -> Void) {
        lock.lock()
        latest = zoom
        awaitingFrame = false
        generation &+= 1
        let schedule = !pending
        pending = true
        lock.unlock()
        guard schedule else { return }
        queue.async { [self] in
            lock.lock()
            let z = latest
            pending = false
            lock.unlock()
            apply(z)
        }
    }
}

/// 小窗显示开关与硬件倍率分开。阈值前最后 10% 让硬件斜率从 1 平滑减至 0，
/// 剩余视场由同一路裁切提供。跨过阈值绝不让主画面突然变广。
struct ZoomFraming {
    let hardware: CGFloat
    let crop: CGFloat
    let overview: Bool

    init(zoom: CGFloat, hardwarePerUnit: CGFloat, threshold: CGFloat,
         minimum: CGFloat, maximum: CGFloat) {
        let end = max(1, threshold), start = end * 0.90
        let t = min(1, max(0, (zoom - start) / (end - start)))
        let equivalent = zoom <= start ? zoom : start + (end - start) * t * (1 - t / 2)
        let low = max(1, minimum)
        hardware = min(max(low, maximum), max(low, equivalent * hardwarePerUnit))
        crop = max(1, zoom * hardwarePerUnit / hardware)
        overview = zoom >= end - 0.001
    }
}
