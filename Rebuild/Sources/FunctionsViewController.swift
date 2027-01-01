import UIKit

/// 多功能面板（相机底部快门旁的按键）：底部抽屉。
/// - 3 列圆形图标按钮；半屏（露出前两行）⇄ 近全屏 两档，手势跟手、松手吸附；点面板外面、或往下拉到底关闭。
/// - 按钮清单和状态都在 PanelRegistry.swift 里；灰色（.soon）的点击提示「未加入此功能」。
/// - 右上角齿轮 = 进设置；原来的「更多设置 / 预设顺序 / 关于」入口已经迁到设置里。
/// 呈现方式：overFullScreen（背后的相机画面保持运行），不用动画呈现（入场 / 退场动画自己做）。
final class FunctionsViewController: UIViewController {
    var onOpenSettings: (() -> Void)?
    var onOpenPalette: (() -> Void)?
    var onOpenAppleStyle: (() -> Void)?
    var onOpenRatio: (() -> Void)?
    /// 滤镜影调：关掉面板后打开滤镜卡片（录制中由相机页提示并拒绝）
    var onOpenFilter: (() -> Void)?
    /// 360° 全景：关掉面板后进入全景页面（导入 / 查看 / 导出）
    var onOpenPano: (() -> Void)?
    /// 专业模式：关掉面板后进入全屏手动相机（4.0.0）
    var onStudio: ((Bool) -> Void)?
    var onOpenPro: (() -> Void)?
    var onOpenCine: (() -> Void)?
    var onOpenLUT: (() -> Void)?
    /// 闪光灯：当前模式（0 关 / 1 自动 / 2 开）；点一下切到下一档，回调返回新的模式
    var flashMode = 0
    var onCycleFlash: (() -> Int)?
    /// 倒计时：当前秒数（0 关 / 3 / 5 / 10）；点一下切到下一档，回调返回新的秒数
    var timerSec = 0
    var onCycleTimer: (() -> Int)?
    /// 双摄开关：当前状态 / 请求切换（回调：最终状态，提示文字）
    var dualOn = false
    var onToggleDual: ((Bool, @escaping (Bool, String?) -> Void) -> Void)?

    /// 缩放展开（zoom transition 技能包）：返回「触发按钮」在屏幕（窗口）坐标里的矩形。
    /// 给了就从按钮位置弹性放大成面板、关闭时缩回按钮；不给 / 开了「减少动态效果」就用原来的抽屉动画。
    var sourceRect: (() -> CGRect)?
    var sourceRadius: CGFloat = 23
    private let endRadius: CGFloat = 34

    private let st = DualSettings.shared
    private let dim = UIView()
    private let sheet = UIView()
    private let sheetBg = DualBackdrop()
    private let grabber = UIView()
    private let editBtn = UIButton(type: .system)
    private let editBg = DualBackdrop()
    private var editingPanel = false
    private var sheetPan: UIPanGestureRecognizer!
    private var dragTile: PanelTile?
    private var curPitch: CGFloat = 112
    private let editPress = UILongPressGestureRecognizer()
    private let content = UIView()
    private var tiles: [PanelTile] = []
    private let toastBox = UIView()
    private let toastBg = DualBackdrop()
    private let toastLabel = UILabel()
    private var toastGen = 0

    private let sideMargin: CGFloat = 12
    private let headerH: CGFloat = 44
    private let minPitch: CGFloat = 112
    private var hMin: CGFloat = 300, hMax: CGFloat = 600, bottomMargin: CGFloat = 40
    private var sheetH: CGFloat = 0
    private var dragStartH: CGFloat = 0
    private var shown = false, closing = false, dualBusy = false
    private var lastSize = CGSize.zero

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        overrideUserInterfaceStyle = .dark

