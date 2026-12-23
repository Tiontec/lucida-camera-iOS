import UIKit

// 设置整页：主页 → 集合页 → 单选列表页。内容全部由 SettingsRegistry 描述，这里只负责把注册表画出来：
//   live 的项：正常显示，读写真实设置（SettingsStore）；soon 的项：整行变灰，点击提示「不可用」。

/// 设置各页共用的上下文：怎么通知相机界面、怎么跳页
final class SettingsContext {
    /// 通知相机界面设置变了（Bool = 需要重新配置摄像头）
    var onChange: ((Bool) -> Void)?
    var applyPlan:PlanApplication?
    weak var nav: UINavigationController?
    /// 玻璃 / 平面切换后，所有已打开的页面重画
    var refreshAll: () -> Void = {}

    func changed(_ reconfigure: Bool) { onChange?(reconfigure) }
    func push(_ kind: SettingsPageKind) {
        guard let nav = nav else { return }
        let to = SettingsPageViewController(ctx: self, kind: kind)
        if !StudioProfile.current.reduced,case .page(let a) = kind, a == "log" || a == "about", SettingsWave.otherOn, #available(iOS 17.0, *) {
            SettingsWaveNav.forward(nav: nav, to: to, cacheKey: a == "about" ? SettingsWaveNav.aboutCacheKey : nil)   // 设置 → 故障报告 / 关于：播前进波浪
            return
        }
        nav.pushViewController(to, animated: !StudioProfile.current.reduced)
    }
}

enum SettingsPageKind {
    case home                 // 设置主页
    case collection(String)   // 某个集合的页面（集合 id）
    case radio(String)        // 单选列表页（设置项 id）
    case page(String)         // 独立页面（dest：log / cams / version / about / donate），内容在 SettingsPagesM3.swift
}

final class SettingsPageViewController: UIViewController, UIScrollViewDelegate {
    let ctx: SettingsContext
    let kind: SettingsPageKind
    let st = DualSettings.shared

