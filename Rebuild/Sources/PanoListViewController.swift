import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// 360° 球形全景（3.5.0，第一小版）：从多功能面板的「360° 全景」进来。
/// 这一版能做：导入 .sphere 文件和普通 2:1 全景图（相册 / 文件）、列表管理、拖动环视查看（双指缩放）、导出 .sphere / JPG、重命名、删除。
/// 这一版还没有：拍摄 / 拼接（下一版）。数据只在本机（应用私有目录），不联网。
final class PanoListViewController: UIViewController, UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
    private let store = PanoStore.shared
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let gridStack = UIStackView()
    private let emptyLabel = UILabel()
    private let selectPill = UIButton(type: .system)
    private var busy = false
    private var selecting = false
    private var selection = Set<String>()
    private let batchBar = UIStackView()
    private let shareButton = UIButton(type: .system)
    private let removeButton = UIButton(type: .system)
    private let allButton = UIButton(type: .system)
    private weak var heroRow: UIView?
    private weak var helpText: UIView?
    private static let maxImportBytes = 200 * 1024 * 1024
    private static let yellow = UIColor(red: 1.0, green: 0.839, blue: 0.039, alpha: 1)
    private static let bg = UIColor(red: 0.043, green: 0.043, blue: 0.051, alpha: 1)

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - 界面

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PanoListViewController.bg
        overrideUserInterfaceStyle = .dark
        buildHeader()
        buildBody()
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    private func buildHeader() {
        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
        back.tintColor = .white
        back.backgroundColor = UIColor(white: 1, alpha: 0.10)
        back.layer.cornerRadius = 20
        back.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        let title = UILabel()
        title.text = "360° 全景"
        title.font = .systemFont(ofSize: 17, weight: .semibold); title.textColor = .white; title.textAlignment = .center

        selectPill.setTitle("选择", for: .normal)
        selectPill.titleLabel?.font = .systemFont(ofSize: 14)
        selectPill.tintColor = .white
        selectPill.backgroundColor = UIColor(white: 1, alpha: 0.10)
        selectPill.layer.cornerRadius = 19
        selectPill.contentEdgeInsets = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        selectPill.addTarget(self, action: #selector(selectTapped), for: .touchUpInside)

        for v in [back, title, selectPill] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12), back.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            back.widthAnchor.constraint(equalToConstant: 40), back.heightAnchor.constraint(equalToConstant: 40),
            selectPill.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12), selectPill.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            selectPill.heightAnchor.constraint(equalToConstant: 38),
            title.centerXAnchor.constraint(equalTo: view.centerXAnchor), title.centerYAnchor.constraint(equalTo: back.centerYAnchor),
        ])
    }

    private func buildBody() {
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.showsVerticalScrollIndicator = false
        view.addSubview(scroll)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: g.topAnchor, constant: 56),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        content.axis = .vertical; content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 6),
            content.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -16),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -(24 + 20)),
        ])

        // 两个大按钮
        let shoot = bigButton("拍摄全景", main: true, #selector(shootTapped))
        let imp = bigButton("导入球形全景", main: false, #selector(importTapped))
        let hero = UIStackView(arrangedSubviews: [shoot, imp])
        hero.axis = .horizontal; hero.spacing = 10; hero.distribution = .fillEqually
        hero.heightAnchor.constraint(equalToConstant: 92).isActive = true
        heroRow = hero
        content.addArrangedSubview(hero)
        batchBar.distribution = .fillEqually
        batchBar.spacing = 6
        for b in [allButton, shareButton, removeButton] {
            b.heightAnchor.constraint(equalToConstant: 44).isActive = true
            b.backgroundColor = UIColor(white: 1, alpha: 0.1)
            b.layer.cornerRadius = 18
            b.tintColor = b === removeButton ? .systemRed : .white
            batchBar.addArrangedSubview(b)
        }
        allButton.addTarget(self, action: #selector(toggleAllPanoramas), for: .touchUpInside)
        shareButton.addTarget(self, action: #selector(shareSelection), for: .touchUpInside)
        removeButton.addTarget(self, action: #selector(removeSelection), for: .touchUpInside)
        content.addArrangedSubview(batchBar)

        // 说明
        let note = PanoPaddedLabel(); helpText = note
        note.text = "数据只在本机：拍摄、拼接、导入、查看都在你的手机里完成，不会上传到任何服务器。这个列表保存在应用自己的目录里，删除应用会让它消失；想长期保存请点全景右下角「···」或查看页菜单里的「导出」，得到 .sphere 文件，存到「文件」里，随时可以重新导入（网页版澄影的 .sphere 也能导入）。"
        note.font = .systemFont(ofSize: 12.5); note.textColor = UIColor(white: 1, alpha: 0.55); note.numberOfLines = 0
        note.backgroundColor = UIColor(white: 1, alpha: 0.05)
        note.layer.cornerRadius = 16; note.clipsToBounds = true
        note.insets = UIEdgeInsets(top: 11, left: 14, bottom: 11, right: 14)
        content.addArrangedSubview(note)

        gridStack.axis = .vertical; gridStack.spacing = 12
        content.addArrangedSubview(gridStack)

        emptyLabel.text = "还没有全景\n点「导入球形全景」打开 .sphere 文件或 2:1 全景图"
        emptyLabel.font = .systemFont(ofSize: 13.5); emptyLabel.textColor = UIColor(white: 1, alpha: 0.45)
        emptyLabel.numberOfLines = 0; emptyLabel.textAlignment = .center
        content.addArrangedSubview(emptyLabel)
    }

    private func bigButton(_ t: String, main: Bool, _ action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(t, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        b.setTitleColor(main ? UIColor(red: 0.106, green: 0.082, blue: 0, alpha: 1) : .white, for: .normal)
        b.backgroundColor = main ? PanoListViewController.yellow : UIColor(white: 1, alpha: 0.08)
        b.layer.cornerRadius = 24; b.layer.cornerCurve = .continuous
        b.addTarget(self, action: action, for: .touchUpInside)
        return b
    }

    // MARK: - 列表

    private func refresh() {
        for v in gridStack.arrangedSubviews { gridStack.removeArrangedSubview(v); v.removeFromSuperview() }
        let items = store.list()
        selection.formIntersection(items.map { $0.id })
        if items.isEmpty { selecting = false }
        selectPill.isEnabled = !items.isEmpty && !busy
        selectPill.setTitle(selecting ? "取消" : "选择", for: .normal)
        batchBar.isHidden = !selecting
        heroRow?.isHidden = selecting; helpText?.isHidden = selecting
        syncSelection(total: items.count)
        emptyLabel.isHidden = !items.isEmpty
        var i = 0
        while i < items.count {
            var cells: [UIView] = [makeCard(items[i])]
            cells.append(i + 1 < items.count ? makeCard(items[i + 1]) : UIView())
            let row = UIStackView(arrangedSubviews: cells)
            row.axis = .horizontal; row.spacing = 12; row.distribution = .fillEqually; row.alignment = .top
            gridStack.addArrangedSubview(row)
            i += 2
        }
    }

    private func makeCard(_ m: PanoMeta) -> UIView {
        let card = PanoCard(meta: m, thumb: store.readThumb(m.id).flatMap { UIImage(data: $0) })
        if selecting {
            card.showSelection(selection.contains(m.id))
            let toggle = { [weak self, weak card] in
                guard let self = self, !self.busy else { return }
                if !self.selection.insert(m.id).inserted { self.selection.remove(m.id) }
                card?.showSelection(self.selection.contains(m.id))
                self.syncSelection(total: self.store.list().count)
            }
            card.onOpen = toggle
            card.onMore = { _ in toggle() }
            return card
        }
        card.onOpen = { [weak self] in self?.openViewer(m) }
        card.onMore = { [weak self] src in self?.itemMenu(m, source: src) }
        return card
    }

    @objc private func selectTapped() {
        guard !busy else { return }
        selecting.toggle(); selection.removeAll(); refresh()
        scroll.setContentOffset(.zero, animated: false)
    }

    private func syncSelection(total: Int) {
        allButton.setTitle(selection.count == total ? "取消全选" : "全选", for: .normal)
        shareButton.setTitle("导出 \(selection.count)", for: .normal)
        removeButton.setTitle("删除", for: .normal)
        shareButton.isEnabled = !selection.isEmpty && !busy
        removeButton.isEnabled = shareButton.isEnabled
    }

    @objc private func toggleAllPanoramas() {
        guard !busy else { return }
        let ids = store.list().map { $0.id }
        selection = selection.count == ids.count ? [] : Set(ids)
        refresh()
    }

    @objc private func removeSelection() {
        let ids = selection
        guard !busy, !ids.isEmpty else { return }
        let box = UIAlertController(title: "删除选中的 \(ids.count) 个全景？", message: "将移除本机全景及其原始帧，已导出的文件不受影响。此操作无法撤销。", preferredStyle: .alert)
        box.addAction(UIAlertAction(title: "取消", style: .cancel))
        box.addAction(UIAlertAction(title: "删除", style: .destructive) { _ in
            var failed = 0
            for id in ids { do { try self.store.delete(id) } catch { failed += 1 } }
            self.selecting = failed > 0; self.refresh()
            if failed > 0 { self.panoAlert("删除未完成", "\(failed) 个文件删除失败。") }
        })
        present(box, animated: true)
    }

    @objc private func shareSelection() {
        guard !busy, !selection.isEmpty else { return }
        let box = UIAlertController(title: "导出选中的 \(selection.count) 个全景", message: nil, preferredStyle: .actionSheet)
        for (title, full) in [("完整工程（.sphere）", true), ("全景图片", false)] {
            box.addAction(UIAlertAction(title: title, style: .default) { _ in self.exportSelection(full: full) })
        }
        box.addAction(UIAlertAction(title: "取消", style: .cancel))
        box.popoverPresentationController?.sourceView = shareButton
        present(box, animated: true)
    }

    private func exportSelection(full: Bool) {
        let items = store.list().filter { selection.contains($0.id) }
        guard !busy, !items.isEmpty else { return }
        busy = true; view.isUserInteractionEnabled = false
        shareButton.setTitle("准备中…", for: .normal)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = store
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () throws -> [URL] in
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                return try items.enumerated().map { index, item in
                    try autoreleasepool {
                        let value: (Data,String)
                        if full { value = (try files.buildExport(item.id), "sphere") }
                        else { value = try files.readPanorama(item.id) }
                        let url = folder.appendingPathComponent("\(index+1)-\(PanoStore.safeFile(item.name)).\(value.1)")
                        try value.0.write(to: url, options: .atomic)
                        return url
                    }
                }
            }
            DispatchQueue.main.async {
                self.busy = false; self.view.isUserInteractionEnabled = true
                self.syncSelection(total: files.list().count)
                do {
                    let sheet = UIActivityViewController(activityItems: try result.get(), applicationActivities: nil)
                    sheet.popoverPresentationController?.sourceView = self.shareButton
                    sheet.completionWithItemsHandler = { _, ok, _, _ in
                        if ok && full { items.forEach { files.markExported($0.id) } }
                        try? FileManager.default.removeItem(at: folder)
                        if ok { self.selecting = false; self.selection.removeAll(); self.refresh() }
                    }
                    self.present(sheet, animated: true)
                } catch {
                    try? FileManager.default.removeItem(at: folder)
                    self.panoAlert("导出失败", error.localizedDescription)
                }
            }
        }
    }

    private func itemMenu(_ m: PanoMeta, source: UIView) {
        let s = UIAlertController(title: m.name, message: nil, preferredStyle: .actionSheet)
        if m.nShots > 0 {
            s.addAction(UIAlertAction(title:"补拍或重拍（生成新全景）",style:.default) { _ in
                self.startPlan(.anchored,previous:m)
            })
        }
        s.addAction(UIAlertAction(title: "打开", style: .default) { [weak self] _ in self?.openViewer(m) })
        s.addAction(UIAlertAction(title: "重命名", style: .default) { [weak self] _ in self?.panoRename(m) { _ in self?.refresh() } })
        s.addAction(UIAlertAction(title: "导出 / 分享", style: .default) { [weak self] _ in self?.panoExportMenu(m, source: source) })
        s.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in self?.panoConfirmDelete(m) { self?.refresh() } })
        s.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = s.popoverPresentationController { pop.sourceView = source; pop.sourceRect = source.bounds }
        present(s, animated: true)
    }

    private func openViewer(_ m: PanoMeta, warning: String? = nil) {
        let vc = PanoViewerViewController(meta: m)
        vc.onChanged = { [weak self] in self?.refresh() }
        present(vc, animated: true) {
            if let message = warning, vc.presentedViewController == nil { vc.panoAlert("提示", message) }
        }
    }

    @objc private func closeTapped() { dismiss(animated: true) }

    @objc private func shootTapped() {
        if busy { return }
        let menu = UIAlertController(title:"选择全景拍摄方案",message:"前两种方案使用陀螺仪。第三种依据画面位移估算，纹理不足时可手动推进。",preferredStyle:.actionSheet)
        for (dir,draft) in PanoCaptureViewController.savedDrafts() {
            let date = DateFormatter.localizedString(from:draft.date,dateStyle:.short,timeStyle:.short)
            menu.addAction(UIAlertAction(title:"续拍 · \(draft.frames.count) 张 · "+date,style:.default) { _ in
                self.startPlan(.anchored,draft:(dir,draft))
            })
        }
        for plan in PanoramaPlan.allCases {
            menu.addAction(UIAlertAction(title:plan.name,style:.default) { [weak self] _ in self?.startPlan(plan) })
        }
        menu.addAction(UIAlertAction(title:"取消",style:.cancel))
        menu.popoverPresentationController?.sourceView = heroRow ?? view
        present(menu,animated:true)
    }

    private func startPlan(_ plan:PanoramaPlan,draft:(URL,PanoCaptureViewController.Draft)? = nil,previous:PanoMeta? = nil) {
        let vc = PanoCaptureViewController()
        vc.plan = plan
        do {
            if let (url,d) = draft { try vc.resume(url,d) }
            if let m = previous { try vc.reopen(m) }
        } catch { panoAlert("无法续拍",error.localizedDescription); return }
        vc.onFinished = { [weak self] meta, warn in
            guard let self = self else { return }
            self.refresh()
            self.openViewer(meta, warning: warn)
        }
        present(vc, animated: true)
    }

    // MARK: - 导入

    @objc private func importTapped() {
        if busy { return }
        let s = UIAlertController(title: "导入球形全景", message: nil, preferredStyle: .actionSheet)
        s.addAction(UIAlertAction(title: "从相册选择", style: .default) { [weak self] _ in self?.presentPhotoPicker() })
        s.addAction(UIAlertAction(title: "从文件选择（.sphere / 图片）", style: .default) { [weak self] _ in self?.presentDocPicker() })
        s.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = s.popoverPresentationController { pop.sourceView = selectPill; pop.sourceRect = selectPill.bounds }
        present(s, animated: true)
    }

    private func presentPhotoPicker() {
        var cfg = PHPickerConfiguration(photoLibrary: .shared())
        cfg.filter = .images
        cfg.selectionLimit = 1
        let p = PHPickerViewController(configuration: cfg)
        p.delegate = self
        present(p, animated: true)
    }

    private func presentDocPicker() {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        p.delegate = self
        p.allowsMultipleSelection = false
        present(p, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let r = results.first else { return }
        let prov = r.itemProvider
        let name = prov.suggestedName ?? "全景"
        busy = true
        prov.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, error in
            guard let self = self else { return }
            if let d = data { self.handleImport(name: name, data: d, stretch: false) }
            else { DispatchQueue.main.async { self.busy = false; self.panoAlert("导入失败：" + name, error?.localizedDescription ?? "读取图片失败") } }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let u = urls.first else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let size = ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int) ?? 0
            if size > PanoListViewController.maxImportBytes {
                DispatchQueue.main.async { self.busy = false; self.panoAlert("导入失败：" + u.lastPathComponent, "文件太大（超过 200 MB）") }
                return
            }
            guard let d = try? Data(contentsOf: u) else {
                DispatchQueue.main.async { self.busy = false; self.panoAlert("导入失败：" + u.lastPathComponent, "读取文件失败") }
                return
            }
            self.handleImport(name: u.lastPathComponent, data: d, stretch: false)
        }
    }

    /// 后台解析；不是 2:1 时回到界面问用户
    private func handleImport(name: String, data: Data, stretch: Bool) {
        if data.count > PanoListViewController.maxImportBytes {
            DispatchQueue.main.async { self.busy = false; self.panoAlert("导入失败：" + name, "文件太大（超过 200 MB）") }
            return
        }
        var parsed: PanoParsed? = nil
        var failure: PanoError? = nil
        do { parsed = try store.parse(fileName: name, data: data, stretch: stretch) }
        catch let e as PanoError { failure = e }
        catch { failure = .message(error.localizedDescription) }
        let p = parsed, f = failure
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.busy = false
            if let f = f {
                if case .notTwoToOne = f {
                    let a = UIAlertController(title: "这张图不是 2:1",
                                              message: (f.errorDescription ?? "") + "\n\n如果这是一张普通照片，强行拉伸成 2:1 会变形；仅当它确实是被压成别的比例的 360° 全景时才建议继续。", preferredStyle: .alert)
                    a.addAction(UIAlertAction(title: "取消", style: .cancel))
                    a.addAction(UIAlertAction(title: "拉伸成 2:1 导入", style: .default) { _ in
                        self.busy = true
                        DispatchQueue.global(qos: .userInitiated).async { self.handleImport(name: name, data: data, stretch: true) }
                    })
                    self.present(a, animated: true)
                } else {
                    self.panoAlert("导入失败：" + name, f.errorDescription ?? "未知错误")
                }
            } else if let p = p {
                self.previewAndSave(p)
            }
        }
    }

    private func previewAndSave(_ p0: PanoParsed) {
        var info = "\(p0.w)×\(p0.h) · \(PanoStore.fmtSize(Int64(p0.pano.count)))"
        for w in p0.warns { info += "\n" + w }
        let a = UIAlertController(title: "预览", message: info, preferredStyle: .alert)
        a.addTextField { tf in tf.text = p0.name; tf.clearButtonMode = .whileEditing; tf.returnKeyType = .done }
        a.addAction(UIAlertAction(title: "取消", style: .cancel))
        a.addAction(UIAlertAction(title: "保存并查看", style: .default) { [weak self, weak a] _ in
            guard let self = self else { return }
            var p = p0
            var nm = (a?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespaces)
            if nm.isEmpty { nm = PanoStore.defName() }
            if nm.count > 60 { nm = String(nm.prefix(60)) }
            p.name = nm
            self.busy = true
            DispatchQueue.global(qos: .userInitiated).async {
                var meta: PanoMeta? = nil, err: String? = nil
                do { meta = try self.store.add(p) } catch { err = error.localizedDescription }
                let m = meta, e = err
                DispatchQueue.main.async {
                    self.busy = false
                    if let m = m { self.refresh(); self.openViewer(m) }
                    else { self.panoAlert("保存失败", e ?? "写入失败（存储空间不足？）") }
                }
            }
        })
        present(a, animated: true)
    }
}

