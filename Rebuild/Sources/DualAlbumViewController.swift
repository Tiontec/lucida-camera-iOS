import UIKit
import AVKit
import Photos
import PhotosUI
import UniformTypeIdentifiers

/// 相册里的一项：系统相册里的资源（正常情况），或者本次拍摄留下的文件（没有系统相册读取权限时的后备）
enum DualEntry {
    case asset(PHAsset)
    case file(DualCamViewController.Item)

    var id: String {
        switch self { case .asset(let a): return a.localIdentifier; case .file(let i): return i.url.path }
    }
    var isVideo: Bool {
        switch self { case .asset(let a): return a.mediaType == .video; case .file(let i): return i.kind == "video" }
    }
    var isLive: Bool {
        if case .asset(let a) = self { return DualLibrary.isLive(a) }
        return false
    }
    func fileDate() throws -> Date? {
        if case .file(let item) = self { return try item.url.resourceValues(forKeys:[.creationDateKey]).creationDate }
        return nil
    }
    var duration: TimeInterval {
        if case .asset(let a) = self { return a.duration }
        return 0
    }
}

/// 双摄相册：澄影双摄拍到的所有照片 / 实况 / 视频（取自系统相册，重开 App 还在，最新的排在左上角）。
/// 默认一页 6 张大图（2 列），双指捏合 / 张开改列数；点开全屏查看（实况可播放、可删除）；「选择」可多选删除；
/// 删除会同时删掉系统相册里的那一份，在「照片」App 里删掉的也会自动从这里消失。「导入」= 关闭相机并把本次拍的导入澄影相册。
final class DualAlbumViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, PHPhotoLibraryChangeObserver {
    var items: [DualCamViewController.Item] = []        // 本次拍摄（拍摄顺序，旧 → 新）
    var onImport: (() -> Void)?
    var onClose: (() -> Void)?

