import UIKit
import UniformTypeIdentifiers

/// 备份与迁移。备份包是标准 ZIP（文件名 UTF-8）：manifest.json、ios/current.json、ios/plans/*.json
/// （方案包，带它用到的 LUT 和皮肤）、luts/名称.cube、panos/名称.sphere（含原片）。
/// luts 和 panos 两个目录与安卓端一致，可以互导。
struct BackupItem {
    enum Kind: Int, CaseIterable { case settings, plan, lut, pano }
    let kind: Kind
    let key: String             // 导出时是本机标识，导入时是包内路径
    let title: String
    var detail = ""
    var thumb: UIImage? = nil
    var id: String { "\(kind.rawValue)|\(key)" }
}

enum LucidaBackup {
    static func localItems() -> [BackupItem] {
        var out = [BackupItem(kind: .settings, key: "current", title: "当前设置")]
        for entry in (try? PlanRuntime.library.all()) ?? [] {
            out.append(BackupItem(kind: .plan, key: entry.file.path, title: entry.plan.name))
        }
        for file in Cinema.files {
            out.append(BackupItem(kind: .lut, key: file, title: LUTStripViewController.display(file)))
        }
        for pano in PanoStore.shared.list() {
            out.append(BackupItem(kind: .pano, key: pano.id, title: pano.name,
                                  detail: pano.hasOrig ? "含原片 \(pano.nShots) 张" : "只有全景图",
                                  thumb: PanoStore.shared.readThumb(pano.id).flatMap { UIImage(data: $0) }))
        }
        return out
    }

    private static func safe(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
        let clean = name.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "未命名" : String(clean.prefix(60))
    }

    /// 库里的 LUT 是浮点原始数据；写成通用 .cube，另一端和电脑都能用
    private static func cube(_ bytes: Data, title: String) throws -> Data {
        guard let n = (2...64).first(where: { $0 * $0 * $0 * 16 == bytes.count }) else {
            throw PanoError.message("LUT「\(title)」数据不完整")
        }
        var text = "TITLE \"\(title.replacingOccurrences(of: "\"", with: ""))\"\nLUT_3D_SIZE \(n)\n"
        bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let values = raw.bindMemory(to: Float.self)
            var i = 0
            while i + 3 < values.count {
                text += "\(values[i]) \(values[i + 1]) \(values[i + 2])\n"
                i += 4
            }
        }
        return Data(text.utf8)
    }

    /// current 是界面线程上取好的「当前设置」方案包
    static func export(_ items: [BackupItem], current: Data?, to url: URL) throws {
        let zip = try ZipFileWriter(url)
        var used = Set<String>()
        func unique(_ folder: String, _ name: String, _ ext: String) -> String {
            var path = "\(folder)/\(safe(name)).\(ext)", n = 2
            while !used.insert(path.lowercased()).inserted { path = "\(folder)/\(safe(name))-\(n).\(ext)"; n += 1 }
            return path
        }
        try zip.add("manifest.json", PanoStore.jsonData(["format": "lucida-backup", "version": 1, "platform": "ios"]))
        let plans = (try? PlanRuntime.library.all()) ?? []
        for item in items {
            switch item.kind {
            case .settings:
                if let data = current { try zip.add("ios/current.json", data) }
            case .plan:
                guard let entry = plans.first(where: { $0.file.path == item.key }) else { continue }
                try zip.add(unique("ios/plans", entry.plan.name, "json"), PlanTools.pack(entry.plan))
            case .lut:
                let bytes = try Data(contentsOf: Cinema.root.appendingPathComponent(item.key))
                try zip.add(unique("luts", item.title, "cube"), cube(bytes, title: item.title))
            case .pano:
                try autoreleasepool { try zip.add(unique("panos", item.title, "sphere"), PanoStore.shared.buildExport(item.key)) }
            }
        }
        try zip.finish()
    }

    static func read(_ url: URL) throws -> (files: [String: Data], items: [BackupItem]) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var files: [String: Data] = [:]
        for (name, bytes) in try PanoStore.readZip(data, limit: 800_000_000) {
            guard files[name] == nil else { throw PanoError.message("备份内有重复路径") }
            files[name] = bytes
        }
        guard let manifest = files["manifest.json"],
              let object = (try? JSONSerialization.jsonObject(with: manifest)) as? [String: Any],
              object["format"] as? String == "lucida-backup" else { throw PanoError.message("这不是澄影备份包") }
        guard object["version"] as? Int == 1 else { throw PanoError.message("不支持此备份版本，请更新澄影") }
        var items: [BackupItem] = []
        for name in files.keys.sorted() {
            let title = ((name as NSString).lastPathComponent as NSString).deletingPathExtension
            if name == "ios/current.json" {
                items.append(BackupItem(kind: .settings, key: name, title: "备份时的设置", detail: "导入后保存为一个方案"))
            } else if name.hasPrefix("ios/plans/") {
                items.append(BackupItem(kind: .plan, key: name, title: title))
            } else if name.hasPrefix("luts/") {
                items.append(BackupItem(kind: .lut, key: name, title: title))
            } else if name.hasPrefix("panos/") {
                items.append(BackupItem(kind: .pano, key: name, title: title))
            }
        }
        guard !items.isEmpty else { throw PanoError.message("没有可导入的项目，跨平台仅支持 LUT 和全景") }
        return (files, items)
    }

    /// 逐项归位；单项失败不影响其他项
    static func restore(_ items: [BackupItem], files: [String: Data]) -> String {
        var plans = 0, luts = 0, panos = 0, skipped = 0
        var failures: [String] = []
        // LUT 先装：方案按内容匹配到已装好的 LUT，不会重复
        let order: [BackupItem.Kind] = [.lut, .pano, .plan, .settings]
        for kind in order {
            for item in items where item.kind == kind {
                guard let data = files[item.key] else { continue }
                do {
                    switch kind {
                    case .lut:
                        let bytes = try FilmCube.parse(data, ext: (item.key as NSString).pathExtension.lowercased()).bytes
                        let exists = Cinema.files.contains {
                            (try? Data(contentsOf: Cinema.root.appendingPathComponent($0))) == bytes
                        }
                        if exists { skipped += 1; continue }
                        try FileManager.default.createDirectory(at: Cinema.root, withIntermediateDirectories: true)
                        let file = String(item.title.prefix(30)) + "-" + String(UUID().uuidString.prefix(6)) + ".lut"
                        try bytes.write(to: Cinema.root.appendingPathComponent(file), options: .atomic)
                        luts += 1
                    case .pano:
                        let parsed = try PanoStore.shared.parse(fileName: (item.key as NSString).lastPathComponent,
                                                                data: data, stretch: false)
                        if PanoStore.shared.list().contains(where: { $0.name == parsed.name && $0.created == parsed.created }) {
                            skipped += 1; continue
                        }
                        _ = try PanoStore.shared.add(parsed)
                        panos += 1
                    case .plan, .settings:
                        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
                        defer { try? FileManager.default.removeItem(at: tmp) }
                        try data.write(to: tmp)
                        let package = try PlanTools.read(tmp)
                        try package.install()
                        var plan = package.plan
                        if try PlanRuntime.library.all().contains(where: { $0.plan == plan }) { skipped += 1; continue }
                        plan.name = try PlanRuntime.library.importedName(plan.name)
                        try PlanRuntime.library.save(plan)
                        plans += 1
                    }
                } catch {
                    failures.append("\(item.title)：\(error.localizedDescription)")
                }
            }
        }
        var report = "已导入 \(plans) 个方案、\(luts) 个 LUT、\(panos) 份全景"
        if skipped > 0 { report += "，跳过 \(skipped) 个已有项目" }
        if !failures.isEmpty { report += "\n失败：\n" + failures.joined(separator: "\n") }
        return report
    }
}