    private let scroll = UIScrollView()
    let stack = UIStackView()
    private let titleLabel = UILabel()
    /// 标题外面的液态玻璃长条罩：系统材质（滚动时跟着变）
    private let titleGlass = DualBackdrop(radius: 19)
    private let backBtn = DualCircleButton(symbol: "chevron.left", size: 40)
    private let toast = DualToastView()
    private var toastGen = 0
    /// 日志页：日志有新内容时刷新（离开页面时移除）
    var logObserver: NSObjectProtocol?
    var logRefresh: DispatchWorkItem?
    var logMore:(()->Void)?
    private var logDeferred = false
    private var logAppendQueued = false
    func scheduleLogRefresh() {
        guard logRefresh == nil,viewIfLoaded?.window != nil else { return }
        let pending = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.logRefresh = nil
            guard self.viewIfLoaded?.window != nil else { return }
            if self.scroll.isTracking || self.scroll.isDecelerating || self.logEditing {
                self.scheduleLogRefresh()
            } else if self.scroll.contentOffset.y <= 0 {
                self.rebuild()
            } else {
                self.logDeferred = true
            }
        }
        logRefresh = pending
        DispatchQueue.main.asyncAfter(deadline:.now()+0.65,execute:pending)
    }
    var logEditing:Bool { viewIfLoaded?.window?.isKeyWindow == true && logField?.isFirstResponder == true }
    weak var logField:UITextField?
    /// 日志页：筛选（0 全部 / 1 警告及以上 / 2 错误）和已展开的条目
    var logFilter = 0
    /// 日志搜索词（空格分隔，多个词都要命中）与当前选中的标签（nil = 全部标签）
    var logQuery = ""
    var logTag: String? = nil
    var expandedLogKeys = Set<String>()
    /// 版本更新页：旧版记录（11.x）是否展开（默认折叠）
    var versionOldExpanded = false
    var versionExpanded = Set(["installed"])
    var checkedRelease: (release: CameraRelease, endpoint: URL, newer: Bool)?

    init(ctx: SettingsContext, kind: SettingsPageKind) {
        self.ctx = ctx
        self.kind = kind
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var isHome: Bool { if case .home = kind { return true } else { return false } }

    private var pageTitle: String {
        switch kind {
        case .home: return "设置"
        case .collection(let id): return SettingsRegistry.collection(id)?.title ?? "设置"
        case .radio(let id): return SettingsRegistry.item(id)?.title ?? "设置"
        case .page(let dest): return m3Title(dest)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PanelPalette.pageBg
        overrideUserInterfaceStyle = PanelPalette.isLight ? .light : .dark

        backBtn.setSymbol(isHome ? "chevron.down" : "chevron.left", size: 40)
        backBtn.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        backBtn.accessibilityLabel = isHome ? "关闭" : "返回"
        titleLabel.text = pageTitle; titleLabel.textColor = PanelPalette.text
        titleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        // 顶栏：返回按钮 + 标题各自一件液态玻璃长条罩（把按钮 / 「更多设置」罩住，实时显示下方内容）。
        // 不再画任何横线 / 横杠：以前标题下面那条贯穿全宽的灰线就是用户说的「黑色横杠」，已去掉。
        let bar = UIView()
        for v in [backBtn, titleGlass, titleLabel] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(v) }
        // 标题和玻璃背景同级。UIVisualEffectView 不允许直接添加子视图。
        bar.translatesAutoresizingMaskIntoConstraints = false

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.delegate = self
        view.addSubview(scroll)
        view.addSubview(bar)    // 让返回按钮始终在滚动区上方
        stack.axis = .vertical; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        toast.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toast)

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor), bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 60),
            backBtn.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 16), backBtn.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            titleGlass.centerXAnchor.constraint(equalTo: bar.centerXAnchor), titleGlass.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            titleGlass.heightAnchor.constraint(equalToConstant: 38),
            titleGlass.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor, constant: -16),
            titleGlass.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 16),
            titleLabel.topAnchor.constraint(equalTo: titleGlass.topAnchor), titleLabel.bottomAnchor.constraint(equalTo: titleGlass.bottomAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: titleGlass.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: view.topAnchor),          // 滚动区延伸到屏幕顶端：内容从标题栏下面滚过，玻璃罩才有东西可以折射
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 68),   // 初始位置：标题栏 60 + 间距 8
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -40),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
            toast.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 4),
            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24)])
    }

    deinit {
        if let o = logObserver { NotificationCenter.default.removeObserver(o) }
        titleGlassShock?.cancel()
    }


    func scrollViewDidScroll(_ s: UIScrollView) {
        if titleGlass.mode == .refract { refreshTitleGlass() }
        if logDeferred && s.contentOffset.y <= 0 {
            logDeferred = false
            scheduleLogRefresh()
        }
        guard logMore != nil,!logAppendQueued,s.bounds.maxY + s.bounds.height > s.contentSize.height else { return }
        logAppendQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.logMore?()
            self.logAppendQueued = false
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        rebuild()      // 从子页回来时，右侧的当前值要刷新
        // 故障报告页：关掉左滑返回。左滑会绕过波浪、直接滑走页面，返回只走按钮（波浪）
        if case .page(let a) = kind, a == "log" || a == "about", SettingsWave.otherOn { navigationController?.interactivePopGestureRecognizer?.isEnabled = false }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if case .page(let a) = kind, a == "log" || a == "about" { navigationController?.interactivePopGestureRecognizer?.isEnabled = true }
    }

    @objc private func backTapped() {
        if #available(iOS 17.0, *), let m = SettingsWaveNav.activeModel { m.isRevealed = false; return }   // 动画中途返回：从当前位置倒放
        if isHome { dismiss(animated: true); return }
        if case .page(let a) = kind, a == "log" || a == "about", SettingsWave.otherOn, #available(iOS 17.0, *), let nav = navigationController {
            SettingsWaveNav.back(nav: nav)                 // 故障报告 → 设置：播返回波浪
            return
        }
        navigationController?.popViewController(animated: true)
    }

    // MARK: - 画页面

    /// 按注册表重画整页（玻璃 / 平面切换、从子页返回时调用）
    func rebuild() {
        view.backgroundColor = PanelPalette.pageBg                 // 面板样式可能刚换（纯色 / 玻璃）
        titleLabel.textColor = PanelPalette.text
        backBtn.setGlass(st.glass)
        titleGlass.apply(glass: st.glass, flat: UIColor(white: 0, alpha: 0.35))     // 标题长条罩：玻璃开 = 系统材质
        toast.setGlass(st.glass)
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        switch kind {
        case .home: buildHome()
        case .collection(let id): if let c = SettingsRegistry.collection(id) { buildCollectionPage(c) }
        case .radio(let id): if let it = SettingsRegistry.item(id) { buildRadioPage(it) }
        case .page(let dest): buildM3(dest)
        }
        refreshTitleGlass()
    }

    // MARK: - 标题液态玻璃罩：实时显示下方内容

    /// 把标题罩正下方的一块页面内容截下来，画进玻璃罩（滚动时内容跟着动 = 「实时显示下方内容」）。
    /// 相机页的玻璃折射用的是取景画面（GlassRefractHub），设置页里没有取景画面，所以用「定时截自己」的方案：
    /// 重画后延迟取一次，滚动时通过 scrollViewDidScroll 更新。
    private var titleGlassShock: DispatchWorkItem?
    private func refreshTitleGlass() {
        guard titleGlass.mode == .refract, titleGlassShock == nil else { return }
        let w = DispatchWorkItem { [weak self] in self?.titleGlassShock = nil; self?.paintTitleGlass() }
        titleGlassShock = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
    }

    private func paintTitleGlass() {
        guard st.glass,dualClassicGlass, titleGlass.window != nil, !titleGlass.isHidden else { return }
        // 只在自绘折射模式补画面；iOS 26 原生 UIGlassEffect 自己带实时效果，不用截
        guard titleGlass.mode == .refract else { return }
        let rectInPage = titleGlass.convert(titleGlass.bounds, to: scroll)
        guard rectInPage.width > 4, rectInPage.height > 4 else { return }
        let renderer = UIGraphicsImageRenderer(size: rectInPage.size)
        let img = renderer.image { _ in
            _ = scroll.drawHierarchy(in: scroll.bounds.offsetBy(dx: -rectInPage.minX, dy: -rectInPage.minY), afterScreenUpdates: false)
        }
        titleGlass.showRefractionCustom(img.cgImage)
    }

    private var matches:UIStackView?
    @objc private func searchChanged(_ field:UITextField) {
        guard let box = matches else { return }
        box.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let query = (field.text ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        box.isHidden = query.isEmpty
        guard !query.isEmpty else { return }
        for section in SettingsRegistry.collections {
            let card = SettingsCard(glass:st.glass)
            var found = false
            for item in section.groups.flatMap({ $0.items }) where item.status == .live {
                guard ([section.title,item.title,item.sub] + item.options.map { $0.title }).joined().localizedCaseInsensitiveContains(query) else { continue }
                for row in rows(for:item) { card.addRow(row); found = true }
            }
            if found { box.addArrangedSubview(SettingsText.subhead(section.title)); box.addArrangedSubview(card) }
        }
        if box.arrangedSubviews.isEmpty { box.addArrangedSubview(SettingsText.note("没有匹配的相机设置")) }
    }
    private func buildHome() {
        let search = UISearchTextField()
        search.placeholder = "搜索拍摄、实况、界面设置"
        search.heightAnchor.constraint(equalToConstant:44).isActive = true
        search.addTarget(self,action:#selector(searchChanged(_:)),for:.editingChanged)
        scroll.keyboardDismissMode = .onDrag
        stack.addArrangedSubview(search); spaceAfterLast(12)
        let matches = UIStackView(); matches.axis = .vertical; matches.spacing = 8
        matches.isHidden = true; self.matches = matches
        stack.addArrangedSubview(matches); spaceAfterLast(18)
        let card = SettingsCard(glass:st.glass)
        let location = GlassSwitch(on:CapturePreferences.enabled)
        location.glass = st.glass
        location.widthAnchor.constraint(equalToConstant:50).isActive = true
        location.heightAnchor.constraint(equalToConstant:28).isActive = true
        location.onChange = { CapturePreferences.shared.toggle($0) }
        card.addRow(SettingsRowView(title:"拍摄保留位置",sub:"需允许定位，分享原图可能包含坐标",accessory:location,interactiveAccessory:true))
        let plans = SettingsRowView(title:"个人方案",sub:"保存当前设置 · 导入或导出 JSON",accessory:chevron())
        plans.onTap = { [weak self] in
            guard let self = self else { return }
            let manager = PlanManager(style:.insetGrouped)
            manager.applyPlan = { [weak self] runtime,completion in
                guard let self = self,let apply = self.ctx.applyPlan else {
                    completion(false,"请返回相机后重新打开设置。"); return
                }
                apply(runtime) { ok,note in
                    self.ctx.refreshAll()
                    completion(ok,note)
                }
            }
            self.present(UINavigationController(rootViewController:manager),animated:true)
        }
        let studioRow = SettingsRowView(title:"拍摄工作室",sub:"快门与玻璃 · 实况 · HSL 与曲线 · 全景",accessory:chevron())
        studioRow.onTap = { [weak self] in
            guard let self = self else { return }
            self.studio(image:PlanTools.preview?()) { p in
                let old = StudioProfile.current
                StudioProfile.current = p
                self.ctx.changed(StudioProfile.sections[3].1.contains { p[$0] != old[$0] })
                self.ctx.refreshAll()
            }
        }
        card.addRow(studioRow)
        card.addRow(plans); stack.addArrangedSubview(card); spaceAfterLast(20)
        for s in SettingsRegistry.sections {
            // 章节标题 + 标题下的分割线，一章一块
            let t = SettingsText.heading(s.title)
            stack.addArrangedSubview(t)
            stack.setCustomSpacing(6, after: t)
            let line = UIView()
            line.backgroundColor = PanelPalette.hover
            line.translatesAutoresizingMaskIntoConstraints = false
            line.heightAnchor.constraint(equalToConstant: 1).isActive = true
            stack.addArrangedSubview(line)
            stack.setCustomSpacing(10, after: line)
            for id in s.ids {
                guard let c = SettingsRegistry.collection(id) else { continue }
                switch c.kind {
                case .inline:
                    addGroups(of: c)
                case .page:
                    let card = SettingsCard(glass: st.glass)
                    let chev = chevron()
                    let row = SettingsRowView(title: c.title, sub: "", value: c.summary, accessory: chev)
                    let cid = c.id
                    row.onTap = { [weak self] in self?.ctx.push(.collection(cid)) }
                    card.addRow(row)
                    stack.addArrangedSubview(card)
                    spaceAfterLast(10)
                }
            }
            spaceAfterLast(24)      // 章与章之间空开
        }
    }

    private func buildCollectionPage(_ c: SCollection) {
        if !c.intro.isEmpty {
            stack.addArrangedSubview(SettingsText.note(SettingsRegistry.resolve(c.intro)))
            spaceAfterLast(6)
        }
        addGroups(of: c)
    }

    /// 把集合里的各分组画成：灰色小标题 + 卡片（一行一项）+ 灰色说明
    private func addGroups(of c: SCollection) {
        for g in c.groups {
            if !g.head.isEmpty && g.head != c.title {
                stack.addArrangedSubview(SettingsText.subhead(g.head))
                spaceAfterLast(6)
            }
            let card = SettingsCard(glass: st.glass)
            var notes: [String] = []
            for it in g.items {
                for r in rows(for: it) { card.addRow(r) }
                if it.type != .radio || it.inline { notes.append(contentsOf: it.notes) }
            }
            stack.addArrangedSubview(card)
            var foots: [String] = []
            if !g.foot.isEmpty { foots.append(g.foot) }
            foots.append(contentsOf: notes)
            if foots.isEmpty {
                spaceAfterLast(20)
            } else {
                spaceAfterLast(8)
                for (i, f) in foots.enumerated() {
                    stack.addArrangedSubview(SettingsText.note(SettingsRegistry.resolve(f)))
                    spaceAfterLast(i == foots.count - 1 ? 20 : 6)
                }
            }
        }
    }

    private func buildRadioPage(_ it: SItem) {
        let card = SettingsCard(glass: st.glass)
        for r in radioRows(it) { card.addRow(r) }
        stack.addArrangedSubview(card)
        spaceAfterLast(10)
        for n in it.notes {
            stack.addArrangedSubview(SettingsText.note(n))
            spaceAfterLast(6)
        }
    }

    func spaceAfterLast(_ s: CGFloat) {
        if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(s, after: last) }
    }

    func chevron() -> UIImageView {
        let c = UIImageView(image: UIImage(systemName: "chevron.right"))
        c.tintColor = PanelPalette.chevron; c.contentMode = .scaleAspectFit
        return c
    }

    // MARK: - 一项 → 若干行

    private func rows(for it: SItem) -> [UIView] {
        var out: [UIView]
        switch it.type {
        case .toggle: out = [toggleRow(it)]
        case .seg: out = [segRow(it)]
        case .link: out = [linkRow(it)]
        case .slider: out = [sliderRow(it)]
        case .info: out = [SettingsRowView(title: it.title, sub: SettingsRegistry.resolve(SettingsRegistry.subtitle(it)))]
        case .radio:
            if it.inline { out = radioRows(it) } else { out = [radioEntryRow(it)] }
        }
        if it.status == .soon { for v in out { markSoon(v) } }
        return out
    }

    private func toggleRow(_ it: SItem) -> UIView {
        let sw = GlassSwitch(on: SettingsStore.bool(it.id))
        sw.glass = st.glass
        sw.widthAnchor.constraint(equalToConstant: 50).isActive = true
        sw.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let id = it.id, recfg = it.reconfigure
        sw.onChange = { [weak self] v in
            SettingsStore.set(id, v ? "1" : "0")
            self?.ctx.changed(recfg)
            if id == "glass" { DispatchQueue.main.async { self?.ctx.refreshAll() } }     // 玻璃样式变了，所有页面重画
        }
        return SettingsRowView(title: it.title, sub: SettingsRegistry.resolve(SettingsRegistry.subtitle(it)), accessory: sw, interactiveAccessory: true)
    }

    private func segRow(_ it: SItem) -> UIView {
        let seg = GlassSegmented(items: it.options.map { $0.title }, selected: SettingsRegistry.selectedIndex(it))
        seg.glass = st.glass
        seg.heightAnchor.constraint(equalToConstant: 38).isActive = true
        let id = it.id, recfg = it.reconfigure, opts = it.options
        seg.onChange = { [weak self, weak seg] i in
            guard i >= 0 && i < opts.count else { return }
            if id == "ratio" && SettingsStore.bool(SettingsStore.bool("dualOn") ? "full" : "sFull") {       // 片门全开时画幅固定 4:3：不改，选中态退回去
                if let idx = opts.firstIndex(where: { $0.v == SettingsStore.get("ratio") }) { seg?.select(idx) }
                self?.showToast("「片门全开」开着时画幅固定为 4:3，关掉后才能改")
                return
            }
            SettingsStore.set(id, opts[i].v)
            self?.ctx.changed(recfg)
        }
        return SettingsControlRow(title: it.title, sub: SettingsRegistry.resolve(SettingsRegistry.subtitle(it)), control: seg)
    }

    private func sliderRow(_ it: SItem) -> UIView {
        let s = GlassSlider(frame: .zero)
        s.minValue = Double(it.min); s.maxValue = Double(it.max)
        s.set(Double(SettingsStore.int(it.id)))
        s.glass = st.glass
        s.heightAnchor.constraint(equalToConstant: 34).isActive = true
        s.isUserInteractionEnabled = it.status == .live
        let id = it.id
        let row = SettingsControlRow(title: it.title, sub: SettingsRegistry.resolve(SettingsRegistry.subtitle(it)),
                                     value: SettingsStore.get(it.id) + "%", control: s)
        s.onChange = { [weak row] v in
            let text = String(Int(v.rounded()))
            SettingsStore.set(id,text); row?.reading?.text = text + "%"
            (row?.window as? CameraWindow)?.scheduleScale()
        }
        return row
    }

    private func linkRow(_ it: SItem) -> UIView {
        let row = SettingsRowView(title: it.title, sub: SettingsRegistry.subtitle(it), value: SettingsRegistry.rowValue(it), accessory: chevron())
        let dest = it.dest, live = it.status == .live
        row.onTap = { [weak self] in
            guard let self = self else { return }
            if live && dest == "order" {
                let v = DualPresetOrderViewController(); v.modalPresentationStyle = .pageSheet
                self.present(v, animated: true)
            } else if live && dest.hasPrefix("col:") {
                self.ctx.push(.collection(String(dest.dropFirst(4))))   // 点进某个集合页（例如 波浪动画）
            } else if live && SettingsPageViewController.m3Dests.contains(dest) {
                self.ctx.push(.page(dest))                      // 日志 / 摄像头检测 / 版本 / 关于 / 赞赏
            } else {
                self.showToast(SettingsRegistry.soonToast)
            }
        }
        return row
    }

    /// 单选列表：点一个选项就选中它（右侧对勾）
    private func radioRows(_ it: SItem) -> [UIView] {
        var out: [UIView] = []
        var checks: [(String, UIImageView)] = []
        let current = SettingsStore.get(it.id)
        let id = it.id, recfg = it.reconfigure
        for o in it.options {
            let check = UIImageView(image: UIImage(systemName: "checkmark"))
            check.tintColor = dualYellow; check.contentMode = .scaleAspectFit
            check.isHidden = o.v != current || o.soon
            checks.append((o.v, check))
            let row = SettingsRowView(title: o.title, sub: o.sub, accessory: check)
            let v = o.v, soon = o.soon
            row.onTap = { [weak self] in
                if soon { self?.showToast(SettingsRegistry.soonToast); return }
                SettingsStore.set(id, v)
                for (cv, ci) in checks { ci.isHidden = cv != v }
                self?.ctx.changed(recfg)
                if id == "glassStyle" || id == "panelTheme" { DispatchQueue.main.async { self?.ctx.refreshAll() } }     // 玻璃样式 / 面板样式换了，设置页自己也重画
            }
            if o.soon { markSoon(row) }
            out.append(row)
        }
        return out
    }

    /// 非内联的单选：主页 / 集合页上只有一行（右侧显示当前值），点开进选项页
    private func radioEntryRow(_ it: SItem) -> UIView {
        let row = SettingsRowView(title: it.title, value: SettingsRegistry.rowValue(it), accessory: chevron())
        let id = it.id
        row.onTap = { [weak self] in self?.ctx.push(.radio(id)) }
        return row
    }

    // MARK: - soon（灰色）与提示

    func markSoon(_ v: UIView) {
        v.alpha = 0.4
        let cover = UIControl()
        cover.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(cover)
        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: v.topAnchor), cover.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            cover.leadingAnchor.constraint(equalTo: v.leadingAnchor), cover.trailingAnchor.constraint(equalTo: v.trailingAnchor)])
        cover.addTarget(self, action: #selector(soonTapped), for: .touchUpInside)
    }

    @objc private func soonTapped() { showToast(SettingsRegistry.soonToast) }

    func showToast(_ s: String) {
        toastGen += 1
        let gen = toastGen
        toast.show(s)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self = self, self.toastGen == gen else { return }
            self.toast.hide()
        }
    }
}