    var portfolio:Set<String>?
    private var knownIDs = Set<String>()
    private let originReader = OriginReader()
    private var entries: [DualEntry] = []               // 新 → 旧
    private var libraryMode = false
    private var cv: UICollectionView!
    private var cols = 2
    private let titleLabel = UILabel(), emptyLabel = UILabel()
    private let banner = UIButton(type: .system)
    private var bannerH: NSLayoutConstraint!
    private let selectBtn = UIButton(type: .system), importBtn = UIButton(type: .system)
    private let delBtn = UIButton(type: .system)
    private var selecting = false
    private var picked = Set<String>()
    private let mgr = PHCachingImageManager()
    private let fileCache = NSCache<NSString, UIImage>()

    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black; overrideUserInterfaceStyle = .dark
        let back = DualCircleButton(symbol: "chevron.down", size: 38); back.setGlass(DualSettings.shared.glass)
        back.addTarget(self, action: #selector(close), for: .touchUpInside)
        titleLabel.isUserInteractionEnabled = true; titleLabel.accessibilityTraits = .button
        titleLabel.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(filterAlbum)))
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.textColor = .white; titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        importBtn.setTitle("导入", for: .normal); importBtn.tintColor = dualYellow; importBtn.isHidden = portfolio != nil
        importBtn.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        importBtn.addTarget(self, action: #selector(doImport), for: .touchUpInside)
        selectBtn.setTitle("选择", for: .normal); selectBtn.tintColor = .white
        selectBtn.titleLabel?.font = .systemFont(ofSize: 16, weight: .regular)
        selectBtn.addTarget(self, action: #selector(toggleSelect), for: .touchUpInside)
        let bar = UIView(); bar.translatesAutoresizingMaskIntoConstraints = false
        [back, titleLabel, selectBtn, importBtn].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview($0) }

        banner.setTitle("只显示本次拍摄。要看到以前拍的、并和系统相册同步删除：设置 → 澄影 → 照片 → 读取和写入（点这里打开设置）", for: .normal)
        banner.titleLabel?.numberOfLines = 0; banner.titleLabel?.font = .systemFont(ofSize: 12); banner.tintColor = dualYellow
        banner.contentEdgeInsets = UIEdgeInsets(top: 4, left: 14, bottom: 4, right: 14)
        banner.titleLabel?.textAlignment = .center; banner.clipsToBounds = true
        banner.addTarget(self, action: #selector(openSettings), for: .touchUpInside)
        banner.translatesAutoresizingMaskIntoConstraints = false

        let lay = UICollectionViewFlowLayout(); lay.minimumInteritemSpacing = 2; lay.minimumLineSpacing = 2
        cv = UICollectionView(frame: .zero, collectionViewLayout: lay); cv.backgroundColor = .black
        cv.dataSource = self; cv.delegate = self; cv.translatesAutoresizingMaskIntoConstraints = false
        cv.register(AlbumCell.self, forCellWithReuseIdentifier: "c")
        cv.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))

        delBtn.setTitle("删除", for: .normal); delBtn.setTitleColor(.white, for: .normal)
        delBtn.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        delBtn.backgroundColor = UIColor(red: 0.92, green: 0.22, blue: 0.2, alpha: 0.95); delBtn.layer.cornerRadius = 22
        delBtn.contentEdgeInsets = UIEdgeInsets(top: 0, left: 26, bottom: 0, right: 26)
        delBtn.addTarget(self, action: #selector(selectionActions), for: .touchUpInside)
        delBtn.translatesAutoresizingMaskIntoConstraints = false; delBtn.isHidden = true

        emptyLabel.text = "还没有拍摄内容"; emptyLabel.textColor = UIColor(white: 1, alpha: 0.5)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false; emptyLabel.isHidden = true

        view.addSubview(bar); view.addSubview(banner); view.addSubview(cv); view.addSubview(emptyLabel); view.addSubview(delBtn)
        bannerH = banner.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor), bar.heightAnchor.constraint(equalToConstant: 52),
            back.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 14), back.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo:bar.widthAnchor,multiplier:0.38),
            titleLabel.centerXAnchor.constraint(equalTo: bar.centerXAnchor), titleLabel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            importBtn.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -16), importBtn.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            selectBtn.trailingAnchor.constraint(equalTo: importBtn.leadingAnchor, constant: -16), selectBtn.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            banner.topAnchor.constraint(equalTo: bar.bottomAnchor), banner.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: view.trailingAnchor), bannerH,
            cv.topAnchor.constraint(equalTo: banner.bottomAnchor), cv.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            cv.trailingAnchor.constraint(equalTo: view.trailingAnchor), cv.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor), emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            delBtn.centerXAnchor.constraint(equalTo: view.centerXAnchor), delBtn.heightAnchor.constraint(equalToConstant: 44),
            delBtn.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14)])

        PHPhotoLibrary.shared().register(self)
        reload()
        // 第一次打开、还没问过读取权限：问一下，给了就重新载入
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined {
            PhotoSaver.auth { [weak self] _ in self?.reload() }
        }
    }

    /// 系统相册有变化（比如在「照片」App 里删了东西）：重新取一遍
    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { [weak self] in self?.reload() }
    }

    private func reload() {
        knownIDs = Set(DualLibrary.ids)
        libraryMode = PhotoSaver.canRead
        if libraryMode { entries = DualLibrary.fetch().map { DualEntry.asset($0) } }
        else { entries = items.reversed().map { DualEntry.file($0) } }
        if let ids = portfolio { entries = entries.filter { ids.contains($0.id) } }
        if let test = filtering { entries = entries.filter(test) }
        let alive = Set(entries.map { $0.id })
        picked = picked.filter { alive.contains($0) }
        titleLabel.text = (filterName.isEmpty ? (portfolio == nil ? "相册":"方案作品") : filterName)+" \(entries.count) ⌄"
        emptyLabel.text = filtering == nil ? (portfolio == nil ? "还没有拍摄内容":"没有可读取的方案作品") : "没有匹配项，点击顶部清除筛选"
        emptyLabel.isHidden = !entries.isEmpty
        bannerH.constant = libraryMode ? 0 : 52
        banner.isHidden = libraryMode
        selectBtn.isHidden = !libraryMode || entries.isEmpty
        if (!libraryMode || entries.isEmpty) && selecting { selecting = false; selectBtn.setTitle("选择", for: .normal) }
        syncDelete()
        cv?.reloadData()
    }

    @objc private func close() { dismiss(animated: true) { self.onClose?() } }
    /// 导入：从系统相册或文件里选照片 / 视频，复制进澄影的存储（照片库里的澄影记录，并记入澄影列表）
    @objc private func doImport() {
        let sheet = UIAlertController(title: "导入", message: "选择要导入的来源", preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "从系统相册选择", style: .default) { [weak self] _ in self?.presentPhotoPicker() })
        sheet.addAction(UIAlertAction(title: "从文件选择", style: .default) { [weak self] _ in self?.presentDocumentPicker() })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        sheet.popoverPresentationController?.sourceView = importBtn
        present(sheet, animated: true)
    }

    private func presentPhotoPicker() {
        var cfg = PHPickerConfiguration(photoLibrary: .shared())
        cfg.selectionLimit = 0                       // 0 = 不限数量
        cfg.filter = nil                             // 照片和视频都可以选
        let p = PHPickerViewController(configuration: cfg)
        p.delegate = self
        present(p, animated: true)
    }

    private func presentDocumentPicker() {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.image, .movie], asCopy: true)
        p.allowsMultipleSelection = true
        p.delegate = self
        present(p, animated: true)
    }

    /// 普通导入只写进照片库，不能登记为本机拍摄。
    private func importFile(_ url: URL, isVideo: Bool, done: @escaping () -> Void) {
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
        do { try FileManager.default.copyItem(at: url, to: dst) } catch { done(); return }
        PhotoSaver.saveWithID(file: dst, isVideo: isVideo) { _, _, _ in
            try? FileManager.default.removeItem(at: dst)

            done()
        }
    }

    private func finishImport(_ count: Int) {
        if count > 0 { reload() }
    }
    @objc private func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }

    @objc private func toggleSelect() {
        selecting.toggle(); picked.removeAll()
        selectBtn.setTitle(selecting ? "取消" : "选择", for: .normal)
        syncDelete(); cv.reloadData()
    }

    private func syncDelete() {
        delBtn.isHidden = !(selecting && !picked.isEmpty)
        delBtn.setTitle("操作（\(picked.count)）", for: .normal)
    }

    private var filtering:((DualEntry)->Bool)?
    private var filterName = ""
    private func setFilter(_ name:String,_ test:((DualEntry)->Bool)?) {
        filtering = test; filterName = name; picked.removeAll(); reload()
    }
    private func browseDate(_ subset:[DualEntry],_ depth:Int = 0) {
        let fmt = DateFormatter(); fmt.locale = Locale(identifier:"zh_CN")
        fmt.dateFormat = ["yyyy 年","yyyy 年 M 月","yyyy 年 M 月 d 日"][depth]
        var groups = [String:[DualEntry]](),order = [String]()
        for entry in subset {
            guard let date = entry.captured else { continue }
            let key = fmt.string(from:date)
            if groups[key] == nil { order.append(key) }
            groups[key,default:[]].append(entry)
        }
        var actions:[(String,()->Void)] = []
        for name in order {
            let group = groups[name] ?? []
            actions.append(("\(name) · \(group.count)",{
                let ids = Set(group.map { $0.id })
                let apply = { self.setFilter(name) { ids.contains($0.id) } }
                if depth == 2 { apply() }
                else { self.toolsMenu(name,options:[("查看全部",apply),(depth == 0 ? "按月查看":"按日查看",{ self.browseDate(group,depth+1) })]) }
            }))
        }
        toolsMenu("按拍摄日期查看",actions.isEmpty ? "暂无可用日期":nil,options:actions)
    }
    private func shelves(_ items:[DualEntry]?) {
        var actions:[(String,()->Void)] = []
        if let selected = items {
            actions.append(("新建本机相簿",{
                let alert = UIAlertController(title:"新建本机相簿",message:"仅在此设备记录相簿分组，保留系统相册原件。",preferredStyle:.alert)
                alert.addTextField { $0.placeholder = "相簿名称" }
                alert.addAction(UIAlertAction(title:"取消",style:.cancel))
                alert.addAction(UIAlertAction(title:"添加",style:.default) { [weak alert] _ in
                    guard let text = alert?.textFields?.first?.text?.trimmingCharacters(in:.whitespacesAndNewlines),!text.isEmpty else { return }
                    LocalShelves.update(String(text.prefix(40)),selected); self.toggleSelect()
                })
                self.present(alert,animated:true)
            }))
        }
        let catalog = LocalShelves.all
        for name in catalog.keys.sorted() {
            let ids = Set(catalog[name] ?? [])
            if let selected = items {
                actions.append(("加入「\(name)」",{ LocalShelves.update(name,selected); self.toggleSelect() }))
                if selected.contains(where:{ ids.contains($0.id) }) {
                    actions.append(("移出「\(name)」",{
                        LocalShelves.update(name,selected,remove:true); self.toggleSelect()
                        if self.filterName == name { let keep = Set(LocalShelves.all[name] ?? []); self.setFilter(name) { keep.contains($0.id) } }
                    }))
                }
            } else { actions.append((name,{ self.setFilter(name) { ids.contains($0.id) } })) }
        }
        toolsMenu("本机相簿",actions.isEmpty ? "选择照片后可在操作中创建分组。":nil,options:actions)
    }
    private func smartLibrary() {
        func scan(_ mode:Int) {
            self.showTools(PhotoIndexScan(entries:self.entries,mode:mode) { [weak self] title,ids in self?.setFilter(title) { ids.contains($0.id) } })
        }
        toolsMenu("浏览与整理","日期、地图、机型与相似度分析基于当前列表。实况只比较静态画面。",options:[
            ("年、月、日",{ self.browseDate(self.entries) }),
            ("拍摄地图",{ self.showTools(PhotoMap(self.entries) { [weak self] ids in self?.setFilter("地图") { ids.contains($0.id) } }) }),
            ("本机相簿",{ self.shelves(nil) }),
            ("系统收藏",{ self.setFilter("收藏") { $0.ph?.isFavorite == true } }),
            ("照片",{ self.setFilter("照片") { !$0.isVideo && !$0.isLive } }),
            ("实况",{ self.setFilter("实况") { $0.isLive } }),
            ("视频",{ self.setFilter("视频") { $0.isVideo } }),
            ("系统全景",{ self.setFilter("全景") { $0.ph?.mediaSubtypes.contains(.photoPanorama) == true } }),
            ("澄影 360° 全景",{ self.present(PanoListViewController(),animated:true) }),
            ("RAW / ProRAW",{ scan(3) }),("拍摄机型",{ scan(0) }),
            ("个人方案",{
                var actions:[(String,()->Void)] = []
                for entry in (try? PlanRuntime.library.all()) ?? [] {
                    let ids = Set(UserDefaults.standard.stringArray(forKey:"works."+entry.file.lastPathComponent) ?? [])
                    actions.append((entry.plan.name,{ self.setFilter(entry.plan.name) { ids.contains($0.id) } }))
                }
                self.toolsMenu("按个人方案",actions.isEmpty ? "还没有保存方案":nil,options:actions)
            }),
            ("查找相同静态图",{ scan(1) }),("查找相似画面",{ scan(2) })
        ])
    }
    @objc private func filterAlbum() {
        let menu = UIAlertController(title:"筛选相册",message:"镜头与焦距按澄影记录的主画面视角筛选，调色按可还原的配方记录筛选。",preferredStyle:.actionSheet)
        menu.addAction(UIAlertAction(title:"显示全部",style:.default) { _ in self.setFilter("",nil) })
        menu.addAction(UIAlertAction(title:"日期、地图、相簿与查重…",style:.default) { _ in self.smartLibrary() })
        for (name,n) in [("今天",1),("近 7 天",7),("近 30 天",30)] {
            menu.addAction(UIAlertAction(title:name,style:.default) { _ in
                let calendar = Calendar.current
                let since = calendar.date(byAdding:.day,value:1-n,to:calendar.startOfDay(for:Date())) ?? Date()
                self.setFilter(name) { entry in
                    if case .asset(let a) = entry { return (a.creationDate ?? .distantPast) >= since }
                    return ((try? entry.fileDate()) ?? .distantPast) >= since
                }
            })
        }
        for name in ["前置","超广角","主摄视角","长焦视角"] {
            menu.addAction(UIAlertAction(title:name,style:.default) { _ in self.indexFilter(name) { LensInfo.read($0)?.name == name } })
        }
        menu.addAction(UIAlertAction(title:"指定等效焦距…",style:.default) { _ in
            let box = UIAlertController(title:"等效焦距（mm）",message:"匹配估算值 ± 2 mm",preferredStyle:.alert)
            box.addTextField { $0.keyboardType = .numberPad; $0.placeholder = "例如 24" }
            box.addAction(UIAlertAction(title:"取消",style:.cancel))
            box.addAction(UIAlertAction(title:"筛选",style:.default) { [weak box] _ in
                guard let n = Int(box?.textFields?.first?.text ?? ""),(1...10000).contains(n) else { return }
                self.indexFilter("\(n)mm") { id in
                    guard let info = LensInfo.read(id) else { return false }
                    return abs(info.mm-n) <= 2
                }
            })
            self.present(box,animated:true)
        })
        menu.addAction(UIAlertAction(title:"按调色盘风格…",style:.default) { _ in
            let box = UIAlertController(title:"选择调色盘风格",message:nil,preferredStyle:.actionSheet)
            for (i,style) in stylePresets.enumerated() {
                box.addAction(UIAlertAction(title:style.name,style:.default) { _ in
                    self.indexFilter(style.name) { id in OriginalVault.read(OriginalVault.folder(id))?.values["风格"] == Double(i) }
                })
            }
            box.addAction(UIAlertAction(title:"取消",style:.cancel)); box.popoverPresentationController?.sourceView = self.titleLabel
            self.present(box,animated:true)
        })
        menu.addAction(UIAlertAction(title:"取消",style:.cancel)); menu.popoverPresentationController?.sourceView = titleLabel
        present(menu,animated:true)
    }
    private func indexFilter(_ title:String,_ predicate:@escaping (String)->Bool) {
        let ids = libraryMode ? Array(Set(DualLibrary.ids + DualLibrary.fetch().map { $0.localIdentifier })) : items.map { $0.url.path }
        titleLabel.text = "筛选中…"
        Task {
            let selected = await Task.detached { Set(ids.filter(predicate)) }.value
            self.setFilter(title) { selected.contains($0.id) }
        }
    }
    @objc private func selectionActions() {
        let selected = entries.filter { picked.contains($0.id) }
        let menu = UIAlertController(title:"已选择 \(selected.count) 项",message:nil,preferredStyle:.actionSheet)
        menu.addAction(UIAlertAction(title:"本机相簿 · 添加或移出",style:.default) { _ in self.shelves(selected) })
        let assets = selected.compactMap { $0.ph }
        if !assets.isEmpty {
            let star = !assets.allSatisfy { $0.isFavorite }
            menu.addAction(UIAlertAction(title:star ? "加入系统收藏":"取消系统收藏",style:.default) { _ in
                PHPhotoLibrary.shared().performChanges({
                    for a in assets { PHAssetChangeRequest(for:a).isFavorite = star }
                }) { ok,error in
                    DispatchQueue.main.async {
                        if ok { if self.selecting { self.toggleSelect() }; self.reload() }
                        else { self.panoAlert("未能更新收藏",error?.localizedDescription ?? "") }
                    }
                }
            })
        }
        if (2...4).contains(selected.count) {
            menu.addAction(UIAlertAction(title:"同步缩放对比",style:.default) { _ in
                self.work("读取对比图") {
                    var images = [UIImage]()
                    for e in selected {
                        let media = try await AlbumMedia.load(e,action:.about)
                        images.append(UIImage(cgImage:media.preview))
                    }
                    return images
                } done: { self.showTools(PhotoComparison(images:$0)) }
            })
        }
        if selected.contains(where:{ !$0.isVideo }) {
            menu.addAction(UIAlertAction(title:"批量尺寸、格式和水印",style:.default) { _ in self.showTools(PhotoExport(entries:selected)) })
        }
        if selected.count > 1, selected.allSatisfy({ $0.isLive }) {
            menu.addAction(UIAlertAction(title:"按时间合并实况为视频",style:.default) { _ in
                self.view.isUserInteractionEnabled = false; self.titleLabel.text = "正在合并…"
                Task {
                    defer { self.view.isUserInteractionEnabled = true; self.toggleSelect() }
                    do { try await MotionTools.join(selected); self.panoAlert("已另存视频","原实况已保留。") }
                    catch { self.panoAlert("合并失败",error.localizedDescription) }
                }
            })
        }
        if selected.count == 1,let entry = selected.first {
            menu.addAction(UIAlertAction(title:"提取调色配方",style:.default) { _ in
                Task {
                    do {
                        let media = try await AlbumMedia.load(entry,action:.palette)
                        guard media.hasOriginal else { throw PlanError("没有可恢复的澄影调色记录。") }
                        ColorCopy.current = ColorCopy(media.initial)
                        self.toggleSelect(); self.panoAlert("配方已复制","多选目标后点「操作」批量套用。")
                    } catch { self.panoAlert("未提取",error.localizedDescription) }
                }
            })
        }
        if let color = ColorCopy.current {
            menu.addAction(UIAlertAction(title:"粘贴调色并另存 \(selected.count) 项",style:.default) { _ in
                self.batch(selected,color)
            })
        }
        menu.addAction(UIAlertAction(title:"删除",style:.destructive) { _ in self.deletePicked() })
        menu.addAction(UIAlertAction(title:"取消",style:.cancel))
        menu.popoverPresentationController?.sourceView = delBtn; present(menu,animated:true)
    }
    private func batch(_ list:[DualEntry],_ color:ColorCopy) {
        var cancelled = false
        let box = UIAlertController(title:"批量调色",message:"正在准备…",preferredStyle:.alert)
        box.addAction(UIAlertAction(title:"处理完当前项后停止",style:.cancel) { _ in cancelled = true })
        present(box,animated:true)
        Task {
            var success = 0,failed = 0
            for entry in list {
                if cancelled || CaptureQueue.lowSpace { break }
                box.message = "正在另存 \(success+failed+1) / \(list.count)"
                do {
                    let media = try await AlbumMedia.load(entry,action:.palette)
                    var plan = media.initial; color.paste(&plan)
                    _ = try await media.save(plan,action:.palette)
                    success += 1
                } catch { failed += 1 }
            }
            if selecting { toggleSelect() }
            let message = "已另存 \(success) 项，失败 \(failed) 项，未处理 \(list.count-success-failed) 项。原件已保留。"
            if presentedViewController === box { box.dismiss(animated:true) { self.panoAlert("批量调色结束",message) } }
            else { panoAlert("批量调色结束",message) }
        }
    }
    @objc private func deletePicked() {
        let list = entries.compactMap { e -> PHAsset? in
            if case .asset(let a) = e, picked.contains(a.localIdentifier) { return a }
            return nil
        }
        DualLibrary.delete(list) { [weak self] ok in
            guard let self = self, ok else { return }
            self.picked.removeAll(); self.selecting = false
            self.selectBtn.setTitle("选择", for: .normal)
            self.reload()
        }
    }

    /// 捏合：张开 = 变大（列数减少），捏紧 = 变小（列数增加）
    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        guard g.state == .changed else { return }
        var n = cols
        if g.scale > 1.25 { n = max(1, cols - 1) } else if g.scale < 0.8 { n = min(6, cols + 1) } else { return }
        g.scale = 1
        guard n != cols else { return }
        cols = n
        UIView.animate(withDuration: 0.3) {
            self.cv.collectionViewLayout.invalidateLayout()
            self.cv.layoutIfNeeded()
        }
    }

    func collectionView(_ c: UICollectionView, numberOfItemsInSection s: Int) -> Int { entries.count }
    func collectionView(_ c: UICollectionView, layout l: UICollectionViewLayout, sizeForItemAt i: IndexPath) -> CGSize {
        let w = floor((c.bounds.width - CGFloat(cols - 1) * 2) / CGFloat(cols)); return CGSize(width: w, height: w)
    }
    func collectionView(_ c: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let cell = c.dequeueReusableCell(withReuseIdentifier: "c", for: ip) as! AlbumCell
        let e = entries[ip.item]
        cell.entryID = e.id
        cell.iv.image = nil
        cell.set(video: e.isVideo, live: e.isLive, duration: e.duration)
        // 澄影拍的（澄影存储里的文件，或 DualLibrary.ids 里记着的系统相册项）加橙色细框
        cell.set(mine: false)
        if case .asset(let a0) = e {
            let key = a0.localIdentifier
            originReader.check(a0, registered: knownIDs.contains(key)) { [weak cell] mine in
                if cell?.entryID == key { cell?.set(mine: mine) }
            }
        } else { cell.set(mine: true) }
        cell.set(selecting: selecting, picked: picked.contains(e.id))
        let side = floor((c.bounds.width - CGFloat(cols - 1) * 2) / CGFloat(cols))
        switch e {
        case .asset(let a):
            let px = side * UIScreen.main.scale
            let o = PHImageRequestOptions(); o.deliveryMode = .opportunistic; o.resizeMode = .fast; o.isNetworkAccessAllowed = true
            mgr.requestImage(for: a, targetSize: CGSize(width: px, height: px), contentMode: .aspectFill, options: o) { im, _ in
                if cell.entryID == a.localIdentifier, let im = im { cell.iv.image = im }
            }
        case .file(let it):
            let key = it.url.path as NSString
            if let im = fileCache.object(forKey: key) { cell.iv.image = im } else {
                DispatchQueue.global(qos: .userInitiated).async {
                    let im = DualAlbumViewController.thumb(it, max: 700)
                    DispatchQueue.main.async {
                        if let im = im { self.fileCache.setObject(im, forKey: key) }
                        if cell.entryID == e.id { cell.iv.image = im }
                    }
                }
            }
        }
        return cell
    }
    func collectionView(_ c: UICollectionView, didSelectItemAt ip: IndexPath) {
        let e = entries[ip.item]
        if selecting {
            if picked.contains(e.id) { picked.remove(e.id) } else { picked.insert(e.id) }
            syncDelete()
            if let cell = c.cellForItem(at: ip) as? AlbumCell { cell.set(selecting: true, picked: picked.contains(e.id)) }
            return
        }
        let v = DualPhotoViewer(); v.entries = entries; v.start = ip.item
        v.onDeleted = { [weak self] in self?.reload() }
        v.modalPresentationStyle = .fullScreen; present(v, animated: true)
    }

    static func thumb(_ it: DualCamViewController.Item, max: CGFloat = 400) -> UIImage? {
        if it.kind == "video" {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: it.url)); g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: max, height: max)
            if let cg = try? g.copyCGImage(at: .zero, actualTime: nil) { return UIImage(cgImage: cg) }
            return nil
        }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max]
        if let src = CGImageSourceCreateWithURL(it.url as CFURL, nil), let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) { return UIImage(cgImage: cg) }
        return nil
    }
}