        dim.backgroundColor = .black; dim.alpha = 0
        dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dimTapped)))
        view.addSubview(dim)

        sheet.clipsToBounds = true
        sheet.layer.cornerRadius = 34; sheet.layer.cornerCurve = .continuous
        view.addSubview(sheet)
        if st.glass {
            sheetBg.apply(glass: true)
        } else {
            sheetBg.apply(glass: false, flat: UIColor(white: 0.08, alpha: 0.98))
        }
        sheet.addSubview(sheetBg)

        grabber.backgroundColor = UIColor(white: 1, alpha: 0.35)
        grabber.layer.cornerRadius = 2.5
        sheet.addSubview(grabber)

        // 右上角「编辑」⇄「完成」：编辑时可以长按拖动图标排序，点「完成」保存顺序
        editBg.capsule = true
        editBg.apply(glass: st.glass, flat: UIColor(white: 1, alpha: 0.16), interactive: true)
        sheet.addSubview(editBg)
        editBtn.setTitle("编辑", for: .normal)
        editBtn.setTitleColor(.white, for: .normal)
        editBtn.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        editBtn.addTarget(self, action: #selector(editTapped), for: .touchUpInside)
        sheet.addSubview(editBtn)

        sheet.addSubview(content)
        for it in PanelRegistry.ordered() where !(StudioProfile.current.hiddenTools ?? []).contains(it.id) {
            let t = PanelTile(item: it, glass: st.glass)
            if it.action == .toggleDual { t.active = dualOn }
            if it.action == .cycleFlash { t.active = flashMode != 0 }
            if it.action == .cycleTimer { t.active = timerSec != 0 }
            if it.action == .openFilter { t.active = FilterStore.isOn }
            t.addTarget(self, action: #selector(tileTapped(_:)), for: .touchUpInside)
            content.addSubview(t)
            tiles.append(t)
        }
        sheetPan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        sheet.addGestureRecognizer(sheetPan)
        editPress.addTarget(self, action: #selector(editPressed(_:)))
        editPress.minimumPressDuration = 0.22
        editPress.isEnabled = false
        content.addGestureRecognizer(editPress)

        toastBox.alpha = 0; toastBox.isUserInteractionEnabled = false
        toastBg.capsule = true
        toastBg.apply(glass: st.glass, flat: UIColor(white: 0.12, alpha: 0.92))
        toastLabel.textColor = .white; toastLabel.font = .systemFont(ofSize: 14, weight: .medium)
        toastLabel.textAlignment = .center; toastLabel.numberOfLines = 2
        toastBox.addSubview(toastBg); toastBox.addSubview(toastLabel)
        view.addSubview(toastBox)
    }

    // MARK: - 布局与高度

    private func computeMetrics() {
        let b = view.bounds
        let safe = view.safeAreaInsets
        bottomMargin = max(safe.bottom, 4) + 8
        hMax = max(320, b.height - (safe.top + 52) - bottomMargin)
        hMin = min(300, hMax - 40)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        dim.frame = view.bounds
        if lastSize != view.bounds.size {
            lastSize = view.bounds.size
            computeMetrics()
            if !shown { setHeight(0) }
            else if !closing { setHeight(sheetH <= 0 ? hMin : min(max(sheetH, hMin), hMax)) }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !shown else { return }
        shown = true
        computeMetrics()
        if let srcFn = sourceRect, !StudioProfile.current.reduced {
            // 面板先按最终位置排好版，再用 transform 把它「贴」到按钮上，然后弹性放大到位（不动布局，只动变换和圆角）
            let src = srcFn()
            setHeight(hMin)
            zoomVisual(0, src: src)
            content.alpha = 0                                      // 里面的内容晚一点淡入，缩放中不乱晃
            UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 1.0, initialSpringVelocity: 0,   // 1.0 = 不过冲、不回弹，只有先快后缓的丝滑到位
                           options: [.allowUserInteraction], animations: {
                self.sheet.transform = .identity
                self.sheet.layer.cornerRadius = self.endRadius
            }, completion: { _ in
                self.sheet.transform = .identity                   // 结束后变换完全复位，不污染后面的拖动 / 布局
                self.sheet.layer.cornerRadius = self.endRadius
            })
            UIView.animate(withDuration: 0.22, delay: 0.15, options: [.allowUserInteraction]) { self.content.alpha = 1 }
            return
        }
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.3, options: [.allowUserInteraction]) {
            self.setHeight(self.hMin)
        }
    }

    /// t：0 = 面板视觉上贴在按钮上，1 = 最终位置。只改 transform 和圆角。
    /// 缩放围绕面板中心，再平移补中心差；圆角被缩放拉扁，所以除以 sx 抵消，视觉圆角才是从小到大平滑长。
    private func zoomVisual(_ t: CGFloat, src: CGRect) {
        let size = sheet.bounds.size
        guard size.width > 1, size.height > 1, src.width > 1, src.height > 1 else { sheet.transform = .identity; return }
        let tc = sheet.center
        let sx = src.width / size.width + (1 - src.width / size.width) * t
        let sy = src.height / size.height + (1 - src.height / size.height) * t
        let cx = src.midX + (tc.x - src.midX) * t
        let cy = src.midY + (tc.y - src.midY) * t
        sheet.transform = CGAffineTransform(translationX: cx - tc.x, y: cy - tc.y).scaledBy(x: sx, y: sy)
        let r = sourceRadius + (endRadius - sourceRadius) * t
        sheet.layer.cornerRadius = r / max(sx, 0.001)
    }

    /// 把面板高度设成 h（拖动时每一帧都调；动画块里调就是动画）。按钮的行距随高度变大：半屏时紧凑，拉开后撑满
    private func setHeight(_ h: CGFloat) {
        sheetH = h
        let b = view.bounds
        let w = b.width - sideMargin * 2
        sheet.frame = CGRect(x: sideMargin, y: b.height - bottomMargin - h, width: w, height: h)
        sheetBg.frame = sheet.bounds
        grabber.frame = CGRect(x: (w - 40) / 2, y: 8, width: 40, height: 5)
        editBg.frame = CGRect(x: w - 14 - 64, y: 6, width: 64, height: 32)
        editBtn.frame = editBg.frame
        content.frame = CGRect(x: 0, y: headerH, width: w, height: max(0, h - headerH))
        let span = max(1, hMax - hMin)
        let t = max(0, min(1, (h - hMin) / span))
        let pMax = max(minPitch, (hMax - headerH - 20) / 4)
        let pitch = minPitch + (pMax - minPitch) * t
        curPitch = pitch
        let colW = w / 3
        let tileH: CGFloat = 68 + 30
        for (i, tile) in tiles.enumerated() where tile !== dragTile {
            tile.bounds = CGRect(x: 0, y: 0, width: colW, height: tileH)
            tile.center = CGPoint(x: colW * (CGFloat(i % 3) + 0.5), y: 8 + pitch * CGFloat(i / 3) + tileH / 2)
        }
        dim.alpha = 0.32 * t
    }

    // MARK: - 手势

    @objc private func pan(_ g: UIPanGestureRecognizer) {
        if closing { return }
        switch g.state {
        case .began:
            dragStartH = sheetH
        case .changed:
            var h = dragStartH - g.translation(in: view).y
            if h > hMax { h = hMax + (h - hMax) * 0.25 }     // 上拉过头有阻尼
            setHeight(max(0, h))
        case .ended, .cancelled, .failed:
            settle(velocity: g.velocity(in: view).y)          // 正数 = 向下
        default:
            break
        }
    }

    private func settle(velocity v: CGFloat) {
        var target: CGFloat
        if v > 800 {
            if sheetH > hMin + 30 { target = hMin } else { dismissPanel(); return }
        } else if v < -800 {
            target = hMax
        } else if sheetH < hMin * 0.7 {
            dismissPanel(); return
        } else {
            target = sheetH < (hMin + hMax) / 2 ? hMin : hMax
        }
        target = max(hMin, min(hMax, target))
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.setHeight(target)
        }
    }

    @objc private func dimTapped() { if editingPanel { finishEditing() } else { dismissPanel() } }

    /// 面板收下去再关掉；then 在关掉之后执行（比如接着打开调色盘 / 设置）
    /// overlap = true：下一段动画（调色盘从下方升起）不等本面板完全消失，缩回进行到约六成时就开始，两段首尾相接、
    /// 屏幕上不会出现「空一下」。只有下一段动画不需要先把本控制器撤掉时才能用（调色盘不需要；弹别的页面的都不用）。
    private func dismissPanel(overlap: Bool = false, then: (() -> Void)? = nil) {
        if closing { return }
        closing = true
        if let srcFn = sourceRect, !StudioProfile.current.reduced {
            // 缩回「现在」的按钮位置（关闭时重新取，转屏 / 滚动后按钮可能挪了）；先缓后快，没有回弹
            let src = srcFn()
            var thenFired = false
            func fireThen() { if !thenFired { thenFired = true; then?() } }
            UIView.animate(withDuration: 0.34, delay: 0, options: [.curveEaseIn, .beginFromCurrentState], animations: {
                self.zoomVisual(0, src: src)
                self.content.alpha = 0
                self.dim.alpha = 0
            }, completion: { _ in
                // 关键：动画结束时面板「停在缩小后的位置」并且已经看不见，直接撤掉控制器。
                // 以前这里把 transform 复位成整张大小，圆角还是缩放时算出的巨大数值，撤掉前会闪出一个大胶囊（录屏里约 0.13 秒）。
                self.sheet.isHidden = true
                self.dismiss(animated: false) { fireThen() }
            })
            // 最后一小段把面板本身淡掉，缩到按钮上时「融进」按钮，不是啪地消失
            UIView.animate(withDuration: 0.12, delay: 0.22, options: [.curveLinear, .beginFromCurrentState]) { self.sheet.alpha = 0 }
            if overlap { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { fireThen() } }
            return
        }
        UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseIn, .beginFromCurrentState], animations: {
            self.setHeight(0)
        }, completion: { _ in
            self.dismiss(animated: false) { then?() }
        })
    }

    // MARK: - 点击

    // MARK: - 编辑排序

    @objc private func editTapped() {
        if editingPanel { finishEditing(); return }
        editingPanel = true
        editBtn.setTitle("完成", for: .normal); editBtn.setTitleColor(dualYellow, for: .normal)
        sheetPan.isEnabled = false; editPress.isEnabled = true
        for (i, t) in tiles.enumerated() { wiggle(t, phase: Double(i)) }
        if sheetH < hMax - 1 {
            UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) { self.setHeight(self.hMax) }
        }
    }

    private func finishEditing() {
        editingPanel = false
        editBtn.setTitle("编辑", for: .normal); editBtn.setTitleColor(.white, for: .normal)
        sheetPan.isEnabled = true; editPress.isEnabled = false
        tiles.forEach { $0.layer.removeAnimation(forKey: "wiggle"); $0.transform = .identity }
        st.panelOrder = tiles.map { $0.item.id }
    }

    private func wiggle(_ t: PanelTile, phase: Double) {
        let a = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        a.values = [-0.035, 0.035, -0.035]
        a.duration = 0.28 + 0.02 * (phase.truncatingRemainder(dividingBy: 3))
        a.repeatCount = .infinity
        t.layer.add(a, forKey: "wiggle")
    }

    @objc private func editPressed(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: content)
        switch g.state {
        case .began:
            guard let t = tiles.first(where: { $0.frame.contains(p) }) else { return }
            dragTile = t
            t.layer.removeAnimation(forKey: "wiggle")
            content.bringSubviewToFront(t)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            UIView.animate(withDuration: 0.2) { t.transform = CGAffineTransform(scaleX: 1.12, y: 1.12); t.alpha = 0.92 }
        case .changed:
            guard let t = dragTile, let cur = tiles.firstIndex(where: { $0 === t }) else { return }
            t.center = p
            let colW = content.bounds.width / 3
            let col = max(0, min(2, Int(p.x / colW)))
            let row = max(0, Int((p.y - 8) / max(1, curPitch)))
            let idx = min(tiles.count - 1, row * 3 + col)
            if idx != cur {
                tiles.remove(at: cur); tiles.insert(t, at: idx)
                UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) { self.setHeight(self.sheetH) }
            }
        case .ended, .cancelled, .failed:
            guard let t = dragTile else { return }
            dragTile = nil
            UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                t.transform = .identity; t.alpha = t.item.state == .soon ? 0.38 : 1; self.setHeight(self.sheetH)
            }
            wiggle(t, phase: 1)
        default: break
        }
    }

    @objc private func tileTapped(_ t: UIControl) {
        guard !closing, !editingPanel, let tile = t as? PanelTile else { return }
        if tile.item.state == .soon { showToast(SettingsRegistry.panelSoonToast); return }
        perform(tile)
    }

    /// 各按钮的点击动作；新功能做好后在这里接上
    private func perform(_ tile: PanelTile) {
        switch tile.item.action {
        case .openPalette:
            let cb = onOpenPalette
            dismissPanel(overlap: true) { cb?() }
        case .openAppleStyle:
            let cb = onOpenAppleStyle
            dismissPanel { cb?() }
        case .toggleDual:
            guard !dualBusy, let toggle = onToggleDual else { return }
            dualBusy = true
            tile.isEnabled = false
            toggle(!dualOn) { [weak self, weak tile] isOn, msg in
                guard let self = self else { return }
                self.dualBusy = false
                self.dualOn = isOn
                tile?.isEnabled = true
                tile?.active = isOn
                self.showToast(msg ?? (isOn ? "双摄已开启" : "双摄已关闭"))
            }
        case .openRatio:
            let cb = onOpenRatio
            dismissPanel { cb?() }
        case .openFilter:
            let cb = onOpenFilter
            dismissPanel { cb?() }
        case .openPano:
            let cb = onOpenPano
            dismissPanel { cb?() }
        case .openLUT:
            let cb = onOpenLUT
            dismissPanel { cb?() }
        case .openFilm:
            let cb = onOpenCine
            dismissPanel { cb?() }
        case .openSkins:
            let callback = onStudio
            let skins = tile.item.action == .openSkins
            dismissPanel { callback?(skins) }
        case .openPro:
            let cb = onOpenPro
            dismissPanel { cb?() }
        case .cycleFlash:
            guard let cycle = onCycleFlash else { return }
            flashMode = cycle()
            tile.active = flashMode != 0
            showToast(["闪光灯：关", "闪光灯：自动（暗处才闪）", "闪光灯：开"][flashMode])
        case .cycleTimer:
            guard let cycle = onCycleTimer else { return }
            timerSec = cycle()
            tile.active = timerSec != 0
            showToast(timerSec == 0 ? "倒计时：关" : "倒计时：\(timerSec) 秒（点快门后倒数，再点一下取消）")
        case .none:
            showToast(SettingsRegistry.panelSoonToast)
        }
    }

    // MARK: - 提示条（浮在面板上方）

    private func showToast(_ s: String) {
        toastGen += 1
        let gen = toastGen
        toastLabel.text = s
        let maxW = view.bounds.width - 40
        let textW = min(maxW - 32, toastLabel.sizeThatFits(CGSize(width: maxW - 32, height: 60)).width)
        let w = textW + 32
        let hgt: CGFloat = toastLabel.numberOfLines == 2 && textW >= maxW - 33 ? 52 : 38
        let y = max(view.safeAreaInsets.top + 8, sheet.frame.minY - 12 - hgt)
        toastBox.frame = CGRect(x: (view.bounds.width - w) / 2, y: y, width: w, height: hgt)
        toastBg.frame = toastBox.bounds
        toastLabel.frame = toastBox.bounds.insetBy(dx: 16, dy: 4)
        view.bringSubviewToFront(toastBox)
        UIView.animate(withDuration: 0.18) { self.toastBox.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self = self, self.toastGen == gen else { return }
            UIView.animate(withDuration: 0.25) { self.toastBox.alpha = 0 }
        }
    }
}

