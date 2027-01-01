import UIKit
import UniformTypeIdentifiers

/// 功能面板「LUT」：底部弹出的横滑卡片，点一张立即套到取景与成片；末尾卡片导入新 LUT。
final class LUTStripViewController: UIViewController, UIDocumentPickerDelegate {
    private let scroll = UIScrollView()
    private let row = UIStackView()
    private var names: [String] = []
    private var cards: [UIButton] = []
    private var sample = CIImage(color: .gray)
    private let context = CIContext()

    init(sample photo: UIImage?) {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen      // 相机页不会消失，取景保持运行
        sample = photo.flatMap { CIImage(image: $0) } ?? LUTStripViewController.gradient()
    }
    required init?(coder: NSCoder) { fatalError() }

    private static func gradient() -> CIImage {
        let filter = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 192, y: 144),
            "inputColor0": CIColor(red: 0.16, green: 0.32, blue: 0.55),
            "inputColor1": CIColor(red: 0.95, green: 0.72, blue: 0.45)])
        return (filter?.outputImage ?? CIImage(color: .gray)).cropped(to: CGRect(x: 0, y: 0, width: 192, height: 144))
    }

    static func display(_ name: String) -> String {
        guard name.hasSuffix(".lut") else { return name }
        let stem = (name as NSString).deletingPathExtension
        if let dash = stem.lastIndex(of: "-") { return String(stem[..<dash]) }   // 去掉导入时加的随机后缀
        return stem
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear
        let outside = UIButton(type: .custom)
        outside.accessibilityLabel = "关闭 LUT 选择"
        outside.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        let panel = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterialDark))
        panel.layer.cornerRadius = 24; panel.layer.cornerCurve = .continuous; panel.clipsToBounds = true
        panel.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        let title = UILabel(); title.text = "影调 LUT"; title.textColor = .white
        title.font = .systemFont(ofSize: 18, weight: .bold)
        let hint = UILabel(); hint.text = "左右滑动选择，滑到最后可导入自己的 LUT"
        hint.textColor = UIColor(white: 1, alpha: 0.6); hint.font = .systemFont(ofSize: 12)
        scroll.showsHorizontalScrollIndicator = false
        row.spacing = 14
        for v in [outside, panel, title, hint, scroll, row] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(outside); view.addSubview(panel)
        panel.contentView.addSubview(title); panel.contentView.addSubview(hint); panel.contentView.addSubview(scroll)
        scroll.addSubview(row)
        NSLayoutConstraint.activate([
            outside.topAnchor.constraint(equalTo: view.topAnchor), outside.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            outside.trailingAnchor.constraint(equalTo: view.trailingAnchor), outside.bottomAnchor.constraint(equalTo: panel.topAnchor),
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor), panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            title.topAnchor.constraint(equalTo: panel.contentView.topAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: 20),
            hint.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3), hint.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            scroll.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 96),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        reload()
    }

    private func reload() {
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        cards = []
        names = Cinema.stock + Cinema.files
        for (i, name) in names.enumerated() { row.addArrangedSubview(card(LUTStripViewController.display(name), i)) }
        row.addArrangedSubview(card("导入 LUT", nil))
        mark()
        renderThumbnails()
    }

    private func card(_ title: String, _ index: Int?) -> UIView {
        let button = UIButton(type: .custom)
        button.backgroundColor = UIColor(white: 1, alpha: 0.08)
        button.layer.cornerRadius = 10; button.clipsToBounds = true
        button.tintColor = .white
        button.accessibilityLabel = title
        if index == nil {
            button.setImage(UIImage(systemName: "plus"), for: .normal)
        } else {
            button.contentHorizontalAlignment = .fill; button.contentVerticalAlignment = .fill
            button.imageView?.contentMode = .scaleAspectFill
            cards.append(button)
        }
        button.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            guard let i = index else { self.pick(); return }
            Cinema.choice = self.names[i]
            self.mark()
        }, for: .touchUpInside)
        let label = UILabel(); label.text = title; label.textColor = .white
        label.font = .systemFont(ofSize: 12); label.textAlignment = .center
        button.widthAnchor.constraint(equalToConstant: 96).isActive = true
        button.heightAnchor.constraint(equalToConstant: 72).isActive = true
        label.widthAnchor.constraint(equalToConstant: 96).isActive = true
        let stack = UIStackView(arrangedSubviews: [button, label])
        stack.axis = .vertical; stack.spacing = 6
        return stack
    }

    private func mark() {
        for (i, button) in cards.enumerated() {
            button.layer.borderWidth = names[i] == Cinema.choice ? 3 : 0
            button.layer.borderColor = dualYellow.cgColor
        }
    }

    private func renderThumbnails() {
        let list = names, targets = cards, source = sample, renderer = context
        DispatchQueue.global(qos: .userInitiated).async {
            let k = 192 / max(source.extent.width, 1)
            let small = source.transformed(by: CGAffineTransform(scaleX: k, y: k))
            for (i, name) in list.enumerated() {
                let out = Cinema.process(small, name: name, amount: 1, sharpen: false)
                guard let cg = renderer.createCGImage(out, from: small.extent) else { continue }
                DispatchQueue.main.async { targets[i].setImage(UIImage(cgImage: cg), for: .normal) }
            }
        }
    }

    private func pick() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try LUTStripViewController.importLUT(url) }
            DispatchQueue.main.async {
                switch result {
                case .success: self.reload()
                case .failure(let error): self.panoAlert("导入失败", error.localizedDescription)
                }
            }
        }
    }

    private static func importLUT(_ url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= 25_000_000 else { throw PanoError.message("请选择小于 25 MB 的文件") }
        guard url.pathExtension.lowercased() == "zip" else { try Cinema.add(data, name: url.lastPathComponent); return }
        var added = 0
        for (name, bytes) in try PanoStore.readZip(data, limit: 48_000_000)
        where added < 12 && !name.hasPrefix("__MACOSX") && ["cube", "png", "jpg"].contains((name as NSString).pathExtension.lowercased()) {
            if (try? Cinema.add(bytes, name: name)) != nil { added += 1 }
        }
        guard added > 0 else { throw PanoError.message("包内没有可用 LUT") }
    }
}