private final class AlbumCell: UICollectionViewCell {
    let iv = UIImageView()
    var entryID = ""
    private let badge = UIImageView(image: UIImage(systemName: "play.circle.fill"))
    private let live = UIImageView(image: UIImage(systemName: "livephoto"))
    private let dur = UILabel()
    private let dim = UIView(), check = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        iv.contentMode = .scaleAspectFill; iv.clipsToBounds = true; iv.backgroundColor = UIColor(white: 0.15, alpha: 1)
        iv.frame = contentView.bounds; iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(iv)
        badge.tintColor = .white; badge.frame = CGRect(x: 8, y: frame.height - 32, width: 24, height: 24); badge.autoresizingMask = [.flexibleTopMargin]
        contentView.addSubview(badge); badge.isHidden = true
        live.tintColor = livePhotoAccent; live.layer.shadowColor = UIColor.black.cgColor
        live.layer.shadowOpacity = 0.85; live.layer.shadowRadius = 2; live.layer.shadowOffset = .zero
        live.frame = CGRect(x: 8, y: 8, width: 20, height: 20); live.isHidden = true
        contentView.addSubview(live)
        dur.textColor = .white; dur.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold); dur.textAlignment = .right
        dur.frame = CGRect(x: frame.width - 58, y: frame.height - 26, width: 50, height: 18)
        dur.autoresizingMask = [.flexibleLeftMargin, .flexibleTopMargin]; dur.isHidden = true
        contentView.addSubview(dur)
        dim.backgroundColor = UIColor(white: 0, alpha: 0.35); dim.frame = contentView.bounds; dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.isHidden = true; contentView.addSubview(dim)
        check.tintColor = .white; check.frame = CGRect(x: frame.width - 32, y: 8, width: 24, height: 24)
        check.autoresizingMask = [.flexibleLeftMargin]; check.isHidden = true
        contentView.addSubview(check)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 橙色细框（克劳德主题色 #FF8A3D）：标出澄影拍的照片 / 视频
    private lazy var mineFrame: UIView = {
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.layer.borderColor = UIColor(red: 1.0, green: 0.541, blue: 0.239, alpha: 1).cgColor
        v.layer.borderWidth = 2.5
        v.layer.cornerRadius = 3
        v.isHidden = true
        v.frame = contentView.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(v)
        return v
    }()
    func set(mine: Bool) { mineFrame.isHidden = !mine }

    func set(video: Bool, live isLive: Bool, duration: TimeInterval) {
        badge.isHidden = !video
        live.isHidden = !isLive
        dur.isHidden = !video || duration <= 0
        if video, duration > 0 { let s = Int(duration.rounded()); dur.text = String(format: "%d:%02d", s / 60, s % 60) }
    }

    func set(selecting: Bool, picked: Bool) {
        check.isHidden = !selecting
        dim.isHidden = !(selecting && picked)
        check.image = UIImage(systemName: picked ? "checkmark.circle.fill" : "circle")
        check.tintColor = picked ? dualYellow : UIColor(white: 1, alpha: 0.9)
    }
}

