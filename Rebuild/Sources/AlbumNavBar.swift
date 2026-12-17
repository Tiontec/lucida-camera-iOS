import UIKit

/// 全屏相册共用的工具栏。照片工具按媒体类型过滤。
enum AlbumAction: String {
    case edit = "编辑", palette = "调色盘", filter = "滤镜影调", spatial = "空间重构"
    case about = "关于", delete = "删除", mosaic = "马赛克", watermark = "水印"
    case apple = "苹果摄影风格 · HEIC"
    case erase = "魔法橡皮擦", expand = "扩图", share = "分享", models = "模型管理"
}

final class AlbumNavBar: UIView {
    var video = false { didSet { spatialButton.isHidden = video } }
    private let spatialButton = AlbumNavButton(symbol: "cube", tint: .white)
    var onAction: ((AlbumAction) -> Void)?

    /// 删除是否可点（和原来 `DualPhotoViewer.trash.isHidden` 一样的规则：只有系统相册资源能删，其它入口禁用但仍显示）
    var deleteEnabled: Bool = true { didSet { deleteButton.isEnabled = deleteEnabled; deleteButton.alpha = deleteEnabled ? 1 : 0.3 } }

    private let backdrop = DualBackdrop()
    private let stack = UIStackView()
    private let deleteButton = AlbumNavButton(symbol: "trash", tint: UIColor(red: 1, green: 0.38, blue: 0.35, alpha: 1))
    private let moreButton = AlbumNavButton(symbol: "ellipsis", tint: .white)
    private var morePanel: UIView?
    private var moreOpen = false
    private weak var dimCatcher: UIView?

    static let barHeight: CGFloat = 56

    init() {
        super.init(frame: .zero)
        backdrop.capsule = true
        backdrop.apply(glass: DualSettings.shared.glass, flat: UIColor(white: 0.11, alpha: 0.8))
        addSubview(backdrop)

        let slide = UIPanGestureRecognizer(target:self,action:#selector(slideTool(_:)))
        addGestureRecognizer(slide)
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 2
        addSubview(stack)

        let edit = AlbumNavButton(symbol: "pencil", tint: .white)
        let palette = AlbumNavButton(symbol: "paintpalette", tint: .white)
        let filter = AlbumNavButton(symbol: "camera.filters", tint: .white)
        let about = AlbumNavButton(symbol: "info.circle", tint: .white)
        for (btn, action) in [(edit, AlbumAction.edit), (palette, .palette), (filter, .filter), (spatialButton, .spatial), (about, .about)] {
            btn.accessibilityLabel = action.rawValue
            btn.addAction { [weak self] in self?.onAction?(action) }
            stack.addArrangedSubview(btn)
        }
        let spacer = UIView(); spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.widthAnchor.constraint(equalToConstant: 6).isActive = true
        stack.addArrangedSubview(spacer)
        deleteButton.accessibilityLabel = "删除"
        moreButton.accessibilityLabel = "更多工具"
        deleteButton.addAction { [weak self] in self?.onAction?(.delete) }
        stack.addArrangedSubview(deleteButton)
        let divider = UIView(); divider.backgroundColor = UIColor(white: 1, alpha: 0.2)
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 22).isActive = true
        stack.addArrangedSubview(divider)
        moreButton.addAction { [weak self] in self?.toggleMore() }
        stack.addArrangedSubview(moreButton)

        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: AlbumNavBar.barHeight).isActive = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds
        sendSubviewToBack(backdrop)
    }

    // MARK: - “更多”面板

    private weak var sliding: AlbumNavButton?
    @objc private func slideTool(_ gesture:UIPanGestureRecognizer) {
        let location = gesture.location(in:stack)
        let buttons = stack.arrangedSubviews.compactMap { $0 as? AlbumNavButton }.filter { !$0.isHidden && $0.isEnabled }
        let hit = buttons.first { $0.frame.insetBy(dx:-1,dy:-9).contains(location) }
        sliding?.backgroundColor = nil; sliding?.transform = .identity
        if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            sliding = nil
            if gesture.state == .ended,let b = hit,b !== deleteButton { b.sendActions(for:.touchUpInside) }
            return
        }
        if hit !== sliding && hit != nil { UISelectionFeedbackGenerator().selectionChanged() }
        sliding = hit
        hit?.layer.cornerRadius = 20
        hit?.backgroundColor = UIColor.white.withAlphaComponent(0.24)
        hit?.transform = CGAffineTransform(scaleX:1.12,y:1.12)
    }

    private func toggleMore() { setMoreOpen(!moreOpen) }

    func setMoreOpen(_ open: Bool) {
        guard open != moreOpen, let host = superview else { return }
        moreOpen = open
        if open {
            let catcher = UIView(frame: host.bounds)
            catcher.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            catcher.backgroundColor = .clear
            catcher.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dimTapped)))
            host.insertSubview(catcher, belowSubview: self)
            dimCatcher = catcher

            let panel = buildMorePanel()
            panel.alpha = 0
            panel.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
            host.addSubview(panel)
            NSLayoutConstraint.activate([
                panel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                panel.bottomAnchor.constraint(equalTo: topAnchor, constant: -10),
            ])
            morePanel = panel
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut]) {
                panel.alpha = 1; panel.transform = .identity
            }
        } else {
            dimCatcher?.removeFromSuperview(); dimCatcher = nil
            let panel = morePanel; morePanel = nil
            UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseIn], animations: {
                panel?.alpha = 0; panel?.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
            }, completion: { _ in panel?.removeFromSuperview() })
        }
    }

    @objc private func dimTapped() { setMoreOpen(false) }

    private func buildMorePanel() -> UIView {
        let bg = DualBackdrop(radius: 18)
        bg.apply(glass: DualSettings.shared.glass, flat: UIColor(white: 0.11, alpha: 0.9))
        bg.translatesAutoresizingMaskIntoConstraints = false

        let col = UIStackView()
        col.axis = .vertical
        col.translatesAutoresizingMaskIntoConstraints = false
        bg.isUserInteractionEnabled = true
        bg.contentView.addSubview(col)
        NSLayoutConstraint.activate([
            col.leadingAnchor.constraint(equalTo: bg.contentView.leadingAnchor),
            col.trailingAnchor.constraint(equalTo: bg.contentView.trailingAnchor),
            col.topAnchor.constraint(equalTo: bg.contentView.topAnchor, constant: 6),
            col.bottomAnchor.constraint(equalTo: bg.contentView.bottomAnchor, constant: -6),
        ])
        let items: [(String, AlbumAction)] = [
            ("camera.aperture", .apple), ("square.grid.3x3", .mosaic), ("textformat", .watermark), ("eraser", .erase),
            ("arrow.up.left.and.arrow.down.right", .expand), ("arrow.down.circle", .models), ("square.and.arrow.up", .share)]
        for (symbol, action) in items where !video || action == .share {
            col.addArrangedSubview(MoreRow(symbol: symbol, title: action.rawValue) { [weak self] in
                self?.setMoreOpen(false); self?.onAction?(action)
            })
        }
        bg.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        return bg
    }
}

