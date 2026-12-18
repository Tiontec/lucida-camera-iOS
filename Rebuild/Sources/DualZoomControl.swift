import UIKit

/// 普通与专业相机共用的变焦条。点按确认目标，长按或横滑展开转盘。
final class DualZoomControl: UIView {
    // MARK: 对外接口
    /// 每帧当前（平滑后的）倍数
    var onZoom: ((CGFloat) -> Void)?
    /// 动作全部停稳（松手 + 弹簧 + 惯性结束）后回调，用来在这时切换镜头
    var onSettle: ((CGFloat) -> Void)?
    /// 玻璃外观（液态玻璃开关）
    var glass = false { didSet { applyChrome() } }

    private(set) var lo: CGFloat = 1
    private(set) var hi: CGFloat = 10
    var zoom: CGFloat { motion.camera }

    // MARK: 主页面同款常量
    private let STOPS: [CGFloat] = [0.5, 1, 2, 3, 5, 10, 15, 20, 25, 30, 50, 80, 100]   // 50 / 80 / 100 只在设置的变焦上限够大时显示
    private let MMS: [Double: Int] = [0.5: 13, 0.6: 16, 1: 26, 2: 52, 3: 77, 5: 120, 10: 240, 15: 360, 20: 480, 25: 600, 30: 720]
    private let LPRI = ["1", "10", "30", "5", "2", "3", "0.5", "0.6", "20", "15", "25", "50", "80", "100"]
    /// 变焦速度档（设置「变焦速度」：1× → 10 / 15 / 20 / 25 / 30× 走 34.7% 屏宽；默认 30×）
    private var zspdMax: CGFloat { let i = DualSettings.shared.zoomSpeed; return [10, 15, 20, 25, 30][max(0, min(4, i))] }
    private let dH: CGFloat = 140

    private struct Tick { let l: CGFloat; let maj: Bool; let txt: String; let mm: Int }
    private var ticks: [Tick] = []
    private var mags: [CGFloat] = []            // 磁吸档位（ln）
    private var motion = ZoomMotion(lower: 1, upper: 10, initial: 1)
    private var gesture: ZoomGesture?
    private var needsSettle = false
    private var edge: CGFloat = 0
    private var gOn = false, gOpened = false
    private var origin = CGPoint.zero, previous = CGPoint.zero
    private var beganAt: TimeInterval = 0
    private var pressedStop: CGFloat?
    private var holdTimer: Timer?, hideTimer: Timer?
    private var touch: UITouch?

    // 视图
    private let pill = UIView()
    private let highlight = UIView()
    private var activeIndex = -1
    private let pillBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private var pillLabels: [UILabel] = []
    private var pillStops: [CGFloat] = []
    private let dial = DialCanvas()
    private let dialBg = CAGradientLayer()
    private let dialMask = CAShapeLayer()
    private var dialOpen = false
    private var link: CADisplayLink?
    private var lastT: CFTimeInterval = 0
    private var lastNotified: CGFloat = -1
    private var zKey = ""
    private var pxln: CGFloat { max(50, bounds.width * 0.31) }

    // MARK: 初始化
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true
        isMultipleTouchEnabled = false

        dial.owner = self
        dial.backgroundColor = .clear
        dial.isOpaque = false
        dial.alpha = 0
        dial.isUserInteractionEnabled = false
        dialBg.colors = [UIColor(white: 40 / 255, alpha: 0.34).cgColor, UIColor(white: 14 / 255, alpha: 0.52).cgColor]
        dialBg.mask = dialMask
        dial.layer.addSublayer(dialBg)
        addSubview(dial)

        pill.layer.cornerRadius = 26
        pill.layer.cornerCurve = .continuous
        pill.clipsToBounds = true
        pillBlur.isUserInteractionEnabled = false
        pill.addSubview(pillBlur)
        highlight.backgroundColor = UIColor(white: 0, alpha: 0.42)
        highlight.layer.borderWidth = 0.5
        highlight.layer.borderColor = UIColor(white: 1, alpha: 0.12).cgColor
        pill.addSubview(highlight)
        pill.isUserInteractionEnabled = false
        addSubview(pill)

