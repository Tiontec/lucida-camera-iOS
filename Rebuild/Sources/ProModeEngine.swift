import UIKit
import AVFoundation

/// 专业模式（4.0.0）——引擎侧的手动控制：白平衡 / 曝光（ISO·快门）/ 对焦距离 / 测光 / 防抖 / 码率。
/// 都作用在当前取景用的那颗后置（或前置）设备上；不支持的项调用方负责灰掉（probe 设备能力）。
/// 注意：只动 AVCaptureDevice 的属性，不改会话结构（不重配），全部异步到 sessionQueue。
extension DualCamEngine {
    // MARK: - 能力探测（界面据此灰掉不支持的项）

    struct ProCapabilities {
        let wbSupported: Bool
        let isoRange: (Float, Float)?
        let durationRange: (CMTime, CMTime)?
        let biasRange: (Float, Float)
        let lensPosSupported: Bool
        let lensPosRange: (Float, Float)?
        let wbRange: (Float, Float)?        // 色温范围（开尔文）
        let hasLockableAE: Bool
        let hasLockableAF: Bool
    }

    /// 扩展里拿当前取景设备（DualCamEngine.dev 是 private；这里用公开的 backDevice / frontDevice）
    fileprivate func proDevice(_ back: Bool) -> AVCaptureDevice? { back ? backDevice : frontDevice }

    func proCapabilities(back: Bool) -> ProCapabilities {
        guard let d = proDevice(back) else {
            return ProCapabilities(wbSupported: false, isoRange: nil, durationRange: nil, biasRange: (-2, 2),
                                   lensPosSupported: false, lensPosRange: nil, wbRange: nil, hasLockableAE: false, hasLockableAF: false)
        }
        let fmt = d.activeFormat
        let iso: (Float, Float)? = (fmt.minISO < fmt.maxISO) ? (fmt.minISO, fmt.maxISO) : nil
        let dur: (CMTime, CMTime)? = (fmt.maxExposureDuration.seconds > fmt.minExposureDuration.seconds) ? (fmt.minExposureDuration, fmt.maxExposureDuration) : nil
        let wb: (Float, Float)? = d.maxWhiteBalanceGain > 1.01 ? (1, Float(d.maxWhiteBalanceGain)) : nil
        // 色温换算：gain = 4800/K 附近的近似（iOS 白平衡 gain ≈ RGB 增益，色温用 activeFormat 的 fieldOfView 无关）。
        // 直接给开尔文范围：设备不暴露，用业界常见 2000K~8000K，界面按 gain 夹取。
        let lens = d.isLockingFocusWithCustomLensPositionSupported || d.focusMode == AVCaptureDevice.FocusMode.locked || d.isFocusModeSupported(AVCaptureDevice.FocusMode.locked)
        let lp: (Float, Float)? = lens ? (Float(d.minAvailableVideoZoomFactor), 1) : nil   // lensPosition 是 0~1，范围恒定
        return ProCapabilities(wbSupported: wb != nil && d.isWhiteBalanceModeSupported(AVCaptureDevice.WhiteBalanceMode.locked),
                               isoRange: iso, durationRange: dur, biasRange: biasRange(back: back),
                               lensPosSupported: d.isFocusModeSupported(AVCaptureDevice.FocusMode.locked), lensPosRange: lp, wbRange: wb,
                               hasLockableAE: d.isExposureModeSupported(AVCaptureDevice.ExposureMode.locked), hasLockableAF: d.isFocusModeSupported(AVCaptureDevice.FocusMode.locked))
    }

    // MARK: - 手动白平衡（色温 → RGB 增益）

    /// 色温（开尔文，2000~8000）→ RGB 增益。近似曲线：6500K = (1,1,1)；往下偏暖（红增蓝减），往上偏冷。
    fileprivate func wbGains(forKelvin k: Double) -> (Float, Float, Float) {
        let t = max(2000, min(8000, k))
        // 相对 6500K 归一：r = 6500/t 的 0.62 次幂近似，b 反向
        let r = pow(6500 / t, 0.62)
        let b = pow(t / 6500, 0.62)
        let g: Float = 1
        return (Float(max(1, r * 1.0)), g, Float(max(1, b * 1.0)))
    }