/// 边读边写的 ZIP（只用「存储」，UTF-8 文件名），全景很大时不用整包放进内存
final class ZipFileWriter {
    private let handle: FileHandle
    private var directory = Data()
    private var offset: UInt64 = 0
    private var count: UInt16 = 0

    init(_ url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }

    private static func le(_ value: UInt32, _ bytes: Int, _ data: inout Data) {
        for i in 0..<bytes { data.append(UInt8((value >> UInt32(8 * i)) & 255)) }
    }

    func add(_ name: String, _ body: Data) throws {
        guard offset + UInt64(body.count) < UInt64(UInt32.max), count < UInt16.max else {
            throw PanoError.message("备份超过 4 GB，请少选几份全景分批导出")
        }
        let title = Data(name.utf8), crc = PanoStore.crc32Of(body), size = UInt32(body.count)
        // 两种文件头共有的部分：版本、UTF-8 标志、存储方式、时间、日期、校验和、大小、名字长度
        var shared = Data()
        for (value, width) in [(20, 2), (0x0800, 2), (0, 2), (0, 2), (0x21, 2)] as [(UInt32, Int)] {
            ZipFileWriter.le(value, width, &shared)
        }
        ZipFileWriter.le(crc, 4, &shared); ZipFileWriter.le(size, 4, &shared); ZipFileWriter.le(size, 4, &shared)
        ZipFileWriter.le(UInt32(title.count), 2, &shared); ZipFileWriter.le(0, 2, &shared)
        var local = Data()
        ZipFileWriter.le(0x04034b50, 4, &local); local.append(shared); local.append(title)
        ZipFileWriter.le(0x02014b50, 4, &directory); ZipFileWriter.le(20, 2, &directory); directory.append(shared)
        ZipFileWriter.le(0, 2, &directory); ZipFileWriter.le(0, 2, &directory); ZipFileWriter.le(0, 2, &directory)
        ZipFileWriter.le(0, 4, &directory); ZipFileWriter.le(UInt32(offset), 4, &directory); directory.append(title)
        try handle.write(contentsOf: local)
        try handle.write(contentsOf: body)
        offset += UInt64(local.count + body.count)
        count += 1
    }