private let livePhotoAccent = UIColor(red:1,green:0.72,blue:0.07,alpha:1)

/// 全屏查看：左右翻页，双指缩放，双击放大 / 还原；实况轻点标记或按住画面播放（翻页停稳后自动短预览）；视频点中间播放；右上角可删除
final class DualPhotoViewer: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var entries: [DualEntry] = []
    var start = 0
    var onDeleted: (() -> Void)?
    private var cv: UICollectionView!
    private var didScroll = false
    private let dock = AlbumNavBar()
    private var visible = false
    private var paging = false
    private var canPreview:Bool {
        visible && didScroll && !paging && UIApplication.shared.applicationState == .active
    }
    override func viewDidAppear(_ animated:Bool) {
        super.viewDidAppear(animated)
        visible = true; paging = false
        syncPage()
    }
    override func viewWillDisappear(_ animated:Bool) {
        visible = false; suspendPlayback()
        super.viewWillDisappear(animated)
    }
    @objc private func suspendPlayback() {
        for case let cell as ZoomCell in cv.visibleCells { cell.setCurrent(false) }
    }
    @objc private func resumePlayback() {
        if visible { paging = false; syncPage() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let lay = UICollectionViewFlowLayout(); lay.scrollDirection = .horizontal; lay.minimumLineSpacing = 0; lay.minimumInteritemSpacing = 0
        cv = UICollectionView(frame: .zero, collectionViewLayout: lay); cv.isPagingEnabled = true; cv.backgroundColor = .black
        cv.dataSource = self; cv.delegate = self; cv.showsHorizontalScrollIndicator = false
        cv.register(ZoomCell.self, forCellWithReuseIdentifier: "z")
        let nc = NotificationCenter.default
        nc.addObserver(self,selector:#selector(suspendPlayback),name:UIApplication.willResignActiveNotification,object:nil)
        nc.addObserver(self,selector:#selector(resumePlayback),name:UIApplication.didBecomeActiveNotification,object:nil)
        cv.frame = view.bounds; cv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(cv)
        let back = DualCircleButton(symbol: "chevron.left", size: 40); back.setGlass(DualSettings.shared.glass)
        back.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(back)
        back.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14).isActive = true
        back.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6).isActive = true
        view.addSubview(dock)
        dock.centerXAnchor.constraint(equalTo: view.centerXAnchor).isActive = true
        dock.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10).isActive = true
        dock.onAction = { [weak self] action in
            guard let self = self, !self.entries.isEmpty else { return }
            self.dock.setMoreOpen(false)
            if action == .delete { self.deleteCurrent(); return }
            self.openAlbumTool(action, entry: self.entries[self.currentIndex()])
        }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !didScroll, !entries.isEmpty {
            didScroll = true; cv.layoutIfNeeded()
            cv.scrollToItem(at: IndexPath(item: min(start, entries.count - 1), section: 0), at: .centeredHorizontally, animated: false)
            syncPage()
        }
    }
    override var prefersStatusBarHidden: Bool { true }
    @objc private func close() { dismiss(animated: true) }

    private func currentIndex() -> Int {
        guard !entries.isEmpty else { return 0 }
        return max(0, min(entries.count - 1, Int((cv.contentOffset.x / max(1, cv.bounds.width)).rounded())))
    }

    /// 翻页期间不启动播放器，避免快速连滑时逐页读取实况视频。
    private func syncPage() {
        guard !entries.isEmpty else { return }
        let i = currentIndex()
        if case .asset = entries[i] { dock.deleteEnabled = true } else { dock.deleteEnabled = false }
        dock.video = entries[i].isVideo
        for c in cv.visibleCells {
            guard let z = c as? ZoomCell, let ip = cv.indexPath(for: c) else { continue }
            z.setCurrent(canPreview && ip.item == i)
        }
    }
    func scrollViewDidScroll(_ s: UIScrollView) { if s === cv { syncPage() } }
    func scrollViewWillBeginDragging(_ s:UIScrollView) {
        guard s === cv else { return }
        paging = true; suspendPlayback()
    }
    func scrollViewDidEndDragging(_ s:UIScrollView,willDecelerate decelerate:Bool) {
        if s === cv && !decelerate { paging = false; syncPage() }
    }
    func scrollViewDidEndDecelerating(_ s:UIScrollView) {
        if s === cv { paging = false; syncPage() }
    }
    func scrollViewDidEndScrollingAnimation(_ s:UIScrollView) {
        if s === cv { paging = false; syncPage() }
    }

    @objc private func deleteCurrent() {
        guard !entries.isEmpty, case .asset(let a) = entries[currentIndex()] else { return }
        let idx = currentIndex()
        DualLibrary.delete([a]) { [weak self] ok in
            guard let self = self, ok else { return }
            self.entries.remove(at: idx)
            self.onDeleted?()
            if self.entries.isEmpty { self.dismiss(animated: true); return }
            self.cv.deleteItems(at: [IndexPath(item: idx, section: 0)])
            self.syncPage()
        }
    }

    func collectionView(_ c: UICollectionView, numberOfItemsInSection s: Int) -> Int { entries.count }
    func collectionView(_ c: UICollectionView, layout l: UICollectionViewLayout, sizeForItemAt i: IndexPath) -> CGSize { c.bounds.size }
    func collectionView(_ c: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let cell = c.dequeueReusableCell(withReuseIdentifier: "z", for: ip) as! ZoomCell
        let e = entries[ip.item]
        cell.show(e, current: canPreview && ip.item == currentIndex()) { [weak self] in
            switch e {
            case .file(let it):
                let p = AVPlayerViewController(); p.player = AVPlayer(url: it.url)
                self?.present(p, animated: true) { p.player?.play() }
            case .asset(let a):
                let o = PHVideoRequestOptions(); o.isNetworkAccessAllowed = true
                PHImageManager.default().requestPlayerItem(forVideo: a, options: o) { item, _ in
                    guard let item = item else { return }
                    DispatchQueue.main.async {
                        let p = AVPlayerViewController(); p.player = AVPlayer(playerItem: item)
                        self?.present(p, animated: true) { p.player?.play() }
                    }
                }
            }
        }
        return cell
    }
    func collectionView(_ c:UICollectionView,willDisplay cell:UICollectionViewCell,forItemAt ip:IndexPath) {
        (cell as? ZoomCell)?.setCurrent(canPreview && currentIndex() == ip.item)
    }
    func collectionView(_ c: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt ip: IndexPath) {
        (cell as? ZoomCell)?.setCurrent(false)
    }
}