// MARK: - 面板里的小控件

/// 圆形图标按钮（齿轮用）：玻璃 / 平面两种底
final class PanelCircle: UIControl {
    private let bg = DualBackdrop()
    private let icon = UIImageView()

    init(symbols: [String], pointSize: CGFloat, glass: Bool) {
        super.init(frame: .zero)
        bg.capsule = true
        bg.apply(glass: glass, flat: UIColor(white: 1, alpha: 0.16), interactive: true)
        addSubview(bg)
        icon.contentMode = .center; icon.tintColor = .white; icon.isUserInteractionEnabled = false
        icon.image = PanelRegistry.symbol(symbols, size: pointSize, weight: .semibold)
        addSubview(icon)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        bg.frame = bounds
        icon.frame = bounds
    }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: -6, dy: -6).contains(point) }
    override var isHighlighted: Bool {
        didSet { UIView.animate(withDuration: 0.12) { self.alpha = self.isHighlighted ? 0.6 : 1 } }
    }
}

/// 面板里的一个功能按钮：圆形图标 + 下面的文字。soon 的整个变灰；active（如双摄已开）高亮成黄色
final class PanelTile: UIControl {
    let item: PanelItem
    private let glass: Bool
    private let circle = DualBackdrop()
    private let icon = UIImageView()
    private let label = UILabel()
    var active = false { didSet { restyle() } }