// MARK: - 小部件

/// 带内边距的 Label（说明文字的圆角底用）
private final class PanoPaddedLabel: UILabel {
    var insets = UIEdgeInsets.zero { didSet { invalidateIntrinsicContentSize() } }
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: insets)) }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + insets.left + insets.right, height: s.height + insets.top + insets.bottom)
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let s = super.sizeThatFits(CGSize(width: size.width - insets.left - insets.right, height: size.height))
        return CGSize(width: s.width + insets.left + insets.right, height: s.height + insets.top + insets.bottom)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        preferredMaxLayoutWidth = bounds.width - insets.left - insets.right
    }
}

/// 一张全景卡片：2:1 缩略图 + 名称 + 日期 / 大小；左上角「已导出 / 仅本机」，右下角「···」
private final class PanoCard: UIControl {
    var onOpen: (() -> Void)?
    var onMore: ((UIView) -> Void)?

    private weak var accessory: UIButton?
    func showSelection(_ checked: Bool) {
        layer.borderWidth = checked ? 2 : 0
        layer.borderColor = UIColor.systemYellow.cgColor
        accessory?.setTitle(nil, for: .normal)
        accessory?.setImage(UIImage(systemName: checked ? "checkmark.circle.fill" : "circle"), for: .normal)
        accessory?.tintColor = checked ? .systemYellow : .white
        accessory?.accessibilityLabel = checked ? "取消选中" : "选中"
    }
    init(meta m: PanoMeta, thumb: UIImage?) {
        super.init(frame: .zero)
        backgroundColor = UIColor(white: 1, alpha: 0.07)
        layer.cornerRadius = 20; layer.cornerCurve = .continuous; clipsToBounds = true

        let img = UIImageView(image: thumb)
        img.contentMode = .scaleAspectFill; img.clipsToBounds = true; img.backgroundColor = UIColor(white: 0.1, alpha: 1)
        img.isUserInteractionEnabled = false
        let name = UILabel()
        name.text = m.name; name.font = .systemFont(ofSize: 14, weight: .semibold); name.textColor = .white; name.lineBreakMode = .byTruncatingTail
        let meta = UILabel()
        meta.text = PanoStore.fmtDate(m.created) + "\n" + PanoStore.fmtSize(m.size) + " · \(m.w)×\(m.h)"
        meta.numberOfLines = 2; meta.font = .systemFont(ofSize: 11.5); meta.textColor = UIColor(white: 1, alpha: 0.5)
        let tag = PanoPaddedLabel()
        tag.text = m.exported > 0 ? "已导出" : "仅本机"
        tag.font = .systemFont(ofSize: 10.5)
        tag.textColor = m.exported > 0 ? UIColor(red: 0.188, green: 0.82, blue: 0.345, alpha: 1) : UIColor(red: 1, green: 0.624, blue: 0.039, alpha: 1)
        tag.backgroundColor = UIColor(white: 0, alpha: 0.55)
        tag.layer.cornerRadius = 9; tag.clipsToBounds = true
        tag.insets = UIEdgeInsets(top: 2, left: 8, bottom: 2, right: 8)
        addGestureRecognizer(UILongPressGestureRecognizer(target:self,action:#selector(showActions(_:))))
        let more = UIButton(type: .system); accessory = more
        more.setTitle("···", for: .normal); more.titleLabel?.font = .systemFont(ofSize: 18)
        more.tintColor = UIColor(white: 1, alpha: 0.7)
        more.addTarget(self, action: #selector(moreTapped(_:)), for: .touchUpInside)

        for v in [img, name, meta, tag, more] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            img.topAnchor.constraint(equalTo: topAnchor), img.leadingAnchor.constraint(equalTo: leadingAnchor), img.trailingAnchor.constraint(equalTo: trailingAnchor),
            img.heightAnchor.constraint(equalTo: img.widthAnchor, multiplier: 0.5),
            name.topAnchor.constraint(equalTo: img.bottomAnchor, constant: 9), name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), name.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -38),
            meta.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 2), meta.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), meta.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            meta.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11),
            tag.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8), tag.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            more.trailingAnchor.constraint(equalTo: trailingAnchor), more.bottomAnchor.constraint(equalTo: bottomAnchor),
            more.widthAnchor.constraint(equalToConstant: 40), more.heightAnchor.constraint(equalToConstant: 40),
        ])
        addTarget(self, action: #selector(openTapped), for: .touchUpInside)
        accessibilityLabel = m.name
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func openTapped() { onOpen?() }
    @objc private func showActions(_ g:UILongPressGestureRecognizer) { if g.state == .began { onMore?(self) } }
    @objc private func moreTapped(_ b: UIButton) { onMore?(b) }

    override var isHighlighted: Bool {
        didSet { UIView.animate(withDuration: 0.12) { self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity } }
    }
}