private final class ZoomCell: UICollectionViewCell, UIScrollViewDelegate, PHLivePhotoViewDelegate {
    private let sv = UIScrollView(), iv = UIImageView(), lpv = PHLivePhotoView()
    private let play = UIButton(type: .system)
    private let liveTag = UIButton(type:.system)
    private var liveAsset:PHAsset?
    private var liveRequest:PHImageRequestID?
    private var liveGeneration = 0
    private let placement = StudioProfile.current["实况标记位置"]
    private var onPlay: (() -> Void)?
    private var assetID: String?
    private var playback = LivePagePlayback()
    private var preview:LivePagePreview?
    private var content: UIView { lpv.isHidden ? iv : lpv }

    override init(frame: CGRect) {
        super.init(frame: frame)
        sv.delegate = self; sv.minimumZoomScale = 1; sv.maximumZoomScale = 5
        sv.showsHorizontalScrollIndicator = false; sv.showsVerticalScrollIndicator = false
        sv.frame = contentView.bounds; sv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(sv)
        iv.contentMode = .scaleAspectFit; sv.addSubview(iv)
        lpv.contentMode = .scaleAspectFit; lpv.isHidden = true; sv.addSubview(lpv)
        lpv.delegate = self
        let dt = UITapGestureRecognizer(target: self, action: #selector(dbl(_:))); dt.numberOfTapsRequired = 2
        sv.addGestureRecognizer(dt)
        play.setImage(UIImage(systemName: "play.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 64)), for: .normal)
        play.tintColor = .white; play.addTarget(self, action: #selector(tapPlay), for: .touchUpInside)
        contentView.addSubview(play)
        liveTag.tintColor = livePhotoAccent
        liveTag.accessibilityLabel = "播放实况照片"
        liveTag.accessibilityHint = "轻点标记，或按住照片播放"
        liveTag.addTarget(self,action:#selector(tapLive),for:.touchUpInside)
        liveTag.isHidden = true
        updateTag()
        contentView.addSubview(liveTag)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        if sv.zoomScale == 1 { iv.frame = sv.bounds; lpv.frame = sv.bounds }
        play.frame = CGRect(x: bounds.midX - 40, y: bounds.midY - 40, width: 80, height: 80)
        let w:CGFloat = placement == 4 ? 190:90
        let area = window.map { contentView.convert($0.safeAreaLayoutGuide.layoutFrame,from:$0) } ?? contentView.safeAreaLayoutGuide.layoutFrame
        let top = max(0,area.minY)+4
        let x:CGFloat
        // Keep the badge anchored to this page, including during a horizontal swipe.
        let inset = window?.safeAreaInsets ?? safeAreaInsets
        switch placement {
        case 0: x = max(inset.left+10,64)
        case 2: x = bounds.width-inset.right-w-14
        default: x = (bounds.width-w)/2
        }
        let y = placement == 3 ? max(top,area.maxY-AlbumNavBar.barHeight-64):top
        liveTag.frame = CGRect(x:x,y:y,width:w,height:44)
        layoutPreview()
    }

    func show(_ e: DualEntry, current: Bool, onPlay: @escaping () -> Void) {
        resetLive()
        self.onPlay = onPlay
        playback.select(current)
        sv.zoomScale = 1
        play.isHidden = !e.isVideo
        liveTag.isHidden = !e.isLive
        iv.image = nil; iv.isHidden = false
        lpv.stopPlayback(); lpv.livePhoto = nil; lpv.isHidden = true
        assetID = e.id
        setNeedsLayout()
        switch e {
        case .file(let it):
            DispatchQueue.global(qos: .userInitiated).async {
                let im = DualAlbumViewController.thumb(it, max: 3000)
                DispatchQueue.main.async { if self.assetID == e.id { self.iv.image = im } }
            }
        case .asset(let a):
            let o = PHImageRequestOptions(); o.deliveryMode = .opportunistic; o.isNetworkAccessAllowed = true
            let big: CGFloat = DualLibrary.isLive(a) ? 1600 : 3000
            PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: big, height: big), contentMode: .aspectFit, options: o) { im, _ in
                if self.assetID == e.id, let im = im, self.lpv.isHidden { self.iv.image = im }
            }
            if e.isLive {
                liveAsset = a
                if current { requestLive() }
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        resetLive()
        assetID = nil; onPlay = nil
        lpv.stopPlayback(); lpv.livePhoto = nil; lpv.isHidden = true
        liveTag.isHidden = true
    }
    private func updateTag(_ status:String? = nil) {
        var style = UIButton.Configuration.filled()
        style.title = status ?? (placement == 4 ? "实况 · 按住画面播放":"实况")
        style.image = UIImage(systemName:"livephoto",withConfiguration:UIImage.SymbolConfiguration(pointSize:17,weight:.semibold))
        style.imagePadding = 5; style.cornerStyle = .capsule
        style.baseBackgroundColor = UIColor(white:0.045,alpha:0.77)
        style.baseForegroundColor = livePhotoAccent
        style.contentInsets = NSDirectionalEdgeInsets(top:0,leading:5,bottom:0,trailing:5)
        style.background.backgroundInsets = NSDirectionalEdgeInsets(top:5,leading:0,bottom:5,trailing:0)
        style.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { original in
            var attributes = original
            attributes.font = UIFont.systemFont(ofSize:14,weight:.semibold)
            return attributes
        }
        liveTag.configuration = style
        liveTag.accessibilityValue = status
    }
    private func resetLive() {
        playback = LivePagePlayback()
        cancelPreview()
        liveGeneration += 1
        if let id = liveRequest { PHImageManager.default().cancelImageRequest(id) }
        liveRequest = nil; liveAsset = nil; updateTag()
    }
    private func requestLive() {
        guard let asset = liveAsset,liveRequest == nil else { return }
        liveGeneration += 1
        let generation = liveGeneration
        let options = PHLivePhotoRequestOptions()
        options.deliveryMode = .highQualityFormat; options.isNetworkAccessAllowed = true
        liveRequest = PHImageManager.default().requestLivePhoto(for:asset,targetSize:CGSize(width:1600,height:1600),contentMode:.aspectFit,options:options) { [weak self] photo,info in
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) == true
            DispatchQueue.main.async {
                guard let self = self,generation == self.liveGeneration,!degraded else { return }
                self.liveRequest = nil
                guard let photo = photo else { self.updateTag("重试"); return }
                self.updateTag()
                self.sv.setZoomScale(1,animated:false)
                self.lpv.livePhoto = photo; self.lpv.isHidden = false; self.iv.isHidden = true
                self.setNeedsLayout()
                self.playLive()
            }
        }
    }
    private func layoutPreview() {
        guard let preview = preview,let photo = lpv.livePhoto,photo.size.width > 0,photo.size.height > 0 else { return }
        preview.frame = AVMakeRect(aspectRatio:photo.size,insideRect:contentView.bounds)
    }
    private func cancelPreview() {
        let old = preview
        preview = nil
        old?.cancel()
    }
    private func playLive(tapped:Bool = false) {
        guard playback.current,liveAsset != nil else { return }
        let choice = LivePreviewMode(rawValue:StudioProfile.current["实况翻页预览"]) ?? .second
        let auto = UIAccessibility.isVideoAutoplayEnabled && !UIAccessibility.isReduceMotionEnabled && sv.zoomScale == 1
        let photo = lpv.livePhoto
        let action = playback.playback(ready:photo != nil,tapped:tapped,mode:choice,autoplay:auto)
        guard let photo = photo else {
            if tapped { updateTag("载入中") }
            requestLive()
            return
        }
        guard let action = action else { return }
        cancelPreview()
        switch action {
        case .off: break
        case .full:
            lpv.stopPlayback()
            lpv.startPlayback(with:.full)
        case .system:
            lpv.startPlayback(with:.hint)
        case .second,.secondAndHalf:
            let overlay = LivePagePreview()
            preview = overlay
            contentView.insertSubview(overlay,aboveSubview:sv)
            layoutPreview()
            overlay.start(photo,mode:action) { [weak self,weak overlay] shown in
                guard let self = self,let overlay = overlay,self.preview === overlay else { return }
                self.preview = nil
                if !shown,self.playback.current,self.window != nil,UIApplication.shared.applicationState == .active {
                    self.lpv.startPlayback(with:.hint)
                }
            }
        }
    }

    @objc private func tapLive() { playLive(tapped:true) }
    func livePhotoView(_ livePhotoView:PHLivePhotoView,willBeginPlaybackWith playbackStyle:PHLivePhotoViewPlaybackStyle) {
        // The built-in press gesture takes over even if the muted preview is still loading.
        cancelPreview()
    }
    func scrollViewWillBeginZooming(_ scrollView:UIScrollView,with view:UIView?) { cancelPreview() }
    func setCurrent(_ on:Bool) {
        guard playback.current != on else { return }
        playback.select(on)
        if on { playLive() }
        else {
            cancelPreview()
            lpv.stopPlayback()
            if let id = liveRequest {
                liveGeneration += 1; liveRequest = nil
                PHImageManager.default().cancelImageRequest(id)
                updateTag()
            }
        }
    }

    @objc private func tapPlay() { onPlay?() }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { play.isHidden ? content : nil }
    func scrollViewDidZoom(_ s: UIScrollView) {
        // 缩小到比屏幕小时居中
        let v = content
        let dx = max(0, (s.bounds.width - v.frame.width) / 2), dy = max(0, (s.bounds.height - v.frame.height) / 2)
        v.center = CGPoint(x: v.frame.width / 2 + dx, y: v.frame.height / 2 + dy)
    }
    @objc private func dbl(_ g: UITapGestureRecognizer) {
        guard play.isHidden else { return }
        if sv.zoomScale > 1.01 { sv.setZoomScale(1, animated: true) }
        else {
            let p = g.location(in: content), w = sv.bounds.width / 2.5, h = sv.bounds.height / 2.5
            sv.zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
        }
    }
}

// MARK: - 导入：系统相册选择器 / 文件选择器
extension DualAlbumViewController: PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let group = DispatchGroup()
        var n = 0
        for r in results {
            let prov = r.itemProvider
            let isVideo = prov.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
            let type = isVideo ? UTType.movie.identifier : UTType.image.identifier
            guard prov.hasItemConformingToTypeIdentifier(type) else { continue }
            group.enter()
            prov.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                guard let url = url else { group.leave(); return }
                // 临时文件只在回调里有效：先复制到我们自己的临时目录，再交给 importFile
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
                try? FileManager.default.copyItem(at: url, to: copy)
                self.importFile(copy, isVideo: isVideo) { DispatchQueue.main.async { n += 1; group.leave() } }
            }
        }
        group.notify(queue: .main) { self.finishImport(n) }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let group = DispatchGroup()
        var n = 0
        for u in urls {
            let isVideo = UTType(filenameExtension: u.pathExtension)?.conforms(to: .movie) ?? false
            group.enter()
            importFile(u, isVideo: isVideo) { DispatchQueue.main.async { n += 1; group.leave() } }
        }
        group.notify(queue: .main) { self.finishImport(n) }
    }
}
