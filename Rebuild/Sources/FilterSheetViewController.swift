import UIKit

/// 滤镜影调卡片（多功能面板里点「滤镜影调」打开）：底部抽屉，横向 7 张缩略图（原画面 + 6 个滤镜）。
/// 点一张就生效（预览 / 拍照 / 录像都带上），再点一张就换；点外面、点横杠、往下拉都会收起。
/// 缩略图是用一张固定样张算出来的（颜色部分；清晰度 / 颗粒 / 光晕这类空间效果只在真正的画面里有）。
/// 呈现方式：overFullScreen（背后的相机画面保持运行，选的时候能直接看到取景框变化），不用动画呈现。
final class FilterSheetViewController: UIViewController, UIGestureRecognizerDelegate {
    /// 选了第 i 个（0 = 原画面）。滤镜本身已经由这里写进 FilterStore；这个回调只用来提示
    var onPick: ((Int) -> Void)?
    /// 正在录像：不让换滤镜
    var isBusy: (() -> Bool)?

    private let st = DualSettings.shared
    private let dim = UIView()
    private let sheet = UIView()
    private let sheetBg = DualBackdrop()
    private let grabber = UIView()
    private let titleLabel = UILabel(), descLabel = UILabel(), noteLabel = UILabel()
    private let scroll = UIScrollView()
    private var cards: [FilterCard] = []

    private let sideMargin: CGFloat = 12
    private let cardW: CGFloat = 96, cardH: CGFloat = 128, gap: CGFloat = 12
    private var bottomMargin: CGFloat = 40
    private var shown = false, closing = false
    private var lastSize = CGSize.zero

    /// 卡片总高 = 顶部（横杠 + 标题 + 说明）+ 缩略图一行 + 底部说明小字
    private let topH: CGFloat = 77                                              // 8 + 5 + 12 + 22 + 3 + 17 + 10
    private let bottomH: CGFloat = 34                                           // 4 + 14 + 16
    private var rowH: CGFloat { cardH + 53 }                                    // 上边距 6 + 图 + 7 + 名称 32 + 下边距 8
    private var sheetHeight: CGFloat { topH + rowH + bottomH }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        overrideUserInterfaceStyle = .dark

