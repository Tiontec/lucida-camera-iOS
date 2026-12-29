@main
enum CinemaFormatTests {
    static func main() {
        typealias Policy = CinemaFormatPolicy
        for fps in [24, 25, 30, 60] {
            for high in [false, true] {
                let formats = Policy.candidates(high: high, fps: fps)
                precondition(formats.count == (high || fps != 24 ? 2 : 1))
                precondition(formats.first?.width == (high ? 3840 : 1920) && formats.first?.fps == fps)
                precondition(formats.last?.width == 1920 && formats.last?.fps == 24)
            }
            for angle in Policy.angles {
                let seconds = Policy.shutterSeconds(angle: angle, fps: fps)
                precondition(seconds > 0 && seconds <= 1 / Double(fps))
                precondition(abs(seconds * Double(fps) * 360 - angle) < 1e-10)
            }
        }
        precondition(Policy.shutterSeconds(angle: 180, fps: 24) == 1.0 / 48)
        precondition(abs(Policy.shutterSeconds(angle: 172.8, fps: 24) - 0.02) < 1e-10)
        for bad in [0, -1, 90, Int.max] {
            let safe = Policy.candidates(high: true, fps: bad)
            precondition(safe.count == 1 && safe[0].width == 1920 && safe[0].fps == 24)
            precondition(Policy.shutterSeconds(angle: .nan, fps: bad) == 1.0 / 48)
        }
        print("PASS cinema format order, single fallback, shutter angle and invalid settings")
    }
}
