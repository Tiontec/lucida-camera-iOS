import UIKit
import AVFoundation
import CoreMedia

// 设置里的五个独立页面（设置页的 dest）：故障报错日志 / 摄像头检测 / 版本更新 / 关于澄影 / 赞赏。
// 都画在设置页的滚动区里（SettingsPageViewController.stack），颜色走 PanelPalette，文案来自 ContentData。

extension SettingsPageViewController {
    static let m3Dests: Set<String> = ["log", "cams", "version", "about", "donate"]

    func m3Title(_ dest: String) -> String {
        switch dest {
        case "log": return "故障报错日志"
        case "cams": return "摄像头检测"
        case "version": return "版本更新"
        case "about": return "关于澄影"
        case "donate": return "赞赏"
        default: return "设置"
        }
    }

    func buildM3(_ dest: String) {
        switch dest {
        case "log": buildLog()
        case "cams": buildCams()
        case "version": buildVersion()
        case "about": buildAbout()
        case "donate": buildDonate()
        default: break
        }
    }

    private func m3Card() -> SettingsCard { SettingsCard(glass: st.glass) }

    /// 可点的行（SettingsRowView 的 onTap 要单独设置，这里合成一步）
    private func tapRow(_ title: String, sub: String = "", accessory: UIView? = nil, _ action: @escaping () -> Void) -> SettingsRowView {
        let r = SettingsRowView(title: title, sub: sub, accessory: accessory)
        r.onTap = action
        return r
    }

    private func m3Add(_ v: UIView, after s: CGFloat = 18) {
        stack.addArrangedSubview(v)
        spaceAfterLast(s)
    }

    // MARK: - 故障报错日志

