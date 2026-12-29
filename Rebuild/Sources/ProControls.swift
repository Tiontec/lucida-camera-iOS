import UIKit

/// 专业 / 电影模式的分段选择器。自己画按钮：系统分段控件在部分机型上选中项的文字不显示，只剩色块。
/// 接口和 UISegmentedControl 保持一致，原有逻辑不用改。
final class ProChoice: UIControl {
    private var buttons: [UIButton] = []
    var selectedSegmentIndex = 0 { didSet { paint() } }
    override var isEnabled: Bool {
        didSet {
            isUserInteractionEnabled = isEnabled
            alpha = isEnabled ? 1 : 0.45
            accessibilityElementsHidden = !isEnabled
        }
    }

    init(items: [String]) {
        super.init(frame: .zero)
        backgroundColor = UIColor(white: 1, alpha: 0.08)
        layer.cornerRadius = 16; layer.cornerCurve = .continuous
        let stack = UIStackView()
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
        ])
        for (i, title) in items.enumerated() {
            let b = UIButton(type: .custom)
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
            b.titleLabel?.adjustsFontSizeToFitWidth = true
            b.titleLabel?.minimumScaleFactor = 0.7
            b.layer.cornerRadius = 14; b.layer.cornerCurve = .continuous
            b.addAction(UIAction { [weak self] _ in self?.pick(i) }, for: .touchUpInside)
            buttons.append(b); stack.addArrangedSubview(b)
        }
        paint()
    }
    required init?(coder: NSCoder) { fatalError() }

    func setEnabled(_ on: Bool, forSegmentAt i: Int) {
        guard buttons.indices.contains(i) else { return }
        buttons[i].isEnabled = on
        paint()
    }
    func isEnabledForSegment(at i: Int) -> Bool { buttons.indices.contains(i) && buttons[i].isEnabled }

    private func pick(_ i: Int) {
        guard isEnabled, isEnabledForSegment(at: i), i != selectedSegmentIndex else { return }
        selectedSegmentIndex = i
        sendActions(for: .valueChanged)
    }
    private func paint() {
        for (i, b) in buttons.enumerated() {
            let on = i == selectedSegmentIndex
            b.backgroundColor = on ? dualYellow : .clear
            b.setTitleColor(on ? .black : .white, for: .normal)
            b.alpha = b.isEnabled ? 1 : 0.35
            b.accessibilityTraits = on ? [.button, .selected] : .button
        }
    }
}

/// 参数格：上面是名称，下面是当前值；手动锁定的值显示为黄色。
final class ProDial: UIControl {
    private let name = UILabel(), value = UILabel()
    var manual = false { didSet { if oldValue != manual { value.textColor = manual ? dualYellow : .white } } }
    override var isSelected: Bool {
        didSet {
            name.textColor = isSelected ? dualYellow : UIColor(white: 1, alpha: 0.6)
            layer.borderWidth = isSelected ? 1 : 0
            accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
    }

    init(_ title: String) {
        super.init(frame: .zero)
        layer.cornerRadius = 12; layer.cornerCurve = .continuous
        layer.borderColor = dualYellow.cgColor
        name.text = title; name.textColor = UIColor(white: 1, alpha: 0.6)
        name.font = .systemFont(ofSize: 10, weight: .medium)
        value.text = "--"; value.textColor = .white
        value.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        let stack = UIStackView(arrangedSubviews: [name, value])
        stack.axis = .vertical; stack.alignment = .center; stack.spacing = 3
        stack.isUserInteractionEnabled = false
        for l in [name, value] { l.adjustsFontSizeToFitWidth = true; l.minimumScaleFactor = 0.6 }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
        ])
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ text: String) {
        guard value.text != text else { return }
        value.text = text; accessibilityValue = text
    }
}

/// 刻度尺拨盘：左右拖动选值，过一档震一下，松手停在整档上。
final class ProRuler: UIView, UIScrollViewDelegate {
    var onChange: ((Float) -> Void)?
    private let scroll = UIScrollView()
    private let ticks = ProTicks()
    private let needle = UIView()
    private var stops: [Float] = []
    private var index = 0
    private let click = UISelectionFeedbackGenerator()
    var isDragging: Bool { scroll.isTracking || scroll.isDragging || scroll.isDecelerating }