    init(item: PanelItem, glass: Bool) {
        self.item = item
        self.glass = glass
        super.init(frame: .zero)
        circle.capsule = true
        addSubview(circle)
        icon.contentMode = .center; icon.isUserInteractionEnabled = false
        icon.image = PanelRegistry.symbol(item.symbols, size: 26)
        addSubview(icon)
        label.text = item.title
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 14, weight: .regular)
        label.isUserInteractionEnabled = false
        addSubview(label)
        alpha = item.state == .soon ? 0.38 : 1
        accessibilityLabel = item.title
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func restyle() {
        let on = active && item.state == .enabled
        let flat = on ? dualYellow.withAlphaComponent(0.30) : UIColor(white: 1, alpha: 0.16)
        circle.apply(glass: glass, flat: flat, interactive: false, tint: on ? dualYellow.withAlphaComponent(0.35) : nil)
        icon.tintColor = on ? dualYellow : .white
        label.textColor = on ? dualYellow : .white
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let d: CGFloat = 68
        circle.frame = CGRect(x: (bounds.width - d) / 2, y: 0, width: d, height: d)
        icon.frame = circle.frame
        label.frame = CGRect(x: 0, y: d + 8, width: bounds.width, height: 20)
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.93, y: 0.93) : .identity
            }
        }
    }
}