    func finish() throws {
        var end = Data()
        ZipFileWriter.le(0x06054b50, 4, &end); ZipFileWriter.le(0, 4, &end)
        ZipFileWriter.le(UInt32(count), 2, &end); ZipFileWriter.le(UInt32(count), 2, &end)
        ZipFileWriter.le(UInt32(directory.count), 4, &end); ZipFileWriter.le(UInt32(offset), 4, &end)
        ZipFileWriter.le(0, 2, &end)
        try handle.write(contentsOf: directory)
        try handle.write(contentsOf: end)
        try handle.close()
    }
}

final class BackupViewController: UITableViewController, UIDocumentPickerDelegate {
    private var items: [BackupItem] = []
    private var chosen = Set<String>()
    private var incoming: [String: Data]?          // 非空 = 正在查看要导入的备份包
    private var busy = false
    private var saving = false

    init() { super.init(style: .insetGrouped); title = "备份与迁移" }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        showLocal()
    }

    private func fill(_ list: [BackupItem]) {
        items = list
        chosen = Set(list.map { $0.id })            // 默认全选
        tableView.reloadData()
    }
    private func showLocal() { incoming = nil; fill(LucidaBackup.localItems()) }

    private var actions: [String] {
        let all = chosen.count == items.count ? "全不选" : "全选"
        return incoming == nil ? [all, "导出备份包", "导入备份包"] : [all, "导入所选", "返回导出"]
    }
    private func group(_ section: Int) -> [BackupItem] {
        items.filter { $0.kind == BackupItem.Kind.allCases[section - 1] }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { BackupItem.Kind.allCases.count + 1 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? actions.count : group(section).count
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == 0 { return incoming == nil ? "勾选要备份的内容" : "备份包内容（默认全部导入）" }
        let name = ["设置", "个人方案", "导入的 LUT", "360° 全景（含原片）"][section - 1]
        return group(section).isEmpty ? nil : "\(name) · \(group(section).count)"
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = UIListContentConfiguration.subtitleCell()
        if path.section == 0 {
            content.text = actions[path.row]
            content.textProperties.color = .systemYellow
        } else {
            let item = group(path.section)[path.row]
            content.text = item.title
            content.secondaryText = item.detail.isEmpty ? nil : item.detail
            content.image = item.thumb
            content.imageProperties.maximumSize = CGSize(width: 88, height: 44)
            cell.accessoryType = chosen.contains(item.id) ? .checkmark : .none
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard !busy else { return }
        if path.section > 0 {
            let id = group(path.section)[path.row].id
            if chosen.remove(id) == nil { chosen.insert(id) }
            tableView.reloadData(); return
        }
        switch path.row {
        case 0:
            chosen = chosen.count == items.count ? [] : Set(items.map { $0.id })
            tableView.reloadData()
        case 1:
            if incoming == nil { exportSelected() } else { importSelected() }
        default:
            if incoming == nil {
                saving = false
                let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.zip, .data], asCopy: true)
                picker.delegate = self; present(picker, animated: true)
            } else { showLocal() }
        }
    }

    private func run<T>(_ work: @escaping () throws -> T, _ done: @escaping (T) -> Void) {
        busy = true; navigationItem.prompt = "正在处理…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try work() }
            DispatchQueue.main.async {
                self.busy = false; self.navigationItem.prompt = nil
                switch result {
                case .success(let value): done(value)
                case .failure(let error): self.panoAlert("操作失败", error.localizedDescription)
                }
            }
        }
    }

    private func exportSelected() {
        let selected = items.filter { chosen.contains($0.id) }
        guard !selected.isEmpty else { panoAlert("没有勾选内容", "请至少勾选一项。"); return }
        var current: Data?
        if selected.contains(where: { $0.kind == .settings }) {
            do { current = try PlanTools.pack(PlanRuntime.snapshot("备份时的设置").plan) }
            catch { panoAlert("当前设置无法打包", error.localizedDescription); return }
        }
        let format = DateFormatter(); format.dateFormat = "yyyyMMdd-HHmm"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("澄影备份-\(format.string(from: Date())).zip")
        run({ () -> URL in
            try LucidaBackup.export(selected, current: current, to: file)
            return file
        }) { [weak self] saved in
            guard let self = self else { return }
            self.saving = true
            let picker = UIDocumentPickerViewController(forExporting: [saved], asCopy: true)
            picker.delegate = self; self.present(picker, animated: true)
        }
    }

    private func importSelected() {
        let selected = items.filter { chosen.contains($0.id) }
        guard !selected.isEmpty, let files = incoming else { return }
        run({ LucidaBackup.restore(selected, files: files) }) { [weak self] report in
            self?.showLocal()
            self?.panoAlert("导入完成", report)
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if saving { saving = false; panoAlert("已导出", "备份包已保存。"); return }
        guard let url = urls.first else { return }
        run({ try LucidaBackup.read(url) }) { [weak self] result in
            self?.incoming = result.files
            self?.fill(result.items)
        }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { saving = false }
}
