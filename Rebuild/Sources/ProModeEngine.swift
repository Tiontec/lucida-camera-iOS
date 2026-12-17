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
        let lens = d.isLockingFocusWithCustomLensPositionSupported
        let lp: (Float, Float)? = lens ? (0, 1) : nil   // lensPosition 是 0~1，范围恒定
        return ProCapabilities(wbSupported: wb != nil && d.isWhiteBalanceModeSupported(AVCaptureDevice.WhiteBalanceMode.locked),
                               isoRange: iso, durationRange: dur, biasRange: biasRange(back: back),
                               lensPosSupported: lens, lensPosRange: lp, wbRange: wb,
                               hasLockableAE: d.isExposureModeSupported(AVCaptureDevice.ExposureMode.locked), hasLockableAF: d.isFocusModeSupported(AVCaptureDevice.FocusMode.locked))
    }

    // MARK: - 手动白平衡（色温 → RGB 增益）

    func proSetWhiteBalance(back: Bool, kelvin: Double, tint: Float) {
        sessionQueue.async(execute: DispatchWorkItem(block: {
            guard let d = self.proDevice(back), d.isWhiteBalanceModeSupported(AVCaptureDevice.WhiteBalanceMode.locked) else { return }
            do {
                try d.lockForConfiguration()
                let value = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature:Float(min(8000,max(2000,kelvin))),tint:min(100,max(-100,tint*100)))
                let g = d.deviceWhiteBalanceGains(for:value)
                func limited(_ x:Float)->Float { min(d.maxWhiteBalanceGain,max(1,x)) }
                let gains = AVCaptureDevice.WhiteBalanceGains(redGain:limited(g.redGain),greenGain:limited(g.greenGain),blueGain:limited(g.blueGain))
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
            guard d.isLockingFocusWithCustomLensPositionSupported else { return }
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
        guard [g.redGain,g.greenGain,g.blueGain].allSatisfy({ $0 >= 1 && $0 <= d.maxWhiteBalanceGain }) else { return nil }
        return Double(d.temperatureAndTintValues(for:g).temperature)
    }

    func proCurrentISO(back: Bool) -> Float? { proDevice(back).map { Float($0.iso) } }
    func proCurrentDuration(back: Bool) -> CMTime? { proDevice(back).map { $0.exposureDuration } }
}
