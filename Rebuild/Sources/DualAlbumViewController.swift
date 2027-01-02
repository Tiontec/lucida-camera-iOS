import UIKit
import SwiftUI
import AVFoundation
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

/// Empty space between the floating controls remains part of the scroll surface.
private final class AlbumFloatingBar: UIView {
    override func hitTest(_ point:CGPoint,with event:UIEvent?) -> UIView? {
        let hit = super.hitTest(point,with:event)
        return hit === self ? nil : hit
    }
}

private final class AlbumHeaderShade:UIView {
    override class var layerClass:AnyClass { CAGradientLayer.self }
    override init(frame:CGRect) {
        super.init(frame:frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        let gradient = layer as! CAGradientLayer
        gradient.colors = [0.62,0.49,0.44,0].map { UIColor.black.withAlphaComponent(CGFloat($0)).cgColor }
        gradient.locations = [0,0.38,0.67,1]
    }
    required init?(coder:NSCoder) { fatalError() }
}

/// 双摄相册：澄影双摄拍到的所有照片 / 实况 / 视频（取自系统相册，重开 App 还在，最新的排在底部）。
/// 默认四列，双指捏合或张开切换 1 至 24 列。点开全屏查看（实况可播放、可删除）；「选择」可多选删除；
/// 删除会同时删掉系统相册里的那一份，在「照片」App 里删掉的也会自动从这里消失。「导入」= 关闭相机并把本次拍的导入澄影相册。
final class DualAlbumViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var items: [DualCamViewController.Item] = []        // 本次拍摄（拍摄顺序，旧 → 新）
    var onImport: (() -> Void)?
    var onClose: (() -> Void)?

    var portfolio:Set<String>?
    private var knownIDs = Set<String>()
    private let originReader = OriginReader()
    private var sourceScan:Task<Void,Never>?
    private var sourceToken = UUID()
    private var verified = Set<String>()

    private func showCameraSources() {
        sourceScan?.cancel()
        sourceToken = UUID()
        let token = sourceToken
        let pool = allEntries, registered = knownIDs
        verified.formUnion(DualLibrary.captures)
        verified.formUnion(originReader.confirmed)
        let initial = verified
        setFilter("由澄影拍摄") { $0.ph == nil || initial.contains($0.id) }
        guard libraryMode,!pool.isEmpty else { return }
        if entries.isEmpty { emptyLabel.text = "正在识别本机作品…" }
        dateTitle.text = "正在核对旧照片…"
        sourceScan = Task.detached(priority:.utility) { [weak self] in
            var matches = initial
            // Process registered items first instead of waiting for the whole library.
            for prior in [true,false] {
                var count = 0, changed = false
                for entry in pool {
                    if Task.isCancelled { return }
                    guard let asset = entry.ph,registered.contains(entry.id) == prior,!matches.contains(entry.id) else { continue }
                    let found = autoreleasepool { OriginReader.matches(asset,known:prior) }
                    if found { matches.insert(entry.id); changed = true }
                    count += 1
                    if changed && (count == 1 || count % 500 == 0) {
                        await self?.receiveSources(matches,token:token,done:false)
                        changed = false
                    }
                }
                await self?.receiveSources(matches,token:token,done:!prior)
            }
        }
    }

    @MainActor private func receiveSources(_ matches:Set<String>,token:UUID,done:Bool) {
        guard sourceToken == token, filterName == "由澄影拍摄" else { return }
        let changed = !matches.isSubset(of:verified)
        verified.formUnion(matches)
        if changed {
            let ids = verified
            let previous = period
            let follow = entries.isEmpty || (oldestFirst && cv.contentOffset.y+cv.bounds.height >= cv.contentSize.height-4)
            filtering = { $0.ph == nil || ids.contains($0.id) }
            rebuildGrid()
            if follow && previous == 2 { locateLatest() }
            if previous != 2 { showPeriod(previous,animated:false) }
        }
        if done {
            sourceScan = nil
            lastDateKey = ""; updateDate()
            if entries.isEmpty { emptyLabel.text = "未找到可确认来源的作品，请检查照片访问权限" }
        } else if libraryTab == 0 {
            dateTitle.text = "已识别 \(entries.count) 项 · 正在核对旧照片…"
        }
    }
    private var entries: [DualEntry] = []               // 新 → 旧
    private var libraryMode = false
    private let pages = UIView()
    private let libraryViewport = UIView()
    private let headerShade = AlbumHeaderShade()
    private let headerHeight:CGFloat = 68
    private let refraction = AlbumDockRefraction()
    private let catalogPhotos = NSHashTable<UIImageView>.weakObjects()
    private var visibleArea:AlbumVisibleArea {
        AlbumVisibleArea(headerBottom:view.safeAreaInsets.top+headerHeight+(bannerH?.constant ?? 0),
                         safeBottom:view.safeAreaInsets.bottom)
    }
    private var cv: UICollectionView!
    private var cols = 4
    private let dateTitle = UILabel()
    private let libraryDock = UIStackView()
    private let periods = UIStackView()
    private let sourceArrow = UIButton(type:.system)
    private let tabLens = AlbumDockLens()
    private let periodLens = AlbumDockLens()
    private var requestedPeriod = 2 {
        didSet {
            for (i,button) in periods.arrangedSubviews.enumerated() {
                button.accessibilityTraits = i == requestedPeriod ? [.button,.selected] : .button
            }
            periodLens.land(in:periods,at:requestedPeriod,animated:oldValue != requestedPeriod)
        }
    }
    private let dockFeedback = UISelectionFeedbackGenerator()
    private var dockHover = -1

    private func chooseLibrary(_ next:Int) {
        if next != 0 && libraryTab == 0 && returnTab == next { close() }
        else if next != libraryTab { switchLibrary(next,slide:true) }
    }

    private weak var activeScrub:UIGestureRecognizer?
    private var dockTouch = AlbumDockTouch.idle

    private func finishScrub(in strip:UIStackView,nearest:Int,inside:Bool,animated:Bool) {
        let timeline = strip === periods
        let current = timeline ? requestedPeriod:libraryTab
        refraction.wake()
        let target = dockTouch.finish(current:current,nearest:nearest,inside:inside)
        activeScrub = nil
        dockHover = -1
        let lens = timeline ? periodLens:tabLens
        lens.land(in:strip,at:target,animated:animated,release:true)
        for (index,button) in strip.arrangedSubviews.enumerated() {
            button.tintColor = timeline || index != target ? .white : dualYellow
        }
        if target != current {
            if timeline { showPeriod(target) }
            else { chooseLibrary(target) }
        }
    }

    @objc private func cancelAlbumScrub() {
        guard dockTouch.active,let strip = activeScrub?.view as? UIStackView else { return }
        finishScrub(in:strip,nearest:0,inside:false,animated:false)
    }

    override func viewDidAppear(_ animated:Bool) {
        super.viewDidAppear(animated)
        refraction.start([tabLens,periodLens],in:view)
    }

    override func viewWillDisappear(_ animated:Bool) {
        super.viewWillDisappear(animated)
        cancelAlbumScrub()
        refraction.stop()
        pages.layer.removeAnimation(forKey:"album.page")
    }

    @objc private func albumResigningActive() {
        cancelAlbumScrub()
        refraction.clear()
        pages.layer.removeAnimation(forKey:"album.page")
    }

    @objc private func albumTransparencyChanged() {
        cancelAlbumScrub()
        tabLens.refreshMaterial()
        periodLens.refreshMaterial()
        if view.window != nil { refraction.start([tabLens,periodLens],in:view) }
    }

    /// Collect only images under the two clear surfaces, including at 24 columns.
    private func dockPhotos(_ area:CGRect) -> [AlbumDockPhoto] {
        guard !selecting,presentedViewController == nil else { return [] }
        let photos:[UIImageView]
        if libraryTab != 0 {
            guard let host = catalogs[libraryTab]?.view else { return [] }
            photos = catalogPhotos.allObjects.filter { $0.isDescendant(of:host) }
        } else if period != 2 {
            photos = Array(cards.visiblePhotos.values)
        } else {
            let rect = view.convert(area,to:cv)
            let attributes = cv.collectionViewLayout.layoutAttributesForElements(in:rect) ?? []
            photos = attributes.compactMap { (cv.cellForItem(at:$0.indexPath) as? AlbumCell)?.iv }
        }
        let sources = flyingPhotos.isEmpty ? photos : photos + flyingPhotos
        return sources.compactMap { AlbumDockPhoto($0,in:view,under:area) }.sorted {
            $0.tile.minY == $1.tile.minY ? $0.tile.minX < $1.tile.minX : $0.tile.minY < $1.tile.minY
        }
    }