    override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.delegate = self
        scroll.showsHorizontalScrollIndicator = false
        scroll.decelerationRate = .fast
        scroll.contentInsetAdjustmentBehavior = .never
        needle.backgroundColor = dualYellow
        needle.isUserInteractionEnabled = false
        addSubview(scroll); scroll.addSubview(ticks); addSubview(needle)
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
    }
    required init?(coder: NSCoder) { fatalError() }

    func load(_ values: [Float], titles: [String], value: Float) {
        guard !values.isEmpty, values.count == titles.count else { return }
        stops = values
        ticks.titles = titles
        index = nearest(value)
        setNeedsLayout()
    }

    func stopScrolling() {
        scroll.setContentOffset(scroll.contentOffset, animated: false)
    }

    /// 自动档读数变化时让刻度跟着走；手指正在拨的时候不打扰
    func show(_ value: Float) {
        guard !isDragging, !stops.isEmpty else { return }
        let next = nearest(value)
        if next != index { index = next; place() }
    }

    private func nearest(_ value: Float) -> Int {
        stops.indices.min { abs(stops[$0] - value) < abs(stops[$1] - value) } ?? 0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.frame = bounds
        needle.frame = CGRect(x: bounds.midX - 1, y: 2, width: 2, height: 24)
        let length = CGFloat(max(0, stops.count - 1)) * ProTicks.gap
        ticks.frame = CGRect(x: -ProTicks.margin, y: 0, width: length + ProTicks.margin * 2, height: bounds.height)
        let side = bounds.width / 2
        scroll.contentInset = UIEdgeInsets(top: 0, left: side, bottom: 0, right: side)
        scroll.contentSize = CGSize(width: length, height: bounds.height)
        place()
    }

    private func place() {
        guard !isDragging else { return }
        scroll.contentOffset = CGPoint(x: CGFloat(index) * ProTicks.gap - scroll.contentInset.left, y: 0)
    }

    func scrollViewDidScroll(_ s: UIScrollView) {
        guard isDragging, !stops.isEmpty else { return }
        let raw = Int(((s.contentOffset.x + s.contentInset.left) / ProTicks.gap).rounded())
        let next = max(0, min(stops.count - 1, raw))
        guard next != index else { return }
        index = next
        click.selectionChanged()
        onChange?(stops[next])
    }

    func scrollViewWillEndDragging(_ s: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        let stop = ((targetContentOffset.pointee.x + s.contentInset.left) / ProTicks.gap).rounded()
        let bounded = max(0, min(CGFloat(stops.count - 1), stop))
        targetContentOffset.pointee.x = bounded * ProTicks.gap - s.contentInset.left
    }

    override func accessibilityIncrement() { step(1) }
    override func accessibilityDecrement() { step(-1) }
    private func step(_ delta: Int) {
        let next = max(0, min(stops.count - 1, index + delta))
        guard next != index, stops.indices.contains(next) else { return }
        index = next; place(); onChange?(stops[next])
    }
}

private final class ProTicks: UIView {
    static let gap: CGFloat = 14, margin: CGFloat = 30
    var titles: [String] = [] { didSet { setNeedsDisplay() } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; isOpaque = false; contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        let style: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: UIColor(white: 1, alpha: 0.75)]
        for (i, title) in titles.enumerated() {
            let x = ProTicks.margin + CGFloat(i) * ProTicks.gap
            UIColor(white: 1, alpha: title.isEmpty ? 0.4 : 0.9).setFill()
            UIRectFill(CGRect(x: x - 0.5, y: 6, width: 1, height: title.isEmpty ? 10 : 17))
            if !title.isEmpty {
                let text = title as NSString
                let size = text.size(withAttributes: style)
                text.draw(at: CGPoint(x: x - size.width / 2, y: 30), withAttributes: style)
            }
        }
    }
}

/// 电影画幅线：框外压暗。横持拍摄时按横画面来框。
final class ProFrameGuide: UIView {
    var ratio: CGFloat = 0 { didSet { setNeedsDisplay() } }
    var video = CGRect.zero { didSet { if oldValue != video { setNeedsDisplay() } } }
    var sideways = false { didSet { if oldValue != sideways { setNeedsDisplay() } } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; isOpaque = false; isUserInteractionEnabled = false; contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        guard ratio > 0, video.width > 0, video.height > 0 else { return }
        let w = sideways ? min(video.width, video.height / ratio) : video.width
        let h = sideways ? video.height : min(video.height, video.width / ratio)
        let box = CGRect(x: video.midX - w / 2, y: video.midY - h / 2, width: w, height: h)
        let outside = UIBezierPath(rect: video)
        outside.append(UIBezierPath(rect: box))
        outside.usesEvenOddFillRule = true
        UIColor(white: 0, alpha: 0.55).setFill(); outside.fill()
        UIColor(white: 1, alpha: 0.7).setStroke(); UIBezierPath(rect: box).stroke()
    }
}

enum ProStops {
    static let iso: [Float] = [25, 32, 40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800,
                               1000, 1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400, 8000, 10000, 12800]
    /// 快门分母（1/x 秒）
    static let speeds: [Float] = [1, 2, 4, 8, 15, 24, 30, 48, 50, 60, 80, 100, 120, 125, 160, 200, 250, 320, 400,
                                  500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400, 8000]
    /// 只留设备范围内的档位，两端补上设备的极限值
    static func fit(_ values: [Float], _ lo: Float, _ hi: Float) -> [Float] {
        let margin = (hi - lo) * 0.0005
        return [lo] + values.filter { $0 > lo + margin && $0 < hi - margin } + [hi]
    }
    static func timecode(_ seconds: Double, fps: Int) -> String {
        let rate = max(1, fps)
        let frames = Int((max(0, seconds) * Double(rate)).rounded(.down))
        let s = frames / rate
        return String(format: "%02d:%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60, frames % rate)
    }
}