        setRange(lo: 1, hi: 10, current: 1)
        link = CADisplayLink(target: WeakProxy(self), selector: #selector(WeakProxy.tick(_:)))
        link?.isPaused = true
        let fps = Float(UIScreen.main.maximumFramesPerSecond)
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, fps), maximum: fps, preferred: fps)
        link?.add(to: .main, forMode: .common)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { link?.invalidate(); holdTimer?.invalidate(); hideTimer?.invalidate() }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 160) }

    // MARK: 范围 / 外部设值
    /// 设置可用范围并把倍数放到 current（不触发 onZoom）
    func setRange(lo l: CGFloat, hi h: CGFloat, current: CGFloat) {
        lo = max(0.01, l); hi = max(lo, h)
        buildTicks()
        buildPill()
        jump(to: current)
    }

    func jump(to z: CGFloat) {
        holdTimer?.invalidate()
        touch = nil; gesture = nil; gOn = false; needsSettle = false
        edge = 0; link?.isPaused = true
        motion = ZoomMotion(lower: lo, upper: hi, initial: z)
        lastNotified = zoom; zKey = ""; activeIndex = -1
        updPill()
        dial.setNeedsDisplay()
        if dialOpen { scheduleHide() }
    }

    private func buildTicks() {
        var maj: [CGFloat] = []
        if lo < 1 - 0.001 { maj.append(lo) }
        for s in [1, 2, 3, 5, 10, 15, 20, 25, 30, 50, 80, 100] as [CGFloat] where s >= lo - 0.001 && s <= hi + 0.001 { maj.append(s) }
        mags = maj.map { log($0) }
        ticks = []
        var v = lo
        while v <= hi + 0.001 {
            let k = (v * 100).rounded() / 100
            let isMaj = maj.contains { abs($0 - k) < 0.005 }
            let txt = abs(k - k.rounded()) < 0.001 ? String(Int(k.rounded())) : "\(k)"
            ticks.append(Tick(l: log(k), maj: isMaj, txt: txt, mm: MMS[Double(k)] ?? Int((26 * k).rounded())))
            v = k < 2 ? k + 0.1 : (k < 5 ? k + 0.2 : (k < 10 ? k + 0.5 : (k < 30 ? k + 1 : (k < 50 ? k + 5 : k + 10))))
        }
        // 递推的步长跳过了 100：把主刻度里缺的补上，再按对数位置排好
        for m in maj where !ticks.contains(where: { abs(exp($0.l) - m) < 0.005 }) {
            ticks.append(Tick(l: log(m), maj: true, txt: abs(m - m.rounded()) < 0.001 ? String(Int(m.rounded())) : "\(m)", mm: MMS[Double(m)] ?? Int((26 * m).rounded())))
        }
        ticks.sort { $0.l < $1.l }
    }

    private func buildPill() {
        pillLabels.forEach { $0.removeFromSuperview() }
        pillLabels = []
        pillStops = STOPS.filter { $0 >= lo - 0.001 && $0 <= hi + 0.001 }
        if lo < 1, pillStops.first != lo { pillStops.insert(lo, at: 0) }
        for _ in pillStops {
            let l = UILabel()
            l.textAlignment = .center
            l.layer.masksToBounds = true
            pill.addSubview(l)
            pillLabels.append(l)
        }
    }

    // MARK: 外观
    private func applyChrome() {
        pillBlur.effect = glass && cameraGlassEnabled ? dualGlassEffect() : nil
        pillBlur.backgroundColor = pillBlur.effect == nil ? UIColor(white:0.12,alpha:0.94) : nil
        pill.layer.borderWidth = glass ? 0.6 : 0
        pill.layer.borderColor = UIColor(white: 1, alpha: 0.25).cgColor
    }


    // MARK: 布局
    override func layoutSubviews() {
        super.layoutSubviews()
        let W = bounds.width, H = bounds.height
        dial.frame = CGRect(x: 0, y: H - dH, width: W, height: dH)
        let d = max(60, dH - 8)
        let R = max(160, ((W / 2 + 8) * (W / 2 + 8) + d * d) / (2 * d))
        dialBg.frame = dial.bounds
        dialMask.path = UIBezierPath(arcCenter: CGPoint(x: W / 2, y: 8 + R), radius: R, startAngle: 0, endAngle: .pi * 2, clockwise: true).cgPath
        layoutPill()
        dial.setNeedsDisplay()
    }

    fileprivate var dialR: CGFloat {
        let W = bounds.width, d = max(60, dH - 8)
        return max(160, ((W / 2 + 8) * (W / 2 + 8) + d * d) / (2 * d))
    }

    private func layoutPill() {
        let n = pillLabels.count
        guard n > 0 else { return }
        let a = activeIndex
        // 档位多、取景框窄时，把没选中的按钮收窄，保证整条胶囊完整落在取景框里（两端不再被切掉）
        let avail = max(50, bounds.width - 24)
        let gaps = CGFloat(n - 1) * 2 + 8
        let inactive = max(12, min(34, (avail - 44 - gaps) / CGFloat(max(1, n - 1))))
        let widths: [CGFloat] = (0..<n).map { $0 == a ? 44 : inactive }
        let total = min(widths.reduce(0, +) + gaps, avail)
        let h: CGFloat = 52
        let x0 = (bounds.width - total) / 2
        pill.frame = CGRect(x: x0, y: bounds.height - 14 - h, width: total, height: h)
        pill.layer.cornerRadius = h / 2
        pillBlur.frame = pill.bounds
        var x: CGFloat = 4
        for (i, l) in pillLabels.enumerated() {
            let w = widths[i]
            l.frame = CGRect(x: x, y: (h - w) / 2, width: w, height: w)
            l.layer.cornerRadius = w / 2
            if i == a { highlight.frame = l.frame; highlight.layer.cornerRadius = w / 2 }
            l.adjustsFontSizeToFitWidth = true; l.minimumScaleFactor = 0.7
            x += w + 2
        }
    }

    private func fmtZ(_ z: CGFloat) -> String {
        let r = (z * 10).rounded() / 10
        return (abs(r - r.rounded()) < 0.001 ? String(format: "%.0f", r) : String(format: "%.1f", r)) + "×"
    }

    private func updPill() {
        let z = motion.selection
        var a = 0
        for (i, s) in pillStops.enumerated() where z >= s - 0.001 { a = i }
        let key = "\(a)|\(Int((z * 10).rounded()))"
        if key == zKey { return }
        zKey = key
        guard a != activeIndex else {
            if pillLabels.indices.contains(a) { pillLabels[a].text = fmtZ(z) }
            return
        }
        let animate = activeIndex >= 0 && window != nil && !dialOpen
        activeIndex = a
        for (i, l) in pillLabels.enumerated() {
            let on = i == a
            l.textColor = on ? UIColor(red: 1, green: 0.84, blue: 0.04, alpha: 1) : .white
            l.font = .monospacedDigitSystemFont(ofSize: on ? 13 : 12, weight: .semibold)
            l.text = on ? fmtZ(z) : (pillStops[i] < 1 ? String(format: "%.1f", pillStops[i]) : String(Int(pillStops[i])))
        }
        if animate {
            UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutPill()
            }
        } else { layoutPill() }
    }

    // MARK: 命中（和 HTML 一样：胶囊 / 展开的转盘接收触摸，其余穿透）
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled else { return nil }
        if !dialOpen && pill.frame.insetBy(dx: -4, dy: -6).contains(point) { return self }
        if dialOpen && dial.frame.contains(point) { return self }
        if dialOpen && gOn { return self }
        return nil
    }

    // MARK: 触摸
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard touch == nil, let t = touches.first else { return }
        touch = t; gOn = true; gOpened = false
        let p = t.location(in: self)
        origin = p; previous = p; beganAt = t.timestamp
        hideTimer?.invalidate()
        holdTimer?.invalidate()
        if dialOpen {
            let pos = arcPos(p)
            let center = log(motion.dial) + edge
            let nearest = mags.min { abs(($0 - center) * pxln - pos) < abs(($1 - center) * pxln - pos) }
            if let n = nearest, abs((n - center) * pxln - pos) < 29 {
                pressedStop = exp(n)
            } else { pressedStop = nil }
        } else {
            let x = convert(p, to: pill).x
            let centers = pillLabels.map { ($0.layer.presentation()?.frame ?? $0.frame).midX }
            pressedStop = centers.indices.min { abs(centers[$0] - x) < abs(centers[$1] - x) }.map { pillStops[$0] }
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
                guard let self = self, self.gOn, self.gesture == nil else { return }
                self.gOpened = true; self.openDial()
            }
        }
    }

    private func arcPos(_ p: CGPoint) -> CGFloat {
        let r = dialR, cy = bounds.height - dH + 8 + r
        return atan2(p.x - bounds.midX, cy - p.y) * r
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touch, touches.contains(t) else { return }
        for sample in event?.coalescedTouches(for: t) ?? [t] { drag(sample) }
    }

    private func drag(_ t: UITouch) {
        let p = t.location(in: self)
        if gesture == nil {
            let length = hypot(p.x - origin.x, p.y - origin.y)
            guard length > 6 else { return }
            previous = CGPoint(x: origin.x + (p.x - origin.x) * 6 / length, y: origin.y + (p.y - origin.y) * 6 / length)
            gesture = ZoomGesture(zoom: motion.dial, lower: lo, upper: hi, logStops: mags,
                                  width: bounds.width, sweep: zspdMax, time: beganAt)
            holdTimer?.invalidate()
            openDial()
        }
        let radius = hypot(previous.x - bounds.midX, bounds.height - dH + 8 + dialR - previous.y)
        let travel = (arcPos(previous) - arcPos(p)) * min(1, radius / dialR)
        previous = p
        guard abs(travel) > 0.001, let value = gesture?.move(points: travel, time: t.timestamp) else { return }
        motion.follow(value)
        needsSettle = true
        wake()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touch, touches.contains(t) else { return }
        drag(t)
        endTouch(t, cancelled: false)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touch, touches.contains(t) else { return }
        endTouch(t, cancelled: true)
    }
    private func endTouch(_ t: UITouch, cancelled: Bool) {
        touch = nil; gOn = false; holdTimer?.invalidate()
        if let gesture = gesture {
            motion.follow(gesture.released(at: t.timestamp, cancelled: cancelled))
            self.gesture = nil
            needsSettle = true
        } else if !cancelled, !gOpened, let z = pressedStop {
            zoomTo(z)
        }
        pressedStop = nil
        if dialOpen { scheduleHide() }
        wake()
    }

    func zoomTo(_ z: CGFloat) {
        motion.tap(z)
        needsSettle = true
        updPill()
        wake()
    }

    private func wake() {
        guard link?.isPaused == true else { return }
        lastT = CACurrentMediaTime()
        link?.isPaused = false
    }

    fileprivate func tick(_ l: CADisplayLink) {
        let now = l.targetTimestamp
        guard now > lastT else { return }
        let dt = now - lastT
        lastT = now
        motion.advance(dt)
        let offset = gesture?.edgeOffset ?? 0
        edge += (offset - edge) * CGFloat(1 - exp(-dt / 0.045))
        if abs(edge - offset) < 0.0002 { edge = offset }
        let z = zoom
        if z != lastNotified { lastNotified = z; onZoom?(z) }
        if dialOpen { dial.setNeedsDisplay() } else { updPill() }
        guard !motion.isMoving, edge == offset else { return }
        l.isPaused = true
        if !gOn && needsSettle {
            needsSettle = false
            onSettle?(z)
        }
    }

    // MARK: 转盘开合
    private func openDial() {
        hideTimer?.invalidate()
        if dialOpen { return }
        dialOpen = true
        dial.transform = CGAffineTransform(translationX: 0, y: 50).scaledBy(x: 0.94, y: 0.94)
        UIView.animate(withDuration: 0.55, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
            self.dial.alpha = 1; self.dial.transform = .identity
            self.pill.alpha = 0; self.pill.transform = CGAffineTransform(scaleX: 0.7, y: 0.7).translatedBy(x: 0, y: 14)
        }
        dial.setNeedsDisplay()
        wake()
    }

    private func closeDial() {
        if gOn { return }
        guard dialOpen else { return }
        updPill()
        dialOpen = false
        UIView.animate(withDuration: 0.4, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
            self.dial.alpha = 0
            self.dial.transform = CGAffineTransform(translationX: 0, y: 50).scaledBy(x: 0.94, y: 0.94)
            self.pill.alpha = 1; self.pill.transform = .identity
        }
    }

    private func scheduleHide() {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 1.7, repeats: false) { [weak self] _ in self?.closeDial() }
    }

    // MARK: 转盘绘制（= JS drawDial）
    fileprivate func drawDial(in rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let W = dial.bounds.width, R = dialR, cx = W / 2, cy = 8 + R
        let lim = asin(min(1, (W / 2 + 34) / R))
        let cur = log(motion.dial) + edge, l0 = log(lo), px = pxln
        // 轨道弧线
        c.setStrokeColor(UIColor(white: 1, alpha: 0.2).cgColor)
        c.setLineWidth(1)
        let arc = UIBezierPath(arcCenter: CGPoint(x: cx, y: cy), radius: R - 0.5, startAngle: -.pi / 2 - lim, endAngle: -.pi / 2 + lim, clockwise: true)
        c.addPath(arc.cgPath); c.strokePath()

        let labelAttr: (CGFloat) -> [NSAttributedString.Key: Any] = { a in
            [.font: UIFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: UIColor(white: 1, alpha: 0.95 * a)]
        }
        let mmAttr: (CGFloat) -> [NSAttributedString.Key: Any] = { a in
            [.font: UIFont.systemFont(ofSize: 8.5, weight: .semibold), .foregroundColor: UIColor(white: 1, alpha: 0.5 * a)]
        }
        // 数字按优先级摆放，间距不足 34pt 的不画
        var show = Set<Int>(), placed: [CGFloat] = []
        for k in LPRI {
            guard let i = ticks.firstIndex(where: { $0.maj && $0.txt == k }) else { continue }
            let p = (ticks[i].l - cur) * px
            if abs(p) < 22 || abs(p) > W { continue }
            if placed.allSatisfy({ abs($0 - p) >= 34 }) { placed.append(p); show.insert(i) }
        }
        c.setLineCap(.round)
        for (i, t) in ticks.enumerated() {
            let th = (t.l - cur) * px / R
            if abs(th) > lim { continue }
            let a = max(0, 1 - pow(abs(th) / lim, 2) * 0.8) * (t.l < l0 - 0.001 ? 0.3 : 1)
            c.saveGState()
            c.translateBy(x: cx, y: cy)
            c.rotate(by: th)
            c.setStrokeColor(UIColor(white: 1, alpha: (t.maj ? 0.92 : 0.45) * a).cgColor)
            c.setLineWidth(t.maj ? 1.8 : 1)
            c.move(to: CGPoint(x: 0, y: -R + 14))
            c.addLine(to: CGPoint(x: 0, y: -R + 14 + (t.maj ? 18 : 9)))
            c.strokePath()
            if show.contains(i) {
                drawCentered(t.txt, at: CGPoint(x: 0, y: -R + 54), attrs: labelAttr(a))
                drawCentered("\(t.mm)MM", at: CGPoint(x: 0, y: -R + 67), attrs: mmAttr(a))
            }
            c.restoreGState()
        }
        // 指针 + 读数
        let yellow = UIColor(red: 1, green: 0.84, blue: 0.04, alpha: 1)
        c.setFillColor(yellow.cgColor)
        c.move(to: CGPoint(x: cx - 5, y: 2)); c.addLine(to: CGPoint(x: cx + 5, y: 2)); c.addLine(to: CGPoint(x: cx, y: 10.5))
        c.closePath(); c.fillPath()
        drawCentered(fmtZ(motion.dial), at: CGPoint(x: cx, y: 48),
                     attrs: [.font: UIFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: yellow])
    }

    private func drawCentered(_ s: String, at p: CGPoint, attrs: [NSAttributedString.Key: Any]) {
        let ns = s as NSString, sz = ns.size(withAttributes: attrs)
        ns.draw(at: CGPoint(x: p.x - sz.width / 2, y: p.y - sz.height / 2), withAttributes: attrs)
    }
}

/// 转盘画布
private final class DialCanvas: UIView {
    weak var owner: DualZoomControl?
    override func draw(_ rect: CGRect) { owner?.drawDial(in: rect) }
}

/// 避免 CADisplayLink 强引用 self
private final class WeakProxy {
    weak var target: DualZoomControl?
    init(_ t: DualZoomControl) { target = t }
    @objc func tick(_ l: CADisplayLink) { target?.tick(l) }
}