    @objc private func scrubAlbum(_ touch:UIGestureRecognizer) {
        guard let strip = touch.view as? UIStackView else { return }
        let buttons = strip.arrangedSubviews
        let point = touch.location(in:strip)
        let timeline = strip === periods
        let lens = timeline ? periodLens:tabLens
        guard strip.bounds.width>0, !strip.isHidden,
              let next = buttons.indices.min(by:{ abs(buttons[$0].center.x-point.x) < abs(buttons[$1].center.x-point.x) }) else {
            if activeScrub === touch { cancelAlbumScrub() }
            return
        }
        switch touch.state {
        case .began,.changed:
            if touch.state == .began {
                guard !dockTouch.active else { return }
                if let pan = touch as? UIPanGestureRecognizer {
                    let delta = pan.translation(in:strip)
                    guard abs(delta.x) >= abs(delta.y) else { return }
                    dockTouch = .dragging
                } else { dockTouch = .holding(point.x) }
                activeScrub = touch
                lens.start(in:strip,touch:dockTouch)
                dockHover = timeline ? requestedPeriod:libraryTab
                dockFeedback.prepare()
            }
            guard activeScrub === touch else { return }
            refraction.wake()
            dockTouch.move(to:point.x)
            if dockHover != next { dockHover = next; dockFeedback.selectionChanged() }
            for (index,button) in buttons.enumerated() {
                button.tintColor = index == next ? dualYellow:.white
            }
            lens.follow(dockTouch.followsFinger ? point.x:buttons[next].center.x,in:strip,hover:next)
        case .ended,.cancelled,.failed:
            guard activeScrub === touch else { return }
            let commit = touch.state == .ended && strip.bounds.insetBy(dx:-36,dy:-44).contains(point)
            finishScrub(in:strip,nearest:next,inside:commit,animated:true)
        default: break
        }
    }
    private var catalogs = [Int:UIViewController]()
    private var catalogIndex:AlbumIndex?
    private let cards = AlbumPeriodsView()
    private var timeline:AlbumTimeline?
    private var period = 2
    private var dateRevision = 0
    private var preparingDates = false
    private var transitionCover:UIView?
    private let timelineQueue = DispatchQueue(label:"lucida.album.dates",qos:.userInitiated)
    private var albumCalendar:Calendar { Calendar(identifier:.gregorian) }
    private var lastWidth:CGFloat = 0

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let cv = cv, cv.bounds.width > 0 else { return }
        libraryDock.layoutIfNeeded()
        periods.layoutIfNeeded()
        tabLens.land(in:libraryDock,at:libraryTab,animated:false)
        periodLens.land(in:periods,at:requestedPeriod,animated:false)
        let area = visibleArea
        let insets = UIEdgeInsets(top:area.top,left:0,bottom:area.bottom,right:0)
        for scroll in [cv as UIScrollView,cards] where scroll.contentInset != insets {
            let previous = scroll.contentInset
            let offset = scroll.contentOffset.y
            let isTop = offset <= -previous.top + 0.5
            let isBottom = offset + scroll.bounds.height >= scroll.contentSize.height + previous.bottom - 1
            scroll.contentInset = insets
            scroll.verticalScrollIndicatorInsets = insets
            let proposed = isTop ? -area.top : (isBottom ? offset+area.bottom-previous.bottom : offset)
            scroll.contentOffset.y = area.clamped(proposed,contentHeight:scroll.contentSize.height,height:scroll.bounds.height)
        }
        defer { if positionAtLatest { locateLatest() } }
        guard lastWidth != cv.bounds.width else { return }
        lastWidth = cv.bounds.width
        updateGridSize()
        if period != 2 { cards.reloadData() }
    }

    private func updateGridSize() {
        guard let layout = cv.collectionViewLayout as? UICollectionViewFlowLayout else { return }
        let width = gridSide(cv.bounds.width)
        layout.itemSize = CGSize(width:width,height:width)
    }
    private var libraryTab = 0
    private var pinchSource:Int?
    private var pinchStart = 4
    private var lastDateKey = ""
    private let dates:DateIntervalFormatter = {
        let f = DateIntervalFormatter()
        f.locale = Locale(identifier:"zh_CN"); f.dateTemplate = "yMMMd"
        return f
    }()
    private var oldestFirst = true
    private var returnTab = 0
    private let back = DualCircleButton(symbol:"chevron.down",size:44)
    private let preferences = DualCircleButton(symbol:"gearshape",size:44)
    private var positionAtLatest = false
    private var flyingPhotos = [UIImageView]()
    private var allEntries = [DualEntry]()
    private let titleLabel = UILabel(), emptyLabel = UILabel()
    private let banner = UIButton(type: .system)
    private var bannerH: NSLayoutConstraint!
    private let selectBtn = UIButton(type: .system), importBtn = UIButton(type: .system)
    private let delBtn = UIButton(type: .system)
    private var selecting = false
    private var picked = Set<String>()
    private let mgr = PHCachingImageManager()
    private let fileCache = NSCache<NSString, UIImage>()

    deinit { sourceScan?.cancel(); NotificationCenter.default.removeObserver(self) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black; overrideUserInterfaceStyle = .dark
        back.setGlass(DualSettings.shared.glass)
        back.addTarget(self, action: #selector(close), for: .touchUpInside)
        preferences.setGlass(DualSettings.shared.glass)
        preferences.accessibilityLabel = "相册设置"
        preferences.addTarget(self,action:#selector(albumPreferences),for:.touchUpInside)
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
        let bar = AlbumFloatingBar()
        bar.translatesAutoresizingMaskIntoConstraints = false
        headerShade.translatesAutoresizingMaskIntoConstraints = false
        sourceArrow.setImage(UIImage(systemName:"chevron.down",withConfiguration:UIImage.SymbolConfiguration(pointSize:11,weight:.bold)),for:.normal)
        sourceArrow.tintColor = .white
        sourceArrow.accessibilityLabel = "切换照片来源"
        sourceArrow.cameraSurface(16)
        sourceArrow.addTarget(self,action:#selector(filterAlbum),for:.touchUpInside)
        [back, preferences, titleLabel, sourceArrow, selectBtn, importBtn].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview($0) }

        dateTitle.font = .systemFont(ofSize:12,weight:.medium)
        dateTitle.textColor = UIColor.white.withAlphaComponent(0.94)
        dateTitle.isUserInteractionEnabled = true
        dateTitle.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(filterAlbum)))
        for label in [titleLabel,dateTitle] {
            label.minimumScaleFactor = 0.58
            label.layer.shadowColor = UIColor.black.cgColor
            label.layer.shadowOffset = CGSize(width:0,height:1)
            label.layer.shadowOpacity = 0.95
            label.layer.shadowRadius = 2.5
        }
        dateTitle.adjustsFontSizeToFitWidth = true
        dateTitle.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(dateTitle)
        titleLabel.font = .boldSystemFont(ofSize:23)
        selectBtn.cameraSurface(22); importBtn.cameraSurface(22)
        banner.setTitle("只显示本次拍摄。要看到以前拍的、并和系统相册同步删除：设置 → 澄影 → 照片 → 读取和写入（点这里打开设置）", for: .normal)
        banner.titleLabel?.numberOfLines = 0; banner.titleLabel?.font = .systemFont(ofSize: 12); banner.tintColor = dualYellow
        banner.contentEdgeInsets = UIEdgeInsets(top: 4, left: 14, bottom: 4, right: 14)
        banner.titleLabel?.textAlignment = .center; banner.clipsToBounds = true
        banner.addTarget(self, action: #selector(openSettings), for: .touchUpInside)
        banner.translatesAutoresizingMaskIntoConstraints = false

        let lay = UICollectionViewFlowLayout(); lay.minimumInteritemSpacing = 2; lay.minimumLineSpacing = 2
        cv = UICollectionView(frame: .zero, collectionViewLayout: lay); cv.backgroundColor = .black
        cv.dataSource = self; cv.delegate = self; cv.translatesAutoresizingMaskIntoConstraints = false
        for scroll in [cv as UIScrollView,cards] {
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.automaticallyAdjustsScrollIndicatorInsets = false
        }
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

        libraryViewport.translatesAutoresizingMaskIntoConstraints = false
        libraryViewport.backgroundColor = .black
        libraryViewport.addSubview(cv)
        pages.translatesAutoresizingMaskIntoConstraints = false
        pages.clipsToBounds = true
        pages.backgroundColor = .black
        pages.addSubview(libraryViewport)
        pages.addSubview(emptyLabel)
        view.addSubview(pages)
        view.addSubview(headerShade)
        view.addSubview(bar)
        view.addSubview(banner)
        view.addSubview(delBtn)
        refraction.sample = { [weak self] rect in self?.dockPhotos(rect) ?? [] }
        fileCache.totalCostLimit = 48*1024*1024
        installLibraryDock()
        bannerH = banner.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            pages.topAnchor.constraint(equalTo:view.topAnchor),pages.bottomAnchor.constraint(equalTo:view.bottomAnchor),
            pages.leadingAnchor.constraint(equalTo:view.leadingAnchor),pages.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            headerShade.topAnchor.constraint(equalTo:view.topAnchor),headerShade.bottomAnchor.constraint(equalTo:banner.bottomAnchor,constant:34),
            headerShade.leadingAnchor.constraint(equalTo:view.leadingAnchor),headerShade.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor), bar.heightAnchor.constraint(equalToConstant: headerHeight),
            back.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 14), back.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            preferences.leadingAnchor.constraint(equalTo:back.trailingAnchor,constant:4),
            preferences.centerYAnchor.constraint(equalTo:bar.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo:preferences.trailingAnchor,constant:6),
            titleLabel.centerYAnchor.constraint(equalTo:bar.centerYAnchor,constant:-9),
            sourceArrow.leadingAnchor.constraint(equalTo:titleLabel.trailingAnchor,constant:5),
            sourceArrow.centerYAnchor.constraint(equalTo:titleLabel.centerYAnchor),
            sourceArrow.widthAnchor.constraint(equalToConstant:32),
            sourceArrow.heightAnchor.constraint(equalToConstant:32),
            sourceArrow.trailingAnchor.constraint(lessThanOrEqualTo:selectBtn.leadingAnchor,constant:-4),
            dateTitle.leadingAnchor.constraint(equalTo:titleLabel.leadingAnchor),
            dateTitle.trailingAnchor.constraint(equalTo:selectBtn.leadingAnchor,constant:-4),
            dateTitle.topAnchor.constraint(equalTo:titleLabel.bottomAnchor,constant:1),
            selectBtn.widthAnchor.constraint(equalToConstant:54), selectBtn.heightAnchor.constraint(equalToConstant:44),
            importBtn.widthAnchor.constraint(equalToConstant:54), importBtn.heightAnchor.constraint(equalToConstant:44),
            importBtn.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -16), importBtn.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            selectBtn.trailingAnchor.constraint(equalTo: importBtn.leadingAnchor, constant: -6), selectBtn.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            banner.topAnchor.constraint(equalTo: bar.bottomAnchor), banner.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: view.trailingAnchor), bannerH,
            libraryViewport.topAnchor.constraint(equalTo: pages.topAnchor), libraryViewport.leadingAnchor.constraint(equalTo: pages.leadingAnchor),
            libraryViewport.trailingAnchor.constraint(equalTo: pages.trailingAnchor), libraryViewport.bottomAnchor.constraint(equalTo: pages.bottomAnchor),
            cv.topAnchor.constraint(equalTo:libraryViewport.topAnchor), cv.leadingAnchor.constraint(equalTo:libraryViewport.leadingAnchor),
            cv.trailingAnchor.constraint(equalTo:libraryViewport.trailingAnchor), cv.bottomAnchor.constraint(equalTo:libraryViewport.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor), emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            delBtn.centerXAnchor.constraint(equalTo: view.centerXAnchor), delBtn.heightAnchor.constraint(equalToConstant: 44),
            delBtn.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14)])

        AlbumCache.shared.preheat()
        NotificationCenter.default.addObserver(self,selector:#selector(installSnapshot),name:AlbumCache.updated,object:nil)
        installSnapshot()
        // 第一次打开、还没问过读取权限：问一下，给了就重新载入
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined {
            PhotoSaver.auth { _ in AlbumCache.shared.preheat() }
        }
    }

    private func reload() {
        if PhotoSaver.canRead { AlbumCache.shared.invalidate() } else { installSnapshot() }
    }

    @objc private func installSnapshot() {
        refraction.clear()
        pages.layer.removeAnimation(forKey:"album.page")
        stopCardZoom()
        cardSource = nil
        let followNewest = oldestFirst && (entries.isEmpty ||
            cv.contentOffset.y + cv.bounds.height >= cv.contentSize.height + cv.adjustedContentInset.bottom - 3)
        let anchor = cv.indexPathsForVisibleItems.min().flatMap { path -> (String,CGFloat)? in
            guard cv.contentOffset.y > 0, entries.indices.contains(path.item),
                  let frame = cv.layoutAttributesForItem(at:path)?.frame else { return nil }
            return (entries[path.item].id,frame.minY-cv.contentOffset.y)
        }
        let previous = period
        let previousID = cards.focusedDay.flatMap { entries.indices.contains($0.index) ? entries[$0.index].id : nil }
        for host in catalogs.values {
            host.willMove(toParent:nil); host.view.removeFromSuperview(); host.removeFromParent()
        }
        catalogs.removeAll()
        knownIDs = Set(DualLibrary.ids)
        verified.formUnion(DualLibrary.captures)
        libraryMode = PhotoSaver.canRead
        let shared = AlbumCache.shared.index
        var pool = libraryMode ? (shared?.entries ?? []) : items.reversed().map(DualEntry.file)
        if let ids = portfolio { pool = pool.filter { ids.contains($0.id) } }
        catalogIndex = portfolio == nil && libraryMode ? shared : AlbumIndex(pool)
        allEntries = pool
        if filterName == "由澄影拍摄" && libraryTab == 0 { showCameraSources() }
        else { rebuildGrid() }
        if followNewest { locateLatest() }
        else if let (id,offset) = anchor, let index = entries.firstIndex(where:{ $0.id == id }) {
            cv.layoutIfNeeded()
            let path = IndexPath(item:index,section:0)
            if let frame = cv.layoutAttributesForItem(at:path)?.frame {
                cv.contentOffset.y = visibleArea.clamped(frame.minY-offset,contentHeight:cv.contentSize.height,height:cv.bounds.height)
            }
        }
        if previous != 2, !entries.isEmpty {
            let preferredDay = previousID.flatMap { id in entries.firstIndex { $0.id == id } }.flatMap {
                AlbumDay(entries[$0].captured,at:$0,calendar:albumCalendar)
            }
            showPeriod(previous,focus:preferredDay,animated:false)
        }
    }

    private func locateLatest() {
        guard !entries.isEmpty else { positionAtLatest = false; return }
        guard cv.bounds.height > 0, cv.bounds.width > 0 else { positionAtLatest = true; return }
        positionAtLatest = false
        cv.layoutIfNeeded()
        let bottom = cv.contentSize.height + cv.adjustedContentInset.bottom - cv.bounds.height
        cv.contentOffset.y = oldestFirst ? max(-cv.adjustedContentInset.top,bottom) : -cv.adjustedContentInset.top
        updateDate()
    }

    private func rebuildGrid() {
        clearFlights()
        transitionCover?.removeFromSuperview(); transitionCover = nil
        dateRevision &+= 1
        preparingDates = false; timeline = nil
        period = 2; requestedPeriod = 2
        cards.display([],entries:[],focus:nil)
        entries = filtering.map { allEntries.filter($0) } ?? allEntries
        if oldestFirst { entries.reverse() }
        if !picked.isEmpty { picked.formIntersection(entries.lazy.map { $0.id }) }
        titleLabel.text = (filterName.isEmpty ? (portfolio == nil ? "图库":"方案作品") : filterName)+" \(entries.count)"
        emptyLabel.text = filtering == nil ? (portfolio == nil ? "还没有拍摄内容":"没有可读取的方案作品") : "没有匹配项，点击顶部清除筛选"
        if libraryMode && catalogIndex == nil { emptyLabel.text = "正在读取图库…" }
        emptyLabel.isHidden = !entries.isEmpty
        bannerH.constant = libraryMode ? 0 : 52
        banner.isHidden = libraryMode
        selectBtn.isHidden = !libraryMode || entries.isEmpty
        if (!libraryMode || entries.isEmpty) && selecting { selecting = false; selectBtn.setTitle("选择", for: .normal) }
        syncDelete()
        cv?.reloadData()
        lastDateKey = ""
        switchLibrary(libraryTab)
        DispatchQueue.main.async { [weak self] in self?.updateDate() }
    }

    private func installLibraryDock() {
        cards.translatesAutoresizingMaskIntoConstraints = false
        libraryViewport.insertSubview(cards,aboveSubview:cv)
        NSLayoutConstraint.activate([cards.topAnchor.constraint(equalTo:cv.topAnchor),
            cards.bottomAnchor.constraint(equalTo:cv.bottomAnchor),
            cards.leadingAnchor.constraint(equalTo:cv.leadingAnchor),
            cards.trailingAnchor.constraint(equalTo:cv.trailingAnchor)])
        cards.choose = { [weak self] day, level, filter in
            guard let self = self else { return }
            if filter {
                let calendar = self.albumCalendar, prior = self.filtering
                let title = level == 0 ? "\(day.year)年" : (level == 1 ? day.monthTitle : day.title)
                self.setFilter(title) { item in
                    guard prior?(item) ?? true, let other = AlbumDay(item.captured,at:0,calendar:calendar) else { return false }
                    return day.contains(other,period:level)
                }
            } else { self.showPeriod(level == 0 ? 1 : 2,focus:day) }
        }
        libraryDock.axis = .horizontal; libraryDock.distribution = .fillEqually
        libraryDock.translatesAutoresizingMaskIntoConstraints = false
        libraryDock.isLayoutMarginsRelativeArrangement = true
        libraryDock.layoutMargins = UIEdgeInsets(top:4,left:5,bottom:4,right:5)
        for (index, pair) in [("图库","photo.on.rectangle"),("精选集","square.stack"),("搜索","magnifyingglass")].enumerated() {
            var config = UIButton.Configuration.plain()
            config.title = pair.0; config.image = UIImage(systemName:pair.1)
            config.imagePlacement = .top; config.imagePadding = 2; config.cornerStyle = .capsule
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { source in
                var attr = source; attr.font = .systemFont(ofSize:11,weight:.semibold); return attr
            }
            let button = UIButton(configuration:config,primaryAction:UIAction { [weak self] _ in
                if index == 0, self?.libraryTab == 0 {
                    if self?.filtering != nil { self?.setFilter("",nil) }
                    else if self?.period != 2 { self?.showPeriod(2) }
                    else if let self = self {
                        self.cv.setContentOffset(CGPoint(x:0,y:-self.cv.adjustedContentInset.top),animated:!StudioProfile.current.reduced)
                    }
                } else { self?.chooseLibrary(index) }
            })
            libraryDock.addArrangedSubview(button)
        }
        tabLens.install(on:libraryDock)
        view.addSubview(libraryDock)
        requestedPeriod = 2
        periods.translatesAutoresizingMaskIntoConstraints = false
        periods.distribution = .fillEqually
        periods.isLayoutMarginsRelativeArrangement = true
        periods.layoutMargins = UIEdgeInsets(top:3,left:3,bottom:3,right:3)
        for (i,name) in ["年","月","全部"].enumerated() {
            let button = UIButton(type:.system)
            button.setTitle(name,for:.normal)
            button.tintColor = .white
            button.layer.cornerRadius = 17
            button.addAction(UIAction { [weak self] _ in self?.showPeriod(i) },for:.touchUpInside)
            periods.addArrangedSubview(button)
        }
        requestedPeriod = period
        for strip in [libraryDock,periods] {
            let touch = UIPanGestureRecognizer(target:self,action:#selector(scrubAlbum(_:)))
            touch.maximumNumberOfTouches = 1
            strip.addGestureRecognizer(touch)
            let hold = UILongPressGestureRecognizer(target:self,action:#selector(scrubAlbum(_:)))
            hold.minimumPressDuration = 0.45
            hold.allowableMovement = 10
            strip.addGestureRecognizer(hold)
        }
        NotificationCenter.default.addObserver(self,selector:#selector(albumResigningActive),
            name:UIApplication.willResignActiveNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(albumTransparencyChanged),
            name:UIAccessibility.reduceTransparencyStatusDidChangeNotification,object:nil)
        periodLens.install(on:periods)
        view.addSubview(periods)
        NSLayoutConstraint.activate([
            libraryDock.bottomAnchor.constraint(equalTo:view.safeAreaLayoutGuide.bottomAnchor,constant:-4),
            libraryDock.centerXAnchor.constraint(equalTo:view.centerXAnchor),
            libraryDock.heightAnchor.constraint(equalToConstant:64),libraryDock.widthAnchor.constraint(equalToConstant:258),
            periods.bottomAnchor.constraint(equalTo:libraryDock.topAnchor,constant:-7),
            periods.centerXAnchor.constraint(equalTo:view.centerXAnchor),periods.widthAnchor.constraint(equalToConstant:192),periods.heightAnchor.constraint(equalToConstant:40)])
        switchLibrary(0)
    }

    private func switchLibrary(_ tab:Int,slide:Bool = false) {
        let previous = libraryTab
        if tab != previous { cancelAlbumScrub() }
        stopCardZoom()
        refraction.invalidate()
        // Animate the single content stage. The two bars, title, keyboard
        // and card geometry never inherit the horizontal translation.
        if slide,view.window != nil,previous != tab {
            let buttons = libraryDock.arrangedSubviews
            let side = AlbumPageMotion.entrance(from:buttons[previous].center.x,to:buttons[tab].center.x,
                                                reduced:StudioProfile.current.reduced)
            if let side = side {
                let push = CATransition()
                push.type = .push
                push.subtype = side == .right ? .fromRight : .fromLeft
                push.duration = AlbumPageMotion.duration
                refraction.beginSlide(side,in:view)
                push.timingFunction = CAMediaTimingFunction(controlPoints:0.22,0.76,0.25,1)
                // One key replaces any in-flight push. There are no old completion
                // handlers that could hide a page selected by a later tap.
                pages.layer.add(push,forKey:"album.page")
            }
        } else { pages.layer.removeAnimation(forKey:"album.page") }
        libraryTab = tab
        libraryViewport.isHidden = tab != 0
        clearFlights()
        let nested = tab == 0 && returnTab != 0
        back.setSymbol(nested ? "chevron.left" : "chevron.down",size:44)
        back.active = nested
        back.accessibilityLabel = nested ? (returnTab == 1 ? "返回精选集" : "返回搜索") : "关闭相册"
        if tab != 2 { view.endEditing(true) }
        if tab != 0 { transitionCover?.removeFromSuperview(); transitionCover = nil }
        for (index,host) in catalogs { host.view.isHidden = index != tab }
        NotificationCenter.default.post(name:AlbumIndex.tabChanged,object:tab)
        for (index,control) in libraryDock.arrangedSubviews.enumerated() {
            control.tintColor = index == tab ? dualYellow:.white
            control.backgroundColor = .clear
            control.layer.cornerRadius = 26
            control.accessibilityTraits = index == tab ? [.button,.selected] : .button
        }
        tabLens.land(in:libraryDock,at:tab,animated:true)
        cv.isHidden = tab != 0 || period != 2
        cards.isHidden = tab != 0 || period == 2
        periods.isHidden = selecting || tab != 0
        selectBtn.isHidden = tab != 0 || !libraryMode || entries.isEmpty
        emptyLabel.isHidden = tab != 0 || !entries.isEmpty
        dateTitle.isHidden = tab != 0 || period != 2
        sourceArrow.isHidden = tab != 0
        titleLabel.isUserInteractionEnabled = tab == 0
        if tab == 0 {
            titleLabel.text = (filterName.isEmpty ? (portfolio == nil ? "图库" : "方案作品") : filterName) + " \(entries.count)"
            lastDateKey = ""; updateDate()
            return
        }
        titleLabel.text = tab == 1 ? "精选集" : "搜索"
        guard let index = catalogIndex else {
            emptyLabel.isHidden = false
            return
        }
        guard catalogs[tab] == nil else { return }
        let page = AlbumCatalog(index:index,search:tab == 2,sources:tabLens.localOptics ? catalogPhotos : nil,
                                headerHeight:headerHeight+(bannerH?.constant ?? 0),select:{ [weak self, weak index] name,ids,rect in
            guard let self = self, self.catalogIndex === index, self.libraryTab == tab else { return }
            self.setFilter(name) { ids.contains($0.id) }
            self.cardSource = rect
            self.animateCard(opening:true,tab:tab)
        },tools:{ [weak self] index in
            guard let self = self else { return }
            switch index {
            case 0: self.showTools(PhotoMap(self.allEntries) { [weak self] ids in self?.setFilter("地图") { ids.contains($0.id) } })
            case 1: self.shelves(nil)
            case 2: self.showTools(PhotoIndexScan(entries:self.allEntries,mode:3) { [weak self] name,ids in self?.setFilter(name) { ids.contains($0.id) } })
            default: self.smartLibrary()
            }
        })
        let host = UIHostingController(rootView:page)
        catalogs[tab] = host
        addChild(host)
        host.view.backgroundColor = .black
        host.view.translatesAutoresizingMaskIntoConstraints = false
        pages.insertSubview(host.view,belowSubview:libraryViewport)
        NSLayoutConstraint.activate([host.view.topAnchor.constraint(equalTo:cv.topAnchor),
            host.view.bottomAnchor.constraint(equalTo:cv.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo:cv.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo:cv.trailingAnchor)])
        host.didMove(toParent:self)
        host.view.layoutIfNeeded()
    }

    private var cardSource:CGRect?
    private var cardZoom:UIViewPropertyAnimator?
    private var openingCard = false

    private func resetCardViewport() {
        libraryViewport.mask = nil
        libraryViewport.transform = .identity
        libraryViewport.alpha = 1
        libraryViewport.isUserInteractionEnabled = true
        for (index,host) in catalogs {
            host.view.isHidden = index != libraryTab
            host.view.isUserInteractionEnabled = true
        }
    }

    private func stopCardZoom() {
        guard let animator = cardZoom else { return }
        cardZoom = nil
        if animator.state == .active { animator.stopAnimation(true) }
        resetCardViewport()
    }

    private func finishCardReturn(_ tab:Int) {
        // Restore the catalog before changing the filter. No unfiltered cells
        // or scroll-to-newest operation may appear during the closing motion.
        libraryTab = tab
        setFilter("",nil)
    }

    private func animateCard(opening:Bool,tab:Int) {
        pages.layer.removeAnimation(forKey:"album.page")
        refraction.invalidate()
        view.layoutIfNeeded()
        let surface = libraryViewport
        guard let source = cardSource,let catalog = catalogs[tab]?.view,
              let geometry = AlbumCardGeometry(card:source,viewport:surface.bounds),
              !StudioProfile.current.reduced, view.window != nil else {
            if !opening { finishCardReturn(tab) }
            return
        }
        clearFlights()
        transitionCover?.removeFromSuperview()
        transitionCover = nil
        catalog.isHidden = false
        catalog.isUserInteractionEnabled = false
        catalog.layer.removeAllAnimations()
        catalog.alpha = 1
        surface.isUserInteractionEnabled = false
        let aperture = UIView()
        aperture.backgroundColor = .black
        aperture.layer.cornerCurve = .continuous
        surface.mask = aperture
        let compact = CGAffineTransform(translationX:geometry.offset.x,y:geometry.offset.y)
            .scaledBy(x:geometry.scale,y:geometry.scale)
        let apply:(Bool)->Void = { expanded in
            surface.transform = expanded ? .identity:compact
            aperture.frame = expanded ? surface.bounds:geometry.aperture
            aperture.layer.cornerRadius = expanded ? 0:geometry.radius
        }
        UIView.performWithoutAnimation {
            apply(!opening)
            surface.alpha = opening ? 0:1
        }
        let animator = UIViewPropertyAnimator(duration:0.365,controlPoint1:CGPoint(x:0.23,y:0.78),
                                               controlPoint2:CGPoint(x:0.22,y:1)) {
            apply(opening)
        }
        animator.addAnimations({ surface.alpha = opening ? 1:0 },delayFactor:opening ? 0:0.6)
        openingCard = opening
        cardZoom = animator
        animator.addCompletion { [weak self,weak animator] position in
            guard let self = self,let animator = animator,self.cardZoom === animator else { return }
            self.cardZoom = nil
            self.resetCardViewport()
            if (opening && position == .start) || (!opening && position == .end) {
                self.finishCardReturn(tab)
            }
        }
        animator.startAnimation()
    }

    private func updateDate() {
        guard cv != nil, libraryTab == 0, period == 2, !entries.isEmpty else { dateTitle.text = ""; return }
        let rect = visibleArea.unobscured(cv.bounds).insetBy(dx:0,dy:2)
        // The corners can land in a gutter or the incomplete last row.
        // Keep the fallback inside the same area, excluding obscured cells.
        var first = cv.indexPathForItem(at:CGPoint(x:rect.minX+4,y:rect.minY+3))?.item
        var last = cv.indexPathForItem(at:CGPoint(x:rect.maxX-4,y:rect.maxY-3))?.item
        if first == nil || last == nil {
            let cells = cv.collectionViewLayout.layoutAttributesForElements(in:rect) ?? []
            first = cells.map { $0.indexPath.item }.min()
            last = cells.map { $0.indexPath.item }.max()
        }
        guard let first = first,let last = last else { return }
        let key = "\(first)-\(last)"
        guard key != lastDateKey, entries.indices.contains(first),entries.indices.contains(last) else { return }
        lastDateKey = key
        guard let a = entries[first].captured,let b = entries[last].captured else { dateTitle.text = ""; return }
        dateTitle.text = dates.string(from:min(a,b),to:max(a,b))
    }
    private var lastDateRefresh:CFTimeInterval = 0
    func scrollViewDidScroll(_ s:UIScrollView) {
        refraction.wake()
        guard s === cv, !preparingDates else { return }
        let now = CACurrentMediaTime()
        if now-lastDateRefresh > 0.1 { lastDateRefresh = now; updateDate() }
    }
    func scrollViewDidEndDragging(_ s:UIScrollView,willDecelerate decelerate:Bool) {
        if s === cv && !decelerate { didStopScrolling() }
    }
    func scrollViewDidEndDecelerating(_ s:UIScrollView) {
        if s === cv { didStopScrolling() }
    }
    private func didStopScrolling() {
        updateDate()
        guard cols < 10 else { return }
        for path in cv.indexPathsForVisibleItems {
            guard entries.indices.contains(path.item), let asset = entries[path.item].ph,
                  let cell = cv.cellForItem(at:path) as? AlbumCell else { continue }
            let id = asset.localIdentifier
            if verified.contains(id) { cell.set(mine:true); continue }
            originReader.check(asset,registered:knownIDs.contains(id)) { [weak cell] mine in
                if cell?.entryID == id { cell?.set(mine:mine) }
            }
        }
    }

    @objc private func albumPreferences() {
        guard presentedViewController == nil else { return }
        view.endEditing(true)
        let limited = PHPhotoLibrary.authorizationStatus(for:.readWrite) == .limited
        let content = AlbumOptions(limited:limited,changed:{ [weak self] in
            guard let self = self else { return }
            self.fileCache.removeAllObjects()
            UIView.performWithoutAnimation {
                self.cv.reloadData()
                self.cards.reloadData()
            }
            NotificationCenter.default.post(name:.albumRangeChanged,object:nil)
        },open:{ [weak self] destination in
            self?.presentedViewController?.dismiss(animated:true) { [weak self] in
                guard let self = self else { return }
                switch destination {
                case .browsing:
                    self.showTools(AlbumBrowsingPreferences { [weak self] in
                        self?.albumTransparencyChanged()
                        self?.preferences.setGlass(DualSettings.shared.glass)
                        self?.back.setGlass(DualSettings.shared.glass)
                    })
                case .model: self.albumModelManager()
                case .permissions: self.openSettings()
                case .limited:
                    PHPhotoLibrary.shared().presentLimitedLibraryPicker(from:self) { _ in
                        DispatchQueue.main.async { AlbumCache.shared.invalidate() }
                    }
                }
            }
        })
        let menu = UIHostingController(rootView:content.preferredColorScheme(.dark))
        menu.overrideUserInterfaceStyle = .dark
        menu.view.backgroundColor = .clear
        menu.modalPresentationStyle = .popover
        menu.preferredContentSize = CGSize(width:315,height:limited ? 450:394)
        menu.popoverPresentationController?.sourceView = preferences
        menu.popoverPresentationController?.sourceRect = preferences.bounds
        menu.popoverPresentationController?.delegate = self
        present(menu,animated:true)
    }

    @objc private func close() {
        if selecting { toggleSelect(); return }
        if libraryTab == 0 && returnTab != 0 {
            if let animator = cardZoom {
                if openingCard && !animator.isReversed { animator.isReversed = true }
                return
            }
            animateCard(opening:false,tab:returnTab)
            return
        }
        dismiss(animated:true) { self.onClose?() }
    }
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
        if period != 2 || preparingDates { showPeriod(2,animated:false) }
        selecting.toggle(); picked.removeAll()
        selectBtn.setTitle(selecting ? "取消" : "选择", for: .normal)
        syncDelete(); cv.reloadData()
    }

    private func syncDelete() {
        refraction.clear()
        if selecting { cancelAlbumScrub() }
        libraryDock.isHidden = selecting
        periods.isHidden = selecting || libraryTab != 0
        delBtn.isHidden = !(selecting && !picked.isEmpty)
        delBtn.setTitle("操作（\(picked.count)）", for: .normal)
    }

    private var filtering:((DualEntry)->Bool)?
    private var filterName = ""
    private func setFilter(_ name:String,_ test:((DualEntry)->Bool)?) {
        if name != "由澄影拍摄" { sourceToken = UUID(); sourceScan?.cancel(); sourceScan = nil }
        if libraryTab != 0 && test != nil { returnTab = libraryTab; cardSource = nil; switchLibrary(0) }
        if test == nil { returnTab = 0; cardSource = nil }
        filtering = test; filterName = name; picked.removeAll(); rebuildGrid()
        locateLatest()
    }
    private func clearFlights() {
        flyingPhotos.forEach { $0.removeFromSuperview() }
        flyingPhotos.removeAll()
    }

    private func visibleImages(_ level:Int) -> [Int:UIImageView] {
        if level != 2 { return cards.visiblePhotos }
        guard cols <= 8 else { return [:] }
        var result = [Int:UIImageView]()
        for case let cell as AlbumCell in cv.visibleCells {
            if let path = cv.indexPath(for:cell) { result[path.item] = cell.iv }
        }
        return result
    }

    private func showPeriod(_ level:Int,focus:AlbumDay? = nil,animated:Bool = true) {
        stopCardZoom()
        requestedPeriod = level
        if level != 2 && timeline == nil {
            guard !preparingDates else { return }
            preparingDates = true
            dateTitle.text = "正在整理日期…"
            let pool = entries, revision = dateRevision, calendar = albumCalendar
            timelineQueue.async { [weak self] in
                guard self != nil else { return }
                let result = AlbumTimeline(count:pool.count,calendar:calendar) { pool[$0].captured }
                DispatchQueue.main.async {
                    guard let self = self, self.dateRevision == revision else { return }
                    self.preparingDates = false; self.timeline = result
                    self.lastDateKey = ""; self.updateDate()
                    if self.requestedPeriod != 2 {
                        self.showPeriod(self.requestedPeriod,focus:focus,animated:animated)
                    }
                }
            }
            return
        }
        if level != 2 && timeline?.years.isEmpty != false {
            requestedPeriod = 2; dateTitle.text = "暂无可用日期"
            return
        }
        guard level != period else { return }
        if libraryTab == 0 { pages.layer.removeAnimation(forKey:"album.page") }
        refraction.invalidate()
        let old = period
        let outgoing:UIView = old == 2 ? cv : cards
        let incoming:UIView = level == 2 ? cv : cards
        transitionCover?.removeFromSuperview()
        outgoing.layer.removeAllAnimations(); outgoing.transform = .identity; outgoing.alpha = 1
        let animate = animated && libraryTab == 0 && !StudioProfile.current.reduced && view.window != nil
        clearFlights()
        // Capture local geometry before the table recycles its rows.
        var origins = [Int:(CGRect,UIImage,CGFloat)]()
        if animate {
            for (i,photo) in visibleImages(old) {
                if let image = photo.image {
                    origins[i] = (photo.convert(photo.bounds,to:view),image,photo.layer.cornerRadius)
                }
            }
        }
        let cover = animate ? outgoing.snapshotView(afterScreenUpdates:false) : nil
        if let cover = cover {
            cover.isUserInteractionEnabled = false; cover.frame = libraryViewport.frame
            view.insertSubview(cover,belowSubview:headerShade)
        }
        transitionCover = cover
        var day = focus
        if day == nil,old == 2 {
            let p = CGPoint(x:cv.bounds.midX,y:visibleArea.unobscured(cv.bounds).midY)
            let i = cv.indexPathForItem(at:p)?.item ?? cv.indexPathsForVisibleItems.min()?.item ?? 0
            if entries.indices.contains(i) { day = AlbumDay(entries[i].captured,at:i,calendar:albumCalendar) }
        } else if day == nil { day = cards.focusedDay }
        period = level
        cv.isHidden = libraryTab != 0 || level != 2
        cards.isHidden = libraryTab != 0 || level == 2
        dateTitle.isHidden = libraryTab != 0 || level != 2
        if level == 2 {
            if let i = day?.index, entries.indices.contains(i) {
                cv.layoutIfNeeded()
                cv.scrollToItem(at:IndexPath(item:i,section:0),at:.centeredVertically,animated:false)
            }
            lastDateKey = ""; updateDate()
        } else if let timeline = timeline {
            cards.display(level == 0 ? timeline.years : timeline.months,entries:entries,focus:day)
        }
        guard let cover = cover else { return }
        incoming.layoutIfNeeded()
        var moves = [(UIImageView,CGRect,CGFloat)]()
        for (i,destination) in visibleImages(level) {
            guard let (rect,image,radius) = origins[i] else { continue }
            let target = destination.convert(destination.bounds,to:view)
            guard rect.intersects(libraryViewport.frame), target.intersects(libraryViewport.frame) else { continue }
            let photo = UIImageView(image:image)
            AlbumDisplay.configure(photo,enabled:AlbumDisplay.hdr)
            photo.contentMode = .scaleAspectFill
            photo.clipsToBounds = true
            photo.layer.cornerCurve = .continuous
            photo.layer.cornerRadius = radius
            photo.frame = rect
            if destination.image == nil { destination.image = image }
            view.insertSubview(photo,belowSubview:headerShade)
            flyingPhotos.append(photo)
            moves.append((photo,target,destination.layer.cornerRadius))
        }
        let matched = !moves.isEmpty
        let forward = level > old
        incoming.alpha = 0
        let small:CGFloat = matched ? 1 : (forward ? 0.93 : 1.07)
        incoming.transform = CGAffineTransform(scaleX:small,y:small)
        UIView.animate(withDuration:0.36,delay:0,options:[.curveEaseInOut,.allowUserInteraction,.beginFromCurrentState],animations:{
            for (photo,frame,radius) in moves {
                photo.frame = frame
                photo.layer.cornerRadius = radius
            }
            cover.alpha = 0
            cover.transform = CGAffineTransform(scaleX:1/small,y:1/small)
            incoming.transform = .identity; incoming.alpha = 1
        },completion:{ [weak self] _ in
            cover.removeFromSuperview()
            for (photo,_,_) in moves { photo.removeFromSuperview() }
            if self?.transitionCover === cover { self?.transitionCover = nil; self?.clearFlights() }
        })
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
            ("年、月、日",{ if self.libraryTab != 0 { self.returnTab = self.libraryTab }; self.switchLibrary(0); self.showPeriod(0) }),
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
        menu.addAction(UIAlertAction(title:oldestFirst ? "按时间从新到旧":"按时间从旧到新",style:.default) { _ in
            self.oldestFirst.toggle(); self.setFilter(self.filterName,self.filtering)
        })
        menu.addAction(UIAlertAction(title:"全部照片",style:.default) { _ in self.setFilter("",nil) })
        menu.addAction(UIAlertAction(title:"由澄影拍摄",style:.default) { _ in
            self.showCameraSources()
        })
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
        let ids = allEntries.map { $0.id }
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
    private var gridGap:CGFloat { cols > 10 ? 0.5 : 2 }
    private func gridSide(_ w:CGFloat) -> CGFloat {
        let scale = UIScreen.main.scale
        return max(1,floor((w - CGFloat(cols - 1)*gridGap)*scale/CGFloat(cols))/scale)
    }
    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        let point = g.location(in:cv)
        if g.state == .began {
            pinchStart = cols
            pinchSource = cv.indexPathForItem(at:point)?.item ?? cv.indexPathsForVisibleItems.min()?.item
        }
        guard let index = pinchSource, entries.indices.contains(index) else { return }
        if g.state == .ended || g.state == .cancelled {
            pinchSource = nil
            if cols != pinchStart && cols < 10 {
                UIView.performWithoutAnimation { cv.reloadItems(at:cv.indexPathsForVisibleItems) }
            }
            if g.state == .ended,cols == 1,pinchStart == 1,g.scale > 1.45,!selecting {
                collectionView(cv,didSelectItemAt:IndexPath(item:index,section:0))
            }
            return
        }
        guard g.state == .changed else { return }
        let desired = CGFloat(pinchStart)/max(0.04,g.scale)
        let next = [1,2,3,4,5,6,8,10,13,16,20,24].min { abs(CGFloat($0)-desired) < abs(CGFloat($1)-desired) } ?? cols
        guard next != cols,let flow = cv.collectionViewLayout as? UICollectionViewFlowLayout else { return }
        let screenY = point.y - cv.contentOffset.y
        cols = next; updateGridSize()
        flow.minimumInteritemSpacing = gridGap; flow.minimumLineSpacing = gridGap
        let side = gridSide(cv.bounds.width)
        let y = CGFloat(index/cols)*(side+gridGap)+side/2-screenY
        let rows = (entries.count+cols-1)/cols
        let maxY = CGFloat(rows)*(side+gridGap)-gridGap-cv.bounds.height+cv.adjustedContentInset.bottom
        let adjust = {
            flow.invalidateLayout()
            self.cv.contentOffset.y = max(-self.cv.adjustedContentInset.top,min(maxY,y))
            self.cv.layoutIfNeeded()
        }
        if cols <= 8 && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration:0.16,delay:0,options:[.allowUserInteraction,.beginFromCurrentState,.curveEaseOut],animations:adjust)
        } else { UIView.performWithoutAnimation(adjust) }
        for case let cell as AlbumCell in cv.visibleCells { cell.setDensity(cols) }
        updateDate()
    }

    func collectionView(_ c: UICollectionView, numberOfItemsInSection s: Int) -> Int { entries.count }
    func collectionView(_ c: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let cell = c.dequeueReusableCell(withReuseIdentifier: "c", for: ip) as! AlbumCell
        let e = entries[ip.item]
        if let old = cell.requestID { mgr.cancelImageRequest(old); cell.requestID = nil }
        cell.entryID = e.id
        cell.iv.image = nil
        AlbumDisplay.configure(cell.iv,enabled:AlbumDisplay.hdr)
        cell.set(video: e.isVideo, live: e.isLive, duration: e.duration)
        // 澄影拍的（澄影存储里的文件，或 DualLibrary.ids 里记着的系统相册项）加橙色细框
        cell.set(mine: false)
        if case .asset(let a0) = e {
            let key = a0.localIdentifier
            if verified.contains(key) { cell.set(mine:true) }
            else if cols >= 10 || cv.isDecelerating || cv.isDragging {
                cell.set(mine:knownIDs.contains(key))
            } else {
                originReader.check(a0, registered: knownIDs.contains(key)) { [weak cell] mine in
                    if cell?.entryID == key { cell?.set(mine: mine) }
                }
            }
        } else { cell.set(mine: true) }
        cell.set(selecting: selecting, picked: picked.contains(e.id))
        cell.setDensity(cols)
        let side = gridSide(c.bounds.width)
        switch e {
        case .asset(let a):
            let px = max(40,side * UIScreen.main.scale)
            let o = PHImageRequestOptions(); o.deliveryMode = .opportunistic; o.resizeMode = .fast; o.isNetworkAccessAllowed = cols < 10
            AlbumDisplay.configure(image: o,enabled:AlbumDisplay.hdr)
            cell.requestID = mgr.requestImage(for: a, targetSize: CGSize(width: px, height: px), contentMode: .aspectFill, options: o) { [weak cell] im, _ in
                if cell?.entryID == a.localIdentifier, let im = im { cell?.iv.image = im }
            }
        case .file(let it):
            let key = (it.url.path + String(Int(side))) as NSString
            if let im = fileCache.object(forKey: key) { cell.iv.image = im } else {
                DispatchQueue.global(qos: .userInitiated).async {
                    let im = DualAlbumViewController.thumb(it, max: max(120, min(900,side * 3)))
                    DispatchQueue.main.async {
                        if let im = im { self.fileCache.setObject(im, forKey: key, cost:Int(im.size.width * im.size.height * 4)) }
                        if cell.entryID == e.id { cell.iv.image = im }
                    }
                }
            }
        }
        return cell
    }
    func collectionView(_ c:UICollectionView,didEndDisplaying item:UICollectionViewCell,forItemAt path:IndexPath) {
        if let cell = item as? AlbumCell,let request = cell.requestID {
            mgr.cancelImageRequest(request); cell.requestID = nil; cell.entryID = ""
        }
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
        v.sourceThumb = { [weak self] id in
            guard let self = self,let index = self.entries.firstIndex(where: { $0.id == id }) else { return nil }
            let path = IndexPath(item:index,section:0)
            self.cv.layoutIfNeeded()
            if self.cv.cellForItem(at:path) == nil {
                self.cv.scrollToItem(at:path,at:.centeredVertically,animated:false)
                self.cv.layoutIfNeeded()
            }
            return (self.cv.cellForItem(at:path) as? AlbumCell)?.iv
        }
        v.modalPresentationStyle = .overFullScreen
        present(v,animated:false)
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
    var requestID: PHImageRequestID?
    func setDensity(_ count:Int) {
        let tiny = count >= 8
        for view in [badge,live,dur] as [UIView] { view.alpha = tiny ? 0:1 }
        mineFrame.layer.borderWidth = tiny ? 1:2.5
        check.transform = tiny ? CGAffineTransform(scaleX:0.56,y:0.56):.identity
    }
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

/// 全屏查看：左右翻页，双指缩放，双击放大 / 还原；实况轻点标记或按住画面播放（松手时自动短预览）；视频点中间播放；右上角可删除
final class DualPhotoViewer: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate {
    var entries: [DualEntry] = []
    var start = 0
    var onDeleted: (() -> Void)?
    private var cv: UICollectionView!
    private var didScroll = false
    private let dock = AlbumNavBar()
    var sourceThumb: ((String) -> UIImageView?)?
    private let exitButton = DualCircleButton(symbol:"chevron.left",size:40)
    private let detailDate = UILabel()
    private let strip = PhotoStrip()
    private let scrubPreview = AlbumTile(frame:.zero)
    private let detailFormatter:DateFormatter = {
        let d = DateFormatter(); d.dateStyle = .medium; d.timeStyle = .short; return d
    }()
    private var opening = true
    private var movingImage:UIImageView?
    private var originalRect = CGRect.zero
    private var chromeHidden = false
    private var landing:Int?
    private var dragOrigin = 0
    private var lastPage = -1
    private var previewIndex:Int { landing ?? currentIndex() }
    private var pageCell:ZoomCell? {
        cv.cellForItem(at:IndexPath(item:currentIndex(),section:0)) as? ZoomCell
    }
    private lazy var dismissPan = UIPanGestureRecognizer(target:self,action:#selector(pullPhoto(_:)))
    private var visible = false
    private var paging = false
    private var canPreview:Bool {
        visible && didScroll && !paging && movingImage == nil && UIApplication.shared.applicationState == .active
    }
    override func viewDidAppear(_ animated:Bool) {
        super.viewDidAppear(animated)
        visible = true; paging = false; landing = nil
        if opening {
            opening = false
            view.layoutIfNeeded()
            if beginTransfer(opening:true) { return }
        }
        syncPage()
    }
    override func viewWillDisappear(_ animated:Bool) {
        visible = false; strip.stopScrub(); suspendPlayback()
        super.viewWillDisappear(animated)
    }
    @objc private func suspendPlayback() {
        landing = nil
        for case let cell as ZoomCell in cv.visibleCells { cell.stopWarmup(); cell.setCurrent(false) }
    }
    @objc private func resumePlayback() {
        if visible { strip.stopScrub(); paging = false; syncPage() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let lay = UICollectionViewFlowLayout(); lay.scrollDirection = .horizontal; lay.minimumLineSpacing = 0; lay.minimumInteritemSpacing = 0
        cv = UICollectionView(frame: .zero, collectionViewLayout: lay); cv.isPagingEnabled = true; cv.backgroundColor = .clear
        cv.dataSource = self; cv.delegate = self; cv.showsHorizontalScrollIndicator = false
        cv.register(ZoomCell.self, forCellWithReuseIdentifier: "z")
        let nc = NotificationCenter.default
        nc.addObserver(self,selector:#selector(suspendPlayback),name:UIApplication.willResignActiveNotification,object:nil)
        nc.addObserver(self,selector:#selector(resumePlayback),name:UIApplication.didBecomeActiveNotification,object:nil)
        cv.frame = view.bounds; cv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(cv)
        scrubPreview.frame = view.bounds
        scrubPreview.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        scrubPreview.contentMode = .scaleAspectFit; scrubPreview.backgroundColor = .black
        scrubPreview.isHidden = true
        view.addSubview(scrubPreview)
        dismissPan.maximumNumberOfTouches = 1
        dismissPan.delegate = self
        view.addGestureRecognizer(dismissPan)
        let back = exitButton; back.setGlass(cameraGlassEnabled)
        back.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(back)
        back.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14).isActive = true
        back.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6).isActive = true
        detailDate.textColor = .white; detailDate.textAlignment = .center
        detailDate.font = .systemFont(ofSize:12,weight:.semibold)
        detailDate.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(detailDate)
        strip.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(strip)
        strip.choose = { [weak self] i,done in
            guard let self = self,self.entries.indices.contains(i) else { return }
            if !done {
                if self.scrubPreview.isHidden {
                    self.paging = true; self.suspendPlayback()
                    self.cv.isUserInteractionEnabled = false; self.dock.isUserInteractionEnabled = false
                    self.cv.setContentOffset(self.cv.contentOffset,animated:false)
                    self.scrubPreview.isHidden = false
                }
                let entry = self.entries[i]
                self.scrubPreview.load(entry,index:i,pixels:680,fit:true,placeholder:self.strip.thumbnail(at:i))
                self.detailDate.text = entry.captured.map { self.detailFormatter.string(from:$0) }
                return
            }
            let still = self.scrubPreview.index == i ? self.scrubPreview.image : self.strip.thumbnail(at:i)
            self.scrubPreview.isHidden = true; self.scrubPreview.stop()
            self.cv.isUserInteractionEnabled = true; self.dock.isUserInteractionEnabled = true
            self.paging = true; self.suspendPlayback()
            self.cv.scrollToItem(at:IndexPath(item:i,section:0),at:.centeredHorizontally,animated:false)
            self.cv.layoutIfNeeded()
            self.pageCell?.seed(still,id:self.entries[i].id)
            self.paging = false; self.lastPage = -1
            self.syncPage()
        }
        NSLayoutConstraint.activate([detailDate.centerXAnchor.constraint(equalTo:view.centerXAnchor),
            detailDate.bottomAnchor.constraint(equalTo:strip.topAnchor,constant:-2),
            strip.bottomAnchor.constraint(equalTo:view.safeAreaLayoutGuide.bottomAnchor,constant:-73),
            strip.centerXAnchor.constraint(equalTo:view.centerXAnchor),
            strip.widthAnchor.constraint(equalTo:view.widthAnchor,multiplier:0.84),
            strip.heightAnchor.constraint(equalToConstant:37),
            detailDate.widthAnchor.constraint(equalToConstant:180),detailDate.heightAnchor.constraint(equalToConstant:27)])
        detailDate.layer.shadowOpacity = 0.8; detailDate.layer.shadowRadius = 3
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
    func refreshEdited(_ id:String) {
        guard let i = entries.firstIndex(where:{ $0.id == id }),
              let asset = PHAsset.fetchAssets(withLocalIdentifiers:[id],options:nil).firstObject else { return }
        entries[i] = .asset(asset)
        lastPage = -1
        cv.reloadItems(at:[IndexPath(item:i,section:0)])
    }

    private func chrome(_ alpha:CGFloat) {
        dock.alpha = alpha
        exitButton.alpha = alpha
        detailDate.alpha = alpha; strip.alpha = alpha
        pageCell?.setBadges(alpha)
    }
    private func switchChrome() {
        chromeHidden.toggle()
        dock.setMoreOpen(false)
        UIView.animate(withDuration:0.2) { self.chrome(self.chromeHidden ? 0:1) }
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === dismissPan else { return true }
        let v = dismissPan.velocity(in:view)
        guard !strip.frame.contains(gestureRecognizer.location(in:view)), !dock.frame.contains(gestureRecognizer.location(in:view)) else { return false }
        return scrubPreview.isHidden && movingImage == nil && !cv.isDecelerating && v.y > abs(v.x) && pageCell?.canReturn == true
    }

    @objc private func close() {
        guard movingImage == nil else { return }
        strip.stopScrub()
        if beginTransfer(opening:false) { finishTransfer(close:true,velocity:0) }
        else { dismiss(animated:true) }
    }

    private func beginTransfer(opening:Bool) -> Bool {
        guard movingImage == nil,!entries.isEmpty,!UIAccessibility.isReduceMotionEnabled,
              let thumb = sourceThumb?(entries[currentIndex()].id),
              let image = pageCell?.still ?? thumb.image else { return false }
        suspendPlayback()
        let hero = UIImageView(image:image)
        AlbumDisplay.configure(hero,enabled:AlbumDisplay.hdr)
        hero.contentMode = .scaleAspectFill
        hero.clipsToBounds = true
        hero.layer.cornerCurve = .continuous
        let asset = entries[currentIndex()].ph
        let size = asset.map { CGSize(width:$0.pixelWidth,height:$0.pixelHeight) } ?? image.size
        originalRect = AVMakeRect(aspectRatio:size.width > 0 && size.height > 0 ? size:image.size,insideRect:view.bounds)
        hero.frame = opening ? thumb.convert(thumb.bounds,to:view) : originalRect
        legendBackground(opening ? 0:1)
        hero.layer.cornerRadius = opening ? 8:0
        movingImage = hero
        cv.isHidden = true
        view.addSubview(hero)
        if opening {
            chrome(0)
            finishTransfer(close:false,velocity:0)
        }
        return true
    }

    private func legendBackground(_ amount:CGFloat) {
        view.backgroundColor = UIColor.black.withAlphaComponent(amount)
    }

    @objc private func pullPhoto(_ pan:UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            _ = beginTransfer(opening:false)
        case .changed:
            guard let hero = movingImage else { return }
            let delta = pan.translation(in:view)
            let dy = max(0,delta.y)
            let progress = min(1,dy / max(1,view.bounds.height*0.47))
            let factor = 1 - 0.49*progress
            hero.bounds.size = CGSize(width:originalRect.width*factor,height:originalRect.height*factor)
            hero.center = CGPoint(x:originalRect.midX+delta.x*0.86,y:originalRect.midY+dy*0.76)
            hero.layer.cornerRadius = progress*26
            chrome(chromeHidden ? 0:max(0,1-progress*5))
            legendBackground(1-progress*0.84)
        case .ended,.cancelled,.failed:
            let v = pan.velocity(in:view).y
            let distance = pan.translation(in:view).y
            let finish = pan.state == .ended && v > -300 && (distance > view.bounds.height*0.12 || v > 760)
            if movingImage == nil { if finish { dismiss(animated:true) }; return }
            finishTransfer(close:finish,velocity:v)
        default:break
        }
    }

    private func finishTransfer(close:Bool,velocity:CGFloat) {
        guard let hero = movingImage else { return }
        let target = close ? sourceThumb?(entries[currentIndex()].id) : nil
        let rect = target.map { $0.convert($0.bounds,to:view) } ?? originalRect
        let duration = close ? max(0.2,0.34-Double(max(0,velocity))/16000) : 0.34
        UIView.animate(withDuration:duration,delay:0,usingSpringWithDamping:0.96,initialSpringVelocity:0,options:[.beginFromCurrentState],animations:{
            hero.frame = rect
            hero.layer.cornerRadius = close ? 6:0
            if close && target == nil { hero.alpha = 0 }
            self.legendBackground(close ? 0:1)
            self.chrome(close || self.chromeHidden ? 0:1)
        },completion:{ _ in
            if close { self.dismiss(animated:false); return }
            self.cv.isHidden = false
            hero.removeFromSuperview()
            self.movingImage = nil
            self.syncPage()
        })
    }

    private func currentIndex() -> Int {
        guard !entries.isEmpty else { return 0 }
        return max(0, min(entries.count - 1, Int((cv.contentOffset.x / max(1, cv.bounds.width)).rounded())))
    }

    /// 预热仅限手势朝向的下一页。松手即使用系统给出的目标页，减速结束再校正。
    private func syncPage() {
        guard !entries.isEmpty, scrubPreview.isHidden else { return }
        let i = currentIndex()
        if i != lastPage {
            lastPage = i
            dock.deleteEnabled = entries[i].ph != nil
            dock.video = entries[i].isVideo
            strip.show(entries,i)
            detailDate.text = entries[i].captured.map { detailFormatter.string(from:$0) }
        }
        for c in cv.visibleCells {
            guard let z = c as? ZoomCell, let ip = cv.indexPath(for:c) else { continue }
            z.setCurrent(canPreview && ip.item == previewIndex)
            z.setBadges(chromeHidden ? 0:1)
            if paging && (cv.isDragging || cv.isDecelerating) && ip.item != dragOrigin && visible { z.warmup() }
            if !paging && ip.item != previewIndex { z.stopWarmup() }
        }
    }
    func scrollViewDidScroll(_ s: UIScrollView) { if s === cv { syncPage() } }
    func scrollViewWillBeginDragging(_ s:UIScrollView) {
        guard s === cv else { return }
        dragOrigin = currentIndex()
        paging = true; suspendPlayback()
    }
    func scrollViewWillEndDragging(_ s:UIScrollView,withVelocity velocity:CGPoint,targetContentOffset:UnsafeMutablePointer<CGPoint>) {
        guard s === cv,!entries.isEmpty else { return }
        landing = max(0,min(entries.count-1,Int((targetContentOffset.pointee.x/max(1,s.bounds.width)).rounded())))
    }
    func scrollViewDidEndDragging(_ s:UIScrollView,willDecelerate decelerate:Bool) {
        guard s === cv else { return }
        if !decelerate { landing = nil }
        paging = false; syncPage()
    }
    func scrollViewDidEndDecelerating(_ s:UIScrollView) {
        if s === cv { landing = nil; paging = false; syncPage() }
    }
    func scrollViewDidEndScrollingAnimation(_ s:UIScrollView) {
        if s === cv { landing = nil; paging = false; syncPage() }
    }

    @objc private func deleteCurrent() {
        guard !entries.isEmpty, case .asset(let a) = entries[currentIndex()] else { return }
        let idx = currentIndex()
        DualLibrary.delete([a]) { [weak self] ok in
            guard let self = self, ok else { return }
            self.entries.remove(at: idx)
            self.lastPage = -1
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
        cell.singleTap = { [weak self] in self?.switchChrome() }
        cell.show(e, current: canPreview && ip.item == previewIndex) { [weak self, weak cell] in
            switch e {
            case .file(let it):
                if let self = self { AlbumDisplay.video(AVPlayerItem(url:it.url),from:self) }
            case .asset(let a):
                let o = PHVideoRequestOptions(); o.isNetworkAccessAllowed = true
                PHImageManager.default().requestPlayerItem(forVideo: a, options: o) { item, _ in
                    guard let item = item else { return }
                    DispatchQueue.main.async {
                        if let self = self, self.pageCell === cell { AlbumDisplay.video(item,from:self) }
                    }
                }
            }
        }
        return cell
    }
    func collectionView(_ c:UICollectionView,willDisplay cell:UICollectionViewCell,forItemAt ip:IndexPath) {
        (cell as? ZoomCell)?.setCurrent(canPreview && previewIndex == ip.item)
        if paging && visible && ip.item != dragOrigin { (cell as? ZoomCell)?.warmup() }
    }
    func collectionView(_ c: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt ip: IndexPath) {
        (cell as? ZoomCell)?.stopWarmup()
        (cell as? ZoomCell)?.setCurrent(false)
    }
}

private final class ZoomCell: UICollectionViewCell, UIScrollViewDelegate, PHLivePhotoViewDelegate {
    private let sv = UIScrollView(), iv = UIImageView(), lpv = PHLivePhotoView()
    private let play = UIButton(type: .system)
    private let liveTag = UIButton(type:.system)
    var singleTap: (() -> Void)?
    var canReturn: Bool { sv.zoomScale <= 1.001 }
    var still: UIImage? { iv.image }
    func setBadges(_ alpha: CGFloat) { liveTag.alpha = alpha; play.alpha = alpha }
    @objc private func tappedContent() { singleTap?() }
    private var warming = false
    private var liveAsset:PHAsset?
    private var liveRequest:PHImageRequestID?
    private var liveGeneration = 0
    private let placement = StudioProfile.current["实况标记位置"]
    private var onPlay: (() -> Void)?
    private var stillRequest:PHImageRequestID?
    private var assetID: String?
    func seed(_ image:UIImage?,id:String) {
        if assetID == id, iv.image == nil { iv.image = image }
    }
    private var playback = LivePagePlayback()
    private var preview:LivePagePreview?
    private let content = UIView()
    private var hdrAsset: PHAsset?
    private var cancelHDR: (() -> Void)?
    private var upgraded = false
    private var stillGeneration = 0

    private func requestActiveHDR() {
        guard playback.current,!upgraded,cancelHDR == nil,let asset = hdrAsset else { return }
        if #available(iOS 17,*),iv.image?.isHighDynamicRange == true { return }
        let token = stillGeneration
        cancelHDR = AlbumDisplay.request(asset) { [weak self] image in
            guard let self = self,self.playback.current,self.stillGeneration == token else { return }
            self.upgraded = true
            self.iv.image = image
        }
    }

    private func stopHDR() {
        cancelHDR?()
        cancelHDR = nil
    }

    deinit { cancelHDR?() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        sv.delegate = self; sv.minimumZoomScale = 1; sv.maximumZoomScale = 5
        sv.showsHorizontalScrollIndicator = false; sv.showsVerticalScrollIndicator = false
        sv.frame = contentView.bounds; sv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(sv)
        sv.addSubview(content)
        lpv.contentMode = .scaleAspectFit; lpv.isHidden = true; content.addSubview(lpv)
        // Keep the gain-map still visible at rest. Noninteractive UIImageView
        // lets PHLivePhotoView underneath keep its native press recognizer.
        iv.contentMode = .scaleAspectFit; content.addSubview(iv)
        lpv.delegate = self
        let dt = UITapGestureRecognizer(target: self, action: #selector(dbl(_:))); dt.numberOfTapsRequired = 2
        sv.addGestureRecognizer(dt)
        let single = UITapGestureRecognizer(target:self, action:#selector(tappedContent))
        single.require(toFail:dt)
        single.cancelsTouchesInView = false
        sv.addGestureRecognizer(single)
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
        if sv.zoomScale == 1 { content.frame = sv.bounds; iv.frame = content.bounds; lpv.frame = content.bounds }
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
        let y = placement == 3 ? max(top,area.maxY-AlbumNavBar.barHeight-141):top
        liveTag.frame = CGRect(x:x,y:y,width:w,height:44)
        layoutPreview()
    }

    func show(_ e: DualEntry, current: Bool, onPlay: @escaping () -> Void) {
        resetLive()
        if let id = stillRequest { PHImageManager.default().cancelImageRequest(id); stillRequest = nil }
        let token = stillGeneration
        let enabled = AlbumDisplay.hdr
        AlbumDisplay.configure(iv,enabled:enabled)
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
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var im: UIImage?
                if #available(iOS 17,*),enabled,!e.isVideo {
                    im = AlbumDisplay.read(it.url,edge:3000)
                }
                let decoded = im ?? DualAlbumViewController.thumb(it, max: 3000)
                DispatchQueue.main.async { if self?.stillGeneration == token { self?.iv.image = decoded } }
            }
        case .asset(let a):
            let o = PHImageRequestOptions(); o.deliveryMode = .opportunistic; o.isNetworkAccessAllowed = true
            AlbumDisplay.configure(image: o,enabled:enabled)
            let big: CGFloat = DualLibrary.isLive(a) ? 1600 : 3000
            stillRequest = PHImageManager.default().requestImage(for:a,targetSize:CGSize(width:big,height:big),contentMode:.aspectFit,options:o) { [weak self] im,_ in
                guard let im = im else { return }
                DispatchQueue.main.async {
                    guard let self = self, self.stillGeneration == token,!self.upgraded else { return }
                    self.iv.image = im
                }
            }
            if !e.isVideo && enabled {
                hdrAsset = a
                requestActiveHDR()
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
        if let id = stillRequest { PHImageManager.default().cancelImageRequest(id); stillRequest = nil }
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
        stopHDR()
        hdrAsset = nil
        upgraded = false
        stillGeneration &+= 1
        playback = LivePagePlayback()
        warming = false
        cancelPreview()
        liveGeneration += 1
        if let id = liveRequest { PHImageManager.default().cancelImageRequest(id) }
        liveRequest = nil; liveAsset = nil; updateTag()
    }
    func warmup() {
        let mode = LivePreviewMode(rawValue:StudioProfile.current["实况翻页预览"]) ?? .second
        guard liveAsset != nil,!warming,!playback.current,mode != .off,UIAccessibility.isVideoAutoplayEnabled,
              !UIAccessibility.isReduceMotionEnabled, UIApplication.shared.applicationState == .active else { return }
        warming = true
        if let photo = lpv.livePhoto {
            if mode == .second || mode == .secondAndHalf { preparePreview(photo,mode:mode,paused:true) }
        } else { requestLive() }
    }
    func stopWarmup() {
        guard warming else { return }
        warming = false
        cancelPreview()
        if let id = liveRequest {
            liveGeneration += 1; liveRequest = nil
            PHImageManager.default().cancelImageRequest(id)
        }
    }
    private func requestLive() {
        guard let asset = liveAsset,liveRequest == nil else { return }
        liveGeneration += 1
        let generation = liveGeneration
        let options = PHLivePhotoRequestOptions()
        AlbumDisplay.configure(livePhoto: options,enabled:AlbumDisplay.hdr)
        options.deliveryMode = .highQualityFormat; options.isNetworkAccessAllowed = !warming
        liveRequest = PHImageManager.default().requestLivePhoto(for:asset,targetSize:CGSize(width:1600,height:1600),contentMode:.aspectFit,options:options) { [weak self] photo,info in
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) == true
            DispatchQueue.main.async {
                guard let self = self,generation == self.liveGeneration,!degraded else { return }
                self.liveRequest = nil
                guard let photo = photo else {
                    if self.warming { return }
                    if self.playback.current, (info?[PHImageResultIsInCloudKey] as? Bool) == true && !options.isNetworkAccessAllowed {
                        self.requestLive(); return
                    }
                    self.updateTag("重试"); return
                }
                self.updateTag()
                self.sv.setZoomScale(1,animated:false)
                self.lpv.livePhoto = photo; self.lpv.isHidden = false; self.iv.isHidden = false
                self.setNeedsLayout()
                if self.warming {
                    self.warming = false
                    self.warmup()
                } else { self.playLive() }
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
        if let preview = preview, action == .second || action == .secondAndHalf {
            preview.activate()
            return
        }
        cancelPreview()
        switch action {
        case .off: break
        case .full:
            lpv.stopPlayback()
            lpv.startPlayback(with:.full)
        case .system:
            lpv.startPlayback(with:.hint)
        case .second,.secondAndHalf:
            preparePreview(photo,mode:action,paused:false)
        }
    }
    private func preparePreview(_ photo:PHLivePhoto,mode:LivePreviewMode,paused:Bool) {
        let overlay = LivePagePreview()
        preview = overlay
        contentView.insertSubview(overlay,aboveSubview:sv)
        layoutPreview()
        overlay.start(photo,mode:mode,paused:paused) { [weak self,weak overlay] shown in
            guard let self = self,let overlay = overlay,self.preview === overlay else { return }
            self.preview = nil
            if !shown,self.playback.current,self.window != nil,UIApplication.shared.applicationState == .active {
                self.lpv.startPlayback(with:.hint)
            }
        }
    }

    @objc private func tapLive() { playLive(tapped:true) }
    func livePhotoView(_ livePhotoView:PHLivePhotoView,willBeginPlaybackWith playbackStyle:PHLivePhotoViewPlaybackStyle) {
        // The built-in press gesture takes over even if the muted preview is still loading.
        cancelPreview()
        iv.isHidden = true
    }
    func livePhotoView(_ livePhotoView:PHLivePhotoView,didEndPlaybackWith playbackStyle:PHLivePhotoViewPlaybackStyle) {
        iv.isHidden = false
    }
    func scrollViewWillBeginZooming(_ scrollView:UIScrollView,with view:UIView?) { cancelPreview() }
    func setCurrent(_ on:Bool) {
        guard playback.current != on else { return }
        playback.select(on)
        if on { warming = false; requestActiveHDR(); playLive() }
        else {
            stopHDR()
            cancelPreview()
            lpv.stopPlayback()
            iv.isHidden = false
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