/// 导航栏里的一个图标按钮：按下轻微缩放，松开弹回（没有单独的毛玻璃背景——背景是整条导航栏共用的那一个胶囊）
private final class AlbumNavButton: UIButton {
    private var action: (() -> Void)?

    init(symbol: String, tint: UIColor) {
        super.init(frame: .zero)
        setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)), for: .normal)
        tintColor = tint
        translatesAutoresizingMaskIntoConstraints = false
        let width = widthAnchor.constraint(equalToConstant: UIScreen.main.bounds.width < 360 ? 38 : 44)
        width.priority = UILayoutPriority(999)
        width.isActive = true
        heightAnchor.constraint(equalToConstant: 44).isActive = true
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }
    required init?(coder: NSCoder) { fatalError() }

    func addAction(_ a: @escaping () -> Void) { action = a }
    @objc private func tapped() { action?() }

    override var isHighlighted: Bool {
        didSet { UIView.animate(withDuration: 0.12) { self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.86, y: 0.86) : .identity } }
    }
}

/// “更多”面板里的一行（图标 + 文字），点击高亮
private final class MoreRow: UIView {
    private let action: () -> Void
    private let icon = UIImageView()
    private let label = UILabel()

    init(symbol: String, title: String, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)) ?? UIImage(systemName: "wand.and.stars")
        icon.tintColor = .white
        label.text = title; label.textColor = .white; label.font = .systemFont(ofSize: 14)
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.axis = .horizontal; row.spacing = 12; row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        heightAnchor.constraint(equalToConstant: 42).isActive = true
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18), row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped() { action() }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        backgroundColor = UIColor(white: 1, alpha: 0.1)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        backgroundColor = .clear
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        backgroundColor = .clear
    }
}