        dim.backgroundColor = .black; dim.alpha = 0
        dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismissSheet)))
        view.addSubview(dim)

        sheet.clipsToBounds = true
        sheet.layer.cornerRadius = 34; sheet.layer.cornerCurve = .continuous
        view.addSubview(sheet)
        if st.glass {                                              // 和多功能面板同一个底
            sheetBg.apply(glass: true)
        } else {
            sheetBg.effect = UIBlurEffect(style: .systemThickMaterialDark)
            sheetBg.backgroundColor = UIColor(white: 0.08, alpha: 0.45)
        }
        sheet.addSubview(sheetBg)

        grabber.backgroundColor = UIColor(white: 1, alpha: 0.35)
        grabber.layer.cornerRadius = 2.5
        sheet.addSubview(grabber)

        titleLabel.text = "滤镜影调"
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold); titleLabel.textColor = .white
        sheet.addSubview(titleLabel)
        descLabel.font = .systemFont(ofSize: 12.5); descLabel.textColor = UIColor(white: 1, alpha: 0.65)
        sheet.addSubview(descLabel)

        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.clipsToBounds = false
        sheet.addSubview(scroll)
        for (i, f) in FilterStore.items.enumerated() {
            let c = FilterCard(item: f, thumb: FilterThumbs.image(f, width: 192, height: 256))
            c.tag = i
            c.addTarget(self, action: #selector(cardTapped(_:)), for: .touchUpInside)
            scroll.addSubview(c)
            cards.append(c)
        }

        noteLabel.text = "均为模拟风格，参数仅作建议起点，并非官方滤镜或官方参数。"
        noteLabel.font = .systemFont(ofSize: 11); noteLabel.textColor = UIColor(white: 1, alpha: 0.5)
        noteLabel.textAlignment = .center; noteLabel.numberOfLines = 2
        sheet.addSubview(noteLabel)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        pan.delegate = self
        sheet.addGestureRecognizer(pan)
        refreshSelection()
    }

    // MARK: - 布局

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        dim.frame = view.bounds
        bottomMargin = max(view.safeAreaInsets.bottom, 4) + 8
        let w = view.bounds.width - sideMargin * 2, h = sheetHeight
        let baseY = view.bounds.height - bottomMargin - h
        sheet.bounds = CGRect(x: 0, y: 0, width: w, height: h)                    // 用 bounds + center，拖动 / 动画期间（transform 不是单位矩阵）也不会错位
        sheet.center = CGPoint(x: sideMargin + w / 2, y: baseY + h / 2)
        if !shown { sheet.transform = CGAffineTransform(translationX: 0, y: h + bottomMargin + 20) }
        sheetBg.frame = sheet.bounds
        grabber.frame = CGRect(x: (w - 40) / 2, y: 8, width: 40, height: 5)
        titleLabel.frame = CGRect(x: 20, y: 8 + 5 + 12, width: w - 40, height: 22)
        descLabel.frame = CGRect(x: 20, y: 8 + 5 + 12 + 22 + 3, width: w - 40, height: 17)
        scroll.frame = CGRect(x: 0, y: topH, width: w, height: rowH)
        let pad: CGFloat = 16
        for (i, c) in cards.enumerated() {
            let x: CGFloat = pad + CGFloat(i) * (cardW + gap)
            c.frame = CGRect(x: x, y: 6, width: cardW, height: cardH + 39)
        }
        let n = CGFloat(cards.count)
        let total: CGFloat = pad * 2 + n * cardW + (n - 1) * gap
        scroll.contentSize = CGSize(width: total, height: rowH)
        noteLabel.frame = CGRect(x: 16, y: scroll.frame.maxY + 4, width: w - 32, height: 14)
        if lastSize != view.bounds.size { lastSize = view.bounds.size; scrollToSelected(animated: false) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !shown else { return }
        shown = true
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.3, options: [.allowUserInteraction]) {
            self.sheet.transform = .identity
            self.dim.alpha = 0.12
        }
    }

    // MARK: - 选中

    private func refreshSelection() {
        let cur = FilterStore.selected
        for (i, c) in cards.enumerated() { c.isOn = (i == cur) }
        descLabel.text = FilterStore.items[max(0, min(FilterStore.items.count - 1, cur))].desc
    }

    private func scrollToSelected(animated: Bool) {
        let cur = FilterStore.selected
        guard cur < cards.count else { return }
        let c = cards[cur]
        let maxX = max(0, scroll.contentSize.width - scroll.bounds.width)
        let x = max(0, min(maxX, c.frame.midX - scroll.bounds.width / 2))
        scroll.setContentOffset(CGPoint(x: x, y: 0), animated: animated)
    }

    @objc private func cardTapped(_ c: UIControl) {
        if isBusy?() == true { return }
        FilterStore.select(c.tag)
        UISelectionFeedbackGenerator().selectionChanged()
        refreshSelection()
        onPick?(c.tag)
    }

    // MARK: - 收起

    @objc private func dismissSheet() {
        if closing { return }
        closing = true
        UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseIn, .beginFromCurrentState], animations: {
            self.sheet.transform = CGAffineTransform(translationX: 0, y: self.sheet.bounds.height + self.bottomMargin + 20)
            self.dim.alpha = 0
        }, completion: { _ in
            self.dismiss(animated: false)
        })
    }

    @objc private func pan(_ g: UIPanGestureRecognizer) {
        if closing { return }
        let dy = max(0, g.translation(in: view).y)
        switch g.state {
        case .changed:
            sheet.transform = CGAffineTransform(translationX: 0, y: dy)
            dim.alpha = 0.12 * max(0, 1 - dy / max(1, sheet.bounds.height))
        case .ended, .cancelled, .failed:
            if dy > 46 || g.velocity(in: view).y > 800 { dismissSheet() }
            else {
                UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                    self.sheet.transform = .identity; self.dim.alpha = 0.12
                }
            }
        default: break
        }
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let p = g as? UIPanGestureRecognizer else { return true }
        let v = p.velocity(in: view)
        return abs(v.y) > abs(v.x) && v.y > 0                       // 只响应往下拉；左右滑留给缩略图列表
    }

    func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }
}

/// 一张滤镜缩略图：圆角图 + 名称；选中时绿框、名称变绿
final class FilterCard: UIControl {
    private let img = UIImageView()
    private let nameLabel = UILabel()
    var isOn = false { didSet { restyle() } }

    init(item: FilterItem, thumb: UIImage?) {
        super.init(frame: .zero)
        img.image = thumb
        img.contentMode = .scaleAspectFill
        img.clipsToBounds = true
        img.layer.cornerRadius = 14; img.layer.cornerCurve = .continuous
        img.isUserInteractionEnabled = false
        addSubview(img)
        nameLabel.text = item.name
        nameLabel.font = .systemFont(ofSize: 12)
        nameLabel.textAlignment = .center; nameLabel.numberOfLines = 2
        nameLabel.isUserInteractionEnabled = false
        addSubview(nameLabel)
        accessibilityLabel = item.name
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func restyle() {
        img.layer.borderWidth = isOn ? 3 : 0
        img.layer.borderColor = UIColor(red: 0.369, green: 0.902, blue: 0.690, alpha: 1).cgColor
        nameLabel.textColor = isOn ? UIColor(red: 0.369, green: 0.902, blue: 0.690, alpha: 1) : UIColor(white: 1, alpha: 0.9)
        nameLabel.font = .systemFont(ofSize: 12, weight: isOn ? .semibold : .regular)
        accessibilityTraits = isOn ? [.button, .selected] : .button
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        img.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 128)
        nameLabel.frame = CGRect(x: 0, y: 128 + 7, width: bounds.width, height: 32)
    }

    override var isHighlighted: Bool {
        didSet { UIView.animate(withDuration: 0.12) { self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity } }
    }
}
