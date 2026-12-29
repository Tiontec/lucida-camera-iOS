/// 电影模式只尝试所选规格及明确提示的保底规格，不用取景预设冒充录制参数。
enum CinemaFormatPolicy {
    static let rates = [24, 25, 30, 60]
    static let angles: [Double] = [45, 90, 172.8, 180, 270, 360]

    static func candidates(high: Bool, fps: Int) -> [(width: Int32, fps: Int)] {
        let fallback: (Int32, Int) = (1920, 24)
        guard rates.contains(fps), high || fps != fallback.1 else { return [fallback] }
        return [(high ? 3840 : 1920, fps), fallback]
    }

    static func shutterSeconds(angle: Double, fps: Int) -> Double {
        let degrees = angle.isFinite && angle > 0 && angle <= 360 ? angle : 180
        return degrees / (360 * Double(rates.contains(fps) ? fps : 24))
    }
}
