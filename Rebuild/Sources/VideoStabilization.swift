/// The first three raw values are stored in existing preferences and portable plans.
enum VideoStabilization: Int, CaseIterable {
    case off = 0, standard, enhanced, motion

    /// A shortcut is local to the video view. Turning it off restores the user's
    /// original level. A saved Motion plan can also be suspended for this video.
    func forVideo(quickMotion: Bool?) -> Self {
        guard let enabled = quickMotion else { return self }
        if enabled { return .motion }
        return self == .motion ? .off : self
    }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .standard: return "标准"
        case .enhanced: return "增强"
        case .motion: return "运动"
        }
    }

    enum Level: String {
        case off = "关闭"
        case standard = "标准"
        case cinematic = "增强"
        case extended = "运动（扩展）"
        case extendedEnhanced = "运动（扩展增强）"
    }

    var candidates: [Level] {
        switch self {
        case .off: return []
        case .standard: return [.standard]
        case .enhanced: return [.cinematic, .standard]
        case .motion: return [.extendedEnhanced, .extended, .cinematic, .standard]
        }
    }

    func choose(supports: (Level) -> Bool) -> Level {
        candidates.first(where: supports) ?? .off
    }

    func status(_ active: Level) -> String {
        if self == .off { return active == .off ? "关闭" : "正在关闭（当前\(active.rawValue)）" }
        if active == .off { return "未启用（当前规格受限或正在切换）" }
        if candidates.first == active || (self == .motion && active == .extended) { return active.rawValue }
        return "已回退至\(active.rawValue)"
    }
}

#if canImport(AVFoundation)
import AVFoundation

extension VideoStabilization.Level {
    var systemMode: AVCaptureVideoStabilizationMode? {
        switch self {
        case .off: return .off
        case .standard: return .standard
        case .cinematic: return .cinematic
        case .extended: return .cinematicExtended
        case .extendedEnhanced:
            #if compiler(>=6.0)
            if #available(iOS 18.0, *) { return .cinematicExtendedEnhanced }
            #endif
            return nil
        }
    }

    static func actual(_ mode: AVCaptureVideoStabilizationMode) -> Self? {
        switch mode {
        case .off: return .off
        case .standard: return .standard
        case .cinematic: return .cinematic
        case .cinematicExtended: return .extended
        default:
            #if compiler(>=6.0)
            if #available(iOS 18.0, *), mode == .cinematicExtendedEnhanced { return .extendedEnhanced }
            #endif
            return nil
        }
    }
}
#endif