    private static let logDF: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss"; return f
    }()

    // MARK: - 故障报错日志（2.9.0）：搜索、标签筛选、按天分组、高亮、概览、复制结果

    private static let logDayDF: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "M月d日 EEE"; f.locale = Locale(identifier: "zh_CN"); return f
    }()

    func buildLog() {
        if logObserver == nil {
            logObserver = NotificationCenter.default.addObserver(forName: AppLog.didChange, object: nil, queue: .main) { [weak self] _ in
                guard let self = self, case .page(let d) = self.kind, d == "log" else { return }
                self.scheduleLogRefresh()
            }
        }
        let all = AppLog.entries(.all)                                  // 旧 → 新
        let terms = logQuery.lowercased().split(separator: " ").map { String($0) }
        let errs = all.filter { $0.level == .error }.count
        let warns = all.filter { $0.level == .warn }.count
        let infos = all.count - errs - warns
        let shownAll = all.reversed().filter { logMatches($0, terms) }   // 新 → 旧（全部匹配的）
        let shown = Array(shownAll.prefix(200))
        logMore = nil

        // 1 记录开关
        let sw = GlassSwitch(on: AppLog.enabled)
        sw.glass = st.glass
        sw.widthAnchor.constraint(equalToConstant: 50).isActive = true
        sw.heightAnchor.constraint(equalToConstant: 28).isActive = true
        sw.onChange = { v in AppLog.enabled = v }
        let c1 = m3Card()
        c1.addRow(SettingsRowView(title: "记录日志", sub: "关闭后不再记录新的日志；已经记下的保留", accessory: sw, interactiveAccessory: true))
        m3Add(c1)

        // 2 搜索：输入框 + 搜索 + 清除
        let field = UITextField()
        logField = field
        field.text = logQuery
        field.placeholder = "搜索：时间、标签、内容、错误…（多个词用空格）"
        field.font = .systemFont(ofSize: 15)
        field.textColor = PanelPalette.text
        field.tintColor = dualYellow
        field.clearButtonMode = .whileEditing
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        field.addAction(UIAction { [weak self] _ in
            self?.logQuery = (field.text ?? "").trimmingCharacters(in: .whitespaces)
            field.resignFirstResponder(); self?.rebuild()
        }, for: .editingDidEndOnExit)
        let go = UIButton(type: .system)
        go.setTitle("搜索", for: .normal)
        go.setTitleColor(dualYellow, for: .normal)
        go.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        go.addAction(UIAction { [weak self] _ in
            self?.logQuery = (field.text ?? "").trimmingCharacters(in: .whitespaces)
            field.resignFirstResponder(); self?.rebuild()
        }, for: .touchUpInside)
        let clr = UIButton(type: .system)
        clr.setTitle("清除", for: .normal)
        clr.setTitleColor(PanelPalette.sub, for: .normal)
        clr.titleLabel?.font = .systemFont(ofSize: 14)
        clr.addAction(UIAction { [weak self] _ in self?.logQuery = ""; self?.rebuild() }, for: .touchUpInside)
        let srow = UIStackView(arrangedSubviews: [field, go, clr])
        srow.axis = .horizontal; srow.spacing = 10; srow.alignment = .center
        let sbox = UIView()
        srow.translatesAutoresizingMaskIntoConstraints = false
        sbox.addSubview(srow)
        NSLayoutConstraint.activate([
            srow.topAnchor.constraint(equalTo: sbox.topAnchor, constant: 8), srow.bottomAnchor.constraint(equalTo: sbox.bottomAnchor, constant: -8),
            srow.leadingAnchor.constraint(equalTo: sbox.leadingAnchor, constant: 16), srow.trailingAnchor.constraint(equalTo: sbox.trailingAnchor, constant: -12)])
        let c2 = m3Card()
        c2.addRow(sbox)
        m3Add(c2, after: 6)

        // 3 概览
        let c3 = m3Card()
        c3.addRow(SettingsRowView(title: "共 \(all.count) 条记录", sub: "错误 \(errs) · 警告 \(warns) · 信息 \(infos)", value: "显示 \(shownAll.count) 条"))
        m3Add(c3, after: 14)

        // 4 标签：点一下只看这个标签，再点取消
        var tagCount: [String: Int] = [:]
        for e in all { tagCount[e.tag, default: 0] += 1 }
        let topTags = tagCount.sorted { $0.value > $1.value }.prefix(12)
        if !topTags.isEmpty {
            m3Add(SettingsText.subhead("标签（点一下只看这个标签）"), after: 6)
            let strip = UIStackView()
            strip.axis = .horizontal; strip.spacing = 8
            for (tag, n) in topTags {
                let on = (logTag == tag)
                let b = UIButton(type: .system)
                b.setTitle("\(tag)  \(n)", for: .normal)
                b.setTitleColor(on ? .black : PanelPalette.text, for: .normal)
                b.backgroundColor = on ? dualYellow : PanelPalette.hover
                b.layer.cornerRadius = 14; b.layer.cornerCurve = .continuous
                b.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
                b.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
                b.addAction(UIAction { [weak self] _ in
                    self?.logTag = (self?.logTag == tag) ? nil : tag
                    self?.rebuild()
                }, for: .touchUpInside)
                strip.addArrangedSubview(b)
            }
            let sc = UIScrollView()
            sc.showsHorizontalScrollIndicator = false
            strip.translatesAutoresizingMaskIntoConstraints = false
            sc.addSubview(strip)
            NSLayoutConstraint.activate([
                strip.leadingAnchor.constraint(equalTo: sc.contentLayoutGuide.leadingAnchor, constant: 16),
                strip.trailingAnchor.constraint(equalTo: sc.contentLayoutGuide.trailingAnchor, constant: -16),
                strip.topAnchor.constraint(equalTo: sc.contentLayoutGuide.topAnchor),
                strip.bottomAnchor.constraint(equalTo: sc.contentLayoutGuide.bottomAnchor),
                strip.heightAnchor.constraint(equalTo: sc.frameLayoutGuide.heightAnchor)])
            sc.heightAnchor.constraint(equalToConstant: 40).isActive = true
            m3Add(sc, after: 14)
        }

        // 5 级别
        let seg = GlassSegmented(items: ["全部", "警告及以上", "错误"], selected: logFilter)
        seg.glass = st.glass
        seg.heightAnchor.constraint(equalToConstant: 38).isActive = true
        seg.onChange = { [weak self] i in DispatchQueue.main.async { self?.logFilter = i; self?.rebuild() } }
        let c5 = m3Card()
        c5.addRow(SettingsControlRow(title: "级别", sub: "", control: seg))
        m3Add(c5, after: 14)

        // 6 列表：按天分组，新的在上；没有结果时给提示
        if shown.isEmpty {
            let msg = terms.isEmpty ? "还没有记录。出现问题时会自动记在这里。"
                                    : "没有找到包含「\(logQuery)」的记录。\n试试换个词，或者清掉标签 / 级别的筛选。"
            m3Add(SettingsText.note(msg), after: 18)
        } else {
            var days: [(String, [LogEntry])] = []
            for e in shown {
                let day = SettingsPageViewController.logDayDF.string(from: Date(timeIntervalSince1970: e.time))
                if let last = days.last, last.0 == day { days[days.count - 1].1.append(e) } else { days.append((day, [e])) }
            }
            // Append only as the viewport approaches the end. Preserve day headings,
            // the existing glass cards and the complete copy/export result.
            var dayIndex = 0, rowIndex = 0
            var at = stack.arrangedSubviews.count
            var card:SettingsCard?
            logMore = { [weak self] in
                guard let self = self else { return }
                for _ in 0..<18 {
                    guard dayIndex < days.count else { break }
                    let (day,list) = days[dayIndex]
                    if rowIndex == 0 {
                        let label = SettingsText.subhead("\(day) · \(list.count) 条")
                        self.stack.insertArrangedSubview(label,at:at); at += 1
                        self.stack.setCustomSpacing(6,after:label)
                        let next = self.m3Card()
                        self.stack.insertArrangedSubview(next,at:at); at += 1
                        self.stack.setCustomSpacing(14,after:next)
                        card = next
                    }
                    card?.addRow(self.logRow(list[rowIndex],terms:terms))
                    rowIndex += 1
                    if rowIndex == list.count { dayIndex += 1; rowIndex = 0 }
                }
                if dayIndex >= days.count { self.logMore = nil }
            }
            logMore?()
            if shownAll.count > shown.count {
                m3Add(SettingsText.note("共 \(shownAll.count) 条匹配，这里只显示最近 \(shown.count) 条；导出可以看全部。"),after:14)
            }
        }

        // 7 操作
        let c7 = m3Card()
        c7.addRow(tapRow("复制当前结果", sub: "把现在筛选出来的记录复制到剪贴板（纯文本）", accessory: chevron()) { [weak self] in
            let text = shownAll.map { self?.logLine($0) ?? "" }.joined(separator: "\n")
            UIPasteboard.general.string = text
            self?.showToast("已复制 \(shownAll.count) 条")
        })
        c7.addRow(tapRow("导出全部日志", sub: "导出为文本，可以发给开发者排查问题", accessory: chevron()) { [weak self] in
            self?.exportLog()
        })
        let clear = SettingsRowView(title: "清空日志", sub: "只清空记录，不影响设置", accessory: nil)
        clear.titleColor = PanelPalette.danger
        clear.restyle()
        clear.onTap = { [weak self] in self?.confirmClearLog() }
        c7.addRow(clear)
        m3Add(c7, after: 18)
    }

    /// 这一条记录是否符合当前的搜索词、标签、级别（多个词都要命中）
    private func logMatches(_ e: LogEntry, _ terms: [String]) -> Bool {
        if logFilter == 1 && e.level == .info { return false }
        if logFilter == 2 && e.level != .error { return false }
        if let tg = logTag, e.tag != tg { return false }
        if terms.isEmpty { return true }
        let when = SettingsPageViewController.logDF.string(from: Date(timeIntervalSince1970: e.time))
        let hay = (when + " " + e.tag + " " + e.msg + " " + e.level.title + (e.prev ? " 上次运行 启动" : "")).lowercased()
        return terms.allSatisfy { hay.contains($0) }
    }

    /// 复制 / 导出用的一行文字
    private func logLine(_ e: LogEntry) -> String {
        let when = SettingsPageViewController.logDF.string(from: Date(timeIntervalSince1970: e.time))
        return "\(when) \(e.level.title) \(e.tag)：\(e.msg)"
    }

    /// 把搜索词在文字里标成黄色底
    private func highlight(_ text: String, _ terms: [String]) -> NSAttributedString {
        let s = NSMutableAttributedString(string: text)
        let ns = text.lowercased() as NSString
        for t in terms where !t.isEmpty {
            var loc = 0
            while loc < ns.length {
                let r = ns.range(of: t, options: [], range: NSRange(location: loc, length: ns.length - loc))
                if r.location == NSNotFound { break }
                s.addAttribute(.backgroundColor, value: dualYellow.withAlphaComponent(0.38), range: r)
                loc = r.location + max(1, r.length)
            }
        }
        return s
    }

    private func logRow(_ e: LogEntry, terms: [String]) -> UIView {
        let key = "\(e.time)|\(e.tag)|\(e.msg.prefix(40))"
        let expanded = expandedLogKeys.contains(key)
        let levelColor: UIColor = {
            switch e.level {
            case .error: return PanelPalette.danger
            case .warn: return dualYellow
            case .info: return PanelPalette.sub
            }
        }()
        let levelL = UILabel()
        levelL.text = e.level.title
        levelL.textColor = levelColor
        levelL.font = .systemFont(ofSize: 12.5, weight: .semibold)
        let when = SettingsPageViewController.logDF.string(from: Date(timeIntervalSince1970: e.time))
        let title = when + "  " + e.tag + (e.prev ? "  · 上次运行" : "")
        let shownMsg = expanded ? e.msg : SettingsPageViewController.collapse(e.msg)
        let row = SettingsRowView(title: title, sub: shownMsg, accessory: levelL)
        row.titleL.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        if !terms.isEmpty {
            row.titleL.attributedText = highlight(title, terms)
            row.subL.attributedText = highlight(shownMsg, terms)
        }
        row.accessibilityValue = e.msg                       // 长按复制时取完整内容
        row.onTap = { [weak self, weak row] in
            guard let self = self, let row = row else { return }
            if self.expandedLogKeys.contains(key) { self.expandedLogKeys.remove(key) } else { self.expandedLogKeys.insert(key) }
            let text = self.expandedLogKeys.contains(key) ? e.msg : SettingsPageViewController.collapse(e.msg)
            if terms.isEmpty { row.subL.text = text } else { row.subL.attributedText = self.highlight(text,terms) }
        }
        row.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(logLongPress(_:))))
        return row
    }

    /// 折叠显示：最多两行、约 120 字
    static func collapse(_ s: String) -> String {
        let firstTwo = s.split(separator: "\n", omittingEmptySubsequences: false).prefix(2).joined(separator: "\n")
        if firstTwo.count > 120 || s.split(separator: "\n").count > 2 {
            return String(firstTwo.prefix(120)) + "…（点一下展开）"
        }
        return s
    }

    @objc func logLongPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let v = g.view as? SettingsRowView, let text = v.accessibilityValue else { return }
        UIPasteboard.general.string = v.titleL.text.map { $0 + "\n" + text } ?? text
        showToast("已复制这一条")
    }

    private func exportLog() {
        guard let url = AppLog.exportFile(.all) else { showToast("导出失败"); return }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = view
        present(vc, animated: true)
    }

    private func confirmClearLog() {
        let a = UIAlertController(title: "清空日志？", message: "已经记下的日志会全部删除，不能恢复。", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "取消", style: .cancel))
        a.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in
            AppLog.clear()
            self?.expandedLogKeys.removeAll()
            self?.rebuild()
        })
        present(a, animated: true)
    }

    // MARK: - 摄像头检测（只查询，不碰相机会话）

    func camsReport() -> [(name: String, sub: String)] {
        let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera,
                                                   .builtInDualCamera, .builtInDualWideCamera, .builtInTripleCamera]
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
        return devices.map { d -> (name: String, sub: String) in
            let pos: String
            switch d.position {
            case .back: pos = "后置"
            case .front: pos = "前置"
            default: pos = "未知位置"
            }
            var maxW = 0, maxH = 0, maxFps = 0.0
            for f in d.formats {
                let dim = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
                if Int(dim.width) * Int(dim.height) > maxW * maxH { maxW = Int(dim.width); maxH = Int(dim.height) }
                for r in f.videoSupportedFrameRateRanges { maxFps = max(maxFps, r.maxFrameRate) }
            }
            var lines: [String] = []
            lines.append("位置：\(pos) · 类型：\(typeName(d.deviceType))")
            lines.append("最大分辨率：\(maxW)×\(maxH) · 最高帧率：\(Int(maxFps)) fps")
            lines.append(String(format: "当前视场角：%.1f°", d.activeFormat.videoFieldOfView))
            if !d.constituentDevices.isEmpty {
                lines.append("组成镜头：" + d.constituentDevices.map { $0.localizedName }.joined(separator: " + "))
            }
            lines.append("ID：" + String(d.uniqueID.prefix(12)) + "…")
            return (name: d.localizedName, sub: lines.joined(separator: "\n"))
        }
    }

    private func typeName(_ t: AVCaptureDevice.DeviceType) -> String {
        switch t {
        case .builtInWideAngleCamera: return "广角"
        case .builtInUltraWideCamera: return "超广角"
        case .builtInTelephotoCamera: return "长焦"
        case .builtInDualCamera: return "双摄（虚拟）"
        case .builtInDualWideCamera: return "双广角（虚拟）"
        case .builtInTripleCamera: return "三摄（虚拟）"
        default: return "其它"
        }
    }

    func buildCams() {
        let items = camsReport()
        let multi = AVCaptureMultiCamSession.isMultiCamSupported
        let c0 = m3Card()
        c0.addRow(SettingsRowView(title: "摄像头数量", value: "\(items.count) 个"))
        c0.addRow(SettingsRowView(title: "多摄同时工作", sub: "系统是否允许前后摄像头同时开启（双摄功能需要）", value: multi ? "支持" : "不支持"))
        m3Add(c0, after: 18)

        if items.isEmpty {
            m3Add(SettingsText.note("没有查到摄像头。"), after: 18)
        } else {
            m3Add(SettingsText.subhead("每颗摄像头"), after: 6)
            let c1 = m3Card()
            for it in items { c1.addRow(SettingsRowView(title: it.name, sub: it.sub)) }
            m3Add(c1, after: 18)
        }

        let c2 = m3Card()
        c2.addRow(tapRow("复制检测结果", sub: "纯文本，方便粘贴发给我们排查", accessory: chevron()) { [weak self] in
            guard let self = self else { return }
            let body = self.camsReport().map { "【\($0.name)】\n\($0.sub)" }.joined(separator: "\n\n")
            let head = "澄影 \(AppInfo.version)（build \(AppInfo.build)）· 多摄同时：\(multi ? "支持" : "不支持")\n\n"
            UIPasteboard.general.string = head + body
            self.showToast("已复制检测结果")
        })
        m3Add(c2, after: 18)
    }

    // MARK: - 版本更新

    func buildVersion() {
        let c0 = m3Card()
        c0.addRow(SettingsRowView(title: "当前版本", value: "\(AppInfo.version)（build \(AppInfo.build)）"))
        c0.addRow(tapRow("检查更新", sub: "查看最新正式版说明，下载未签名 IPA", accessory: chevron()) { [weak self] in
            self?.checkCameraVersion()
        })
        let mirror = CameraRelease.validURL(CameraRelease.mirror)?.host ?? "未配置"
        c0.addRow(tapRow("国内更新源", sub: mirror, accessory: chevron()) { [weak self] in
            self?.editUpdateSource()
        })
        m3Add(c0, after: 22)

        let entries = ContentData.updates
        let installed = entries.first { $0.version == AppInfo.version }
        let online = checkedRelease
        func releaseText(_ release: CameraRelease) -> String {
            let plain = (release.body ?? "").components(separatedBy:.newlines).map {
                $0.trimmingCharacters(in:CharacterSet(charactersIn:"# ")).replacingOccurrences(of:"**",with:"")
            }.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
            return plain.isEmpty ? "此版本未填写更新说明。" : plain
        }
        if let result = online, result.newer {
            let latest = m3Card()
            latest.addRow(versionDisclosure(key:"online", title:"发现新版本  v" + result.release.version,
                summary:"查看这次更新的内容", text:releaseText(result.release)))
            let go = tapRow("立即更新",sub:"下载并校验未签名 IPA，保存后需自行签名",accessory:chevron()) { [weak self] in
                self?.downloadRelease(result.release,result.endpoint)
            }
            latest.addRow(go)
            latest.addRow(tapRow("稍后更新") { [weak self] in
                self?.checkedRelease = nil
                self?.rebuild()
            })
            m3Add(latest)
        } else if let result = online {
            let status = result.release.version == AppInfo.version ? "已是最新版本" :
                "更新源当前提供 v" + result.release.version + "，已安装的版本更高。"
            m3Add(SettingsText.note(status),after:10)
        }
        let current = m3Card()
        let local = installed.map { versionBody($0) } ?? "暂无本版更新说明。"
        let description: String
        if let release = online?.release, release.version == AppInfo.version,
           !(release.body ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            description = releaseText(release)
        } else { description = local }
        current.addRow(versionDisclosure(key:"installed",title:"当前版本  v" + AppInfo.version,
            summary:installed?.date ?? "",text:description))
        m3Add(current)
        let history = entries.enumerated().filter { $0.element.version != AppInfo.version }
        m3Add(SettingsText.subhead("历史版本 · \(history.count) 条记录"),after:6)
        m3Add(SettingsText.note("点版本或箭头展开，再点一次收起。可以同时展开多个版本对照。"),after:10)
        func addEntries(_ records: ArraySlice<(offset:Int, element:UpdateEntry)>) {
            guard !records.isEmpty else { return }
            let card = m3Card()
            for (index,entry) in records {
                let topics = entry.items.map(\.title).filter { !$0.isEmpty }.prefix(3).joined(separator:" · ")
                card.addRow(versionDisclosure(key:"history-\(index)",title:"v\(entry.version)　\(entry.date)",
                    summary:topics,text:versionBody(entry)))
            }
            m3Add(card)
        }
        addEntries(history.prefix(18))
        let earlier = history.dropFirst(18)
        if !earlier.isEmpty {
            let arrow = chevron()
            arrow.transform = versionOldExpanded ? CGAffineTransform(rotationAngle:.pi/2) : .identity
            let group = m3Card()
            group.addRow(tapRow("更早版本 · \(earlier.count) 条",accessory:arrow) { [weak self] in
                self?.versionOldExpanded.toggle()
                self?.rebuild()
            })
            m3Add(group)
            if versionOldExpanded { addEntries(earlier) }
        }
    }

    private func versionBody(_ entry:UpdateEntry) -> String {
        entry.items.map { [$0.title,$0.body].filter { !$0.isEmpty }.joined(separator:"\n") }
            .joined(separator:"\n\n")
    }

    private func versionDisclosure(key:String, title:String, summary:String, text:String) -> UIView {
        let arrow = chevron()
        let row = SettingsRowView(title:title,sub:summary,accessory:arrow)
        row.isAccessibilityElement = true
        row.accessibilityLabel = title
        row.accessibilityTraits = .button
        let body = UILabel()
        body.textColor = PanelPalette.text
        body.font = UIFontMetrics(forTextStyle:.body).scaledFont(for:.systemFont(ofSize:15))
        body.adjustsFontForContentSizeCategory = true
        body.numberOfLines = 0
        let inner = UIStackView(arrangedSubviews:[body])
        inner.isLayoutMarginsRelativeArrangement = true
        inner.directionalLayoutMargins = NSDirectionalEdgeInsets(top:0,leading:16,bottom:16,trailing:16)
        inner.clipsToBounds = true
        let block = UIStackView(arrangedSubviews:[row,inner])
        block.axis = .vertical
        let expanded = versionExpanded.contains(key)
        if expanded { body.text = text }
        inner.isHidden = !expanded
        arrow.transform = expanded ? CGAffineTransform(rotationAngle:.pi/2) : .identity
        row.accessibilityValue = expanded ? "已展开" : "已收起"
        row.onTap = { [weak self,weak row,weak inner,weak arrow,weak body] in
            guard let self = self,let row = row,let inner = inner,let arrow = arrow else { return }
            let open = !self.versionExpanded.contains(key)
            if open { self.versionExpanded.insert(key); body?.text = text }
            else { self.versionExpanded.remove(key) }
            row.accessibilityValue = open ? "已展开" : "已收起"
            self.view.layoutIfNeeded()
            UIView.animate(withDuration:StudioProfile.current.reduced ? 0 : 0.22,
                delay:0,options:[.beginFromCurrentState,.allowUserInteraction,.curveEaseInOut]) {
                arrow.transform = open ? CGAffineTransform(rotationAngle:.pi/2) : .identity
                inner.isHidden = !open
                self.view.layoutIfNeeded()
            }
        }
        return block
    }

    // MARK: - 关于澄影

    private func centeredStack(_ views: [UIView], spacing: CGFloat) -> UIStackView {
        let s = UIStackView(arrangedSubviews: views)
        s.axis = .vertical; s.alignment = .center; s.spacing = spacing
        return s
    }

    private func roundImage(_ name: String, size: CGFloat, radius: CGFloat) -> UIImageView {
        let iv = UIImageView(image: UIImage(named: name))
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.layer.cornerRadius = radius; iv.layer.cornerCurve = .continuous
        iv.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([iv.widthAnchor.constraint(equalToConstant: size), iv.heightAnchor.constraint(equalToConstant: size)])
        return iv
    }

    func buildAbout() {
        let title = UILabel()
        title.text = ContentData.aboutTitle
        title.textColor = PanelPalette.text
        title.font = .systemFont(ofSize:30,weight:.bold)
        let ver = UILabel()
        ver.text = ContentData.aboutVerPrefix + AppInfo.version + "  ·  " + AppInfo.build
        ver.textColor = PanelPalette.value
        ver.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium)
        let hero = centeredStack([AboutLens(),title,ver],spacing:6)
        m3Add(hero,after:24)

        func link(_ name:String,_ subtitle:String,_ address:String) -> UIView {
            let row = tapRow(name,sub:subtitle,accessory:chevron()) { [weak self] in
                guard let url = URL(string:address) else { return }
                UIApplication.shared.open(url,options:[:]) { ok in
                    if !ok { self?.panoAlert("无法打开链接",address) }
                }
            }
            row.isAccessibilityElement = true
            row.accessibilityTraits = .link
            row.accessibilityLabel = name + "，" + subtitle
            return row
        }

        let author = m3Card()
        let portrait = roundImage("AboutDev",size:48,radius:24)
        let profile = link(ContentData.devName,ContentData.devSub,"https://github.com/Tiontec")
        let byline = UIStackView(arrangedSubviews:[portrait,profile])
        byline.alignment = .center
        byline.isLayoutMarginsRelativeArrangement = true
        byline.directionalLayoutMargins = NSDirectionalEdgeInsets(top:4,leading:14,bottom:4,trailing:0)
        author.addRow(byline)
        m3Add(author,after:26)
        m3Add(SettingsText.heading("澄影的原创设计"),after:12)
        let icons = ["dial.medium","globe","rectangle.inset.filled.on.rectangle"]
        for (i,section) in ContentData.aboutSections.enumerated() {
            let h = UILabel()
            h.text = section.heading
            h.numberOfLines = 0
            h.font = .preferredFont(forTextStyle:.headline)
            h.textColor = PanelPalette.text
            h.accessibilityTraits = .header
            let label = UIStackView(arrangedSubviews:[h])
            label.alignment = .center
            label.spacing = 9
            if i < icons.count {
                let icon = UIImageView(image:UIImage(systemName:icons[i]))
                icon.tintColor = PanelPalette.isLight ? .systemOrange : dualYellow
                icon.contentMode = .scaleAspectFit
                icon.widthAnchor.constraint(equalToConstant:24).isActive = true
                label.insertArrangedSubview(icon,at:0)
            } else if i == icons.count {
                m3Add(SettingsText.heading("使用澄影"),after:12)
            }
            m3Add(SettingsText.pad(label,left:10,right:10),after:7)
            m3Add(SettingsText.body(section.paragraph),after:20)
        }

        m3Add(SettingsText.heading("支持开源"),after:12)
        let repo = "https://github.com/Tiontec/lucida-camera-iOS"
        let support = m3Card()
        support.addRow(link("澄影 iOS","查看源码、点亮 Star 或提交改进",repo))
        support.addRow(link("澄影 Android","查看安卓工程和正式发行版","https://github.com/Tiontec/lucida-android-phone"))
        support.addRow(link("报告问题","请先去掉原片、位置和个人信息",repo + "/issues"))
        support.addRow(tapRow("赞赏开发者", accessory:chevron()) { [weak self] in self?.ctx.push(.page("donate")) })
        m3Add(support)
        m3Add(SettingsText.heading("开源声明"),after:10)
        m3Add(SettingsText.body("感谢下列项目提供的代码与研究成果。点击查看作者及 MIT 许可全文。澄影自身代码的使用条件请以各仓库声明为准。"),after:12)
        let credits = m3Card()
        for (name,description,file) in [
            ("Shalielie","苹果摄影风格 · nathanatgit","Shalielie-MIT"),
            ("DistortionWaves","波浪动效 · Jakub Antalik","DistortionWaves-MIT"),
            ("MI-GAN","图像修复 · Picsart AI Research","MI-GAN-MIT")
        ] {
            credits.addRow(tapRow(name,sub:description,accessory:chevron()) { [weak self] in
                guard let self = self else { return }
                guard let url = Bundle.main.url(forResource:file,withExtension:"txt"),
                      let full = try? String(contentsOf:url,encoding:.utf8) else {
                    self.panoAlert("无法读取许可", "可在项目的 LICENSES 目录中查看。")
                    return
                }
                let sheet = ReadingSheet()
                sheet.heading = name
                sheet.lines = full.components(separatedBy:"\n\n")
                self.present(sheet,animated:true)
            })
        }
        m3Add(credits)
    }

    // MARK: - 赞赏

    func buildDonate() {
        let hero = UILabel(); hero.text = ContentData.donateHeroTitle
        hero.textColor = PanelPalette.text; hero.font = .systemFont(ofSize: 24, weight: .bold); hero.textAlignment = .center
        let sub = UILabel(); sub.text = ContentData.donateHeroSub
        sub.textColor = PanelPalette.sub; sub.font = .systemFont(ofSize: 14); sub.textAlignment = .center
        let en = UILabel(); en.text = ContentData.donateEn
        en.textColor = dualYellow; en.font = .systemFont(ofSize: 11, weight: .semibold); en.textAlignment = .center
        let head = centeredStack([en, hero, sub], spacing: 6)
        m3Add(head, after: 20)

        let lead = UILabel(); lead.text = ContentData.donateModalTitle + "\n" + ContentData.donateLead
        lead.textColor = PanelPalette.text; lead.font = .systemFont(ofSize: 15); lead.numberOfLines = 0; lead.textAlignment = .center
        m3Add(SettingsText.pad(lead, left: 16, right: 16), after: 10)

        let quote = UILabel(); quote.text = ContentData.donateQuote
        quote.textColor = PanelPalette.sub; quote.font = .systemFont(ofSize: 13); quote.numberOfLines = 0; quote.textAlignment = .center
        m3Add(SettingsText.pad(quote, left: 16, right: 16), after: 18)

        let qr = roundImage("DonateQR", size: 260, radius: 18)
        qr.isUserInteractionEnabled = true
        qr.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(qrLongPress(_:))))
        let qrBox = UIView(); qrBox.addSubview(qr)
        qr.centerXAnchor.constraint(equalTo: qrBox.centerXAnchor).isActive = true
        qr.topAnchor.constraint(equalTo: qrBox.topAnchor).isActive = true
        qr.bottomAnchor.constraint(equalTo: qrBox.bottomAnchor).isActive = true
        m3Add(qrBox, after: 10)

        let scan = UILabel(); scan.text = ContentData.donateScan
        scan.textColor = PanelPalette.note; scan.font = .systemFont(ofSize: 12.5); scan.textAlignment = .center
        m3Add(scan, after: 14)

        let chips = UIStackView(arrangedSubviews: ContentData.donateChips.map { chip($0) })
        chips.axis = .horizontal; chips.spacing = 8; chips.distribution = .fillEqually
        m3Add(SettingsText.pad(chips, left: 16, right: 16), after: 20)

        let c = m3Card()
        c.addRow(tapRow(ContentData.donateSave, sub: "长按上面的二维码也可以保存", accessory: chevron()) { [weak self] in
            self?.saveQR()
        })
        m3Add(c, after: 18)

        let foot = UILabel(); foot.text = ContentData.donateFoot
        foot.textColor = PanelPalette.note; foot.font = .systemFont(ofSize: 12); foot.textAlignment = .center
        m3Add(foot, after: 10)
    }

    private func chip(_ text: String) -> UIView {
        let l = UILabel(); l.text = text
        l.textColor = PanelPalette.text; l.font = .systemFont(ofSize: 12.5); l.textAlignment = .center
        l.numberOfLines = 2; l.adjustsFontSizeToFitWidth = true; l.minimumScaleFactor = 0.8
        let box = UIView()
        box.backgroundColor = PanelPalette.hover
        box.layer.cornerRadius = 12; box.layer.cornerCurve = .continuous
        l.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(l)
        NSLayoutConstraint.activate([
            l.topAnchor.constraint(equalTo: box.topAnchor, constant: 9), l.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -9),
            l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 6), l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6)])
        return box
    }

    @objc func qrLongPress(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { saveQR() }
    }

    private func saveQR() {
        guard let img = UIImage(named: "DonateQR") else { showToast("赞赏码找不到"); return }
        UIImageWriteToSavedPhotosAlbum(img, self, #selector(qrSaved(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc func qrSaved(_ image: UIImage, didFinishSavingWithError error: Error?, contextInfo: UnsafeMutableRawPointer?) {
        showToast(error == nil ? "已保存到系统相册" : "保存失败：请在系统设置里允许澄影添加照片")
    }
}