    /// 设置手动白平衡。tint = 色调（-1 冷偏绿 ~ +1 暖偏品红），叠加在色温上微调 G/B。
    func proSetWhiteBalance(back: Bool, kelvin: Double, tint: Float) {
        sessionQueue.async(execute: DispatchWorkItem(block: {
            guard let d = self.proDevice(back), d.isWhiteBalanceModeSupported(AVCaptureDevice.WhiteBalanceMode.locked) else { return }
            let (r, g, b) = self.wbGains(forKelvin: kelvin)
            // tint：+ = 偏品红（B+ G-），- = 偏绿（G+ B-）
            let gg = max(1, g * (1 - tint * 0.18))
            let bb = max(1, b * (1 + tint * 0.18))
            do {
                try d.lockForConfiguration()
                let gains = AVCaptureDevice.WhiteBalanceGains(redGain: min(d.maxWhiteBalanceGain, r),
                                                              greenGain: min(d.maxWhiteBalanceGain, gg),
                                                              blueGain: min(d.maxWhiteBalanceGain, bb))
                d.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
                d.unlockForConfiguration()
            } catch {}
        }))
    }

    /// 白平衡回到自动
    func proResetWhiteBalance(back: Bool) {
        sessionQueue.async(execute: DispatchWorkItem(block: {
            guard let d = self.proDevice(back) else { return }
            try? d.lockForConfiguration()
            if d.isWhiteBalanceModeSupported(AVCaptureDevice.WhiteBalanceMode.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
            d.unlockForConfiguration()
        }))
    }

    // MARK: - 手动曝光（ISO + 快门 + EV 补偿）

    /// 设置手动曝光：duration（快门）+ iso 同时给（setExposureModeCustom 要求两个都给）。mode = .locked。
    func proSetManualExposure(back: Bool, duration: CMTime, iso: Float) {
        sessionQueue.async(execute: DispatchWorkItem(block: {
            guard let d = self.proDevice(back) else { return }
            guard d.isExposureModeSupported(AVCaptureDevice.ExposureMode.custom) else { return }
            let d2 = (duration > d.activeFormat.maxExposureDuration) ? d.activeFormat.maxExposureDuration : ((duration < d.activeFormat.minExposureDuration) ? d.activeFormat.minExposureDuration : duration)
            let i2 = (iso < d.activeFormat.minISO) ? d.activeFormat.minISO : ((iso > d.activeFormat.maxISO) ? d.activeFormat.maxISO : iso)
            do {
                try d.lockForConfiguration()
                d.setExposureModeCustom(duration: d2, iso: i2, completionHandler: nil)
                d.unlockForConfiguration()
            } catch {}
        }))
    }

    /// EV 补偿（自动曝光时的曝光偏移；手动模式没有「补偿」概念，界面在自动档用它）
    func proSetBias(back: Bool, _ v: Float) { setBias(back: back, v) }

    /// 曝光回到自动
    func proResetExposure(back: Bool) {
        sessionQueue.async(execute: DispatchWorkItem(block: {
            guard let d = self.proDevice(back) else { return }
            try? d.lockForConfiguration()
            if d.isExposureModeSupported(AVCaptureDevice.ExposureMode.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            d.unlockForConfiguration()
        }))
    }

    // MARK: - 手动对焦（镜头位置 0~1，0 = 近，1 = 远）

    func proSetFocusLensPosition(back: Bool, _ v: Float) {
        sessionQueue.async(execute: DispatchWorkItem(block: {
            guard let d = self.proDevice(back) else { return }
            guard d.isFocusModeSupported(AVCaptureDevice.FocusMode.locked) else { return }
            do {
                try d.lockForConfiguration()
                d.setFocusModeLocked(lensPosition: max(0, min(1, v)), completionHandler: nil)
                d.unlockForConfiguration()
            } catch {}
        }))
    }

    func proResetFocus(back: Bool) { resetFocus(back: back) }

    // MARK: - 当前值读取（界面滑条初始化 / 显示用）

    func proCurrentWBKelvin(back: Bool) -> Double? {
        guard let d = proDevice(back), d.whiteBalanceMode == AVCaptureDevice.WhiteBalanceMode.locked else { return nil }
        let g = d.deviceWhiteBalanceGains
        guard g.blueGain > 0 else { return nil }
        // 反推色温：k = 6500 · (b/r)^(1/0.62·2) 的简化——用 b 增益反推
        let ratio = Double(g.blueGain)
        return max(2000, min(8000, 6500 * pow(max(0.01, ratio), 1 / 0.62)))
    }

    func proCurrentISO(back: Bool) -> Float? { proDevice(back).map { Float($0.iso) } }
    func proCurrentDuration(back: Bool) -> CMTime? { proDevice(back).map { $0.exposureDuration } }
}
