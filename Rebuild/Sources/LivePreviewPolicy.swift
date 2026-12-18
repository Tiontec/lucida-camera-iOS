import Foundation

/// Raw values are part of personal plans. Keep the first value as the upgrade default.
enum LivePreviewMode:Int,CaseIterable {
    case second, secondAndHalf, system, full, off

    var title:String {
        switch self {
        case .second: return "居中 1 秒"
        case .secondAndHalf: return "居中 1.5 秒"
        case .system: return "系统短预览"
        case .full: return "完整播放"
        case .off: return "关闭"
        }
    }

    /// Times are relative to the asset timeline. Some movies have a nonzero video start.
    func window(start:Double,duration:Double,photoTime:Double?) -> Range<Double>? {
        guard self == .second || self == .secondAndHalf,
              start.isFinite,duration.isFinite,duration > 0 else { return nil }
        let end = start+duration
        guard end.isFinite,end > start else { return nil }
        var center = start+duration/2
        if let t = photoTime,t.isFinite,t >= start,t <= end { center = t }
        // Keep even short, trimmed Live Photos from playing all the way through.
        let length = min(self == .second ? 1.0:1.5, duration*0.75)
        let lower = max(start,min(center-length/2,end-length))
        let upper = min(end,lower+length)
        guard lower < upper else { return nil }
        return lower..<upper
    }
}

/// The image request and the end of a swipe can arrive in either order.
/// A tap during an iCloud download always takes priority over automatic playback.
struct LivePagePlayback {
    private(set) var current = false
    private var handled = false
    private var pendingTap = false

    mutating func select(_ selected:Bool) {
        guard selected != current else { return }
        current = selected; handled = false; pendingTap = false
    }

    mutating func playback(ready:Bool, tapped:Bool = false, mode:LivePreviewMode, autoplay:Bool) -> LivePreviewMode? {
        guard current else { return nil }
        if tapped { pendingTap = true }
        guard ready else { return nil }
        if pendingTap {
            pendingTap = false; handled = true
            return .full
        }
        guard !handled else { return nil }
        handled = true
        return autoplay && mode != .off ? mode : nil
    }
}
