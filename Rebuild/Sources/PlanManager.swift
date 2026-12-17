import UIKit
import UniformTypeIdentifiers

final class PlanManager: UITableViewController, UIDocumentPickerDelegate {
    var applyPlan:PlanApplication?
    var onboarding = false
    private let library = PlanRuntime.library
    private var items = [PlanLibrary.Entry]()
    private var exportFolder:URL?
    private var busy = false {
        didSet {
            navigationController?.isModalInPresentation = busy
            navigationController?.view.isUserInteractionEnabled = !busy
            let wheel = UIActivityIndicatorView(style:.medium)
            navigationItem.titleView = busy ? wheel : nil
            if busy { wheel.startAnimating() }
        }
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "个人方案"
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem:.done,target:self,action:#selector(finish))
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationController?.view.tintColor = .systemYellow
        navigationController?.overrideUserInterfaceStyle = .dark
        reloadPlans()
    }
    @objc private func finish() { dismiss(animated:true) }
    private func reloadPlans() {
        do { items = try library.all(); tableView.reloadData() }
        catch { DispatchQueue.main.async { self.panoAlert("无法读取方案",error.localizedDescription) } }
    }
    override func numberOfSections(in tableView:UITableView)->Int { 2 }
    override func tableView(_ tableView:UITableView,numberOfRowsInSection section:Int)->Int {
        section == 0 ? (onboarding ? 1 : 3) : items.count
    }
    override func tableView(_ tableView:UITableView,titleForHeaderInSection section:Int)->String? {
        section == 0 ? nil : "已保存的方案 · \(items.count)"
    }
    override func tableView(_ tableView:UITableView,titleForFooterInSection section:Int)->String? {
        if section == 0 { return "包含拍摄规格、实况、前后摄调色、电影影调、专业预设、外观和排列顺序。自定义 LUT 和皮肤需另行导入。JSON 不含相册内容、日志或更新地址。" }
        return items.isEmpty ? "还没有方案。可以从「文件」导入已有的澄影 JSON。" : "点选方案可应用、重命名、导出或删除。删除应用前请将需要保留的方案导出到 iCloud 云盘或其他文件夹。"
    }
    override func tableView(_ tableView:UITableView,cellForRowAt path:IndexPath)->UITableViewCell {
        let cell = UITableViewCell(style:.subtitle,reuseIdentifier:nil)
        cell.tintColor = .systemYellow
        var cfg = cell.defaultContentConfiguration()
        cfg.imageProperties.tintColor = .systemYellow
        cfg.textProperties.numberOfLines = 2; cfg.secondaryTextProperties.numberOfLines = 0
        if path.section == 0 {
            let i = onboarding ? 1 : path.row
            cfg.text = ["保存当前设置为方案","导入 JSON","导出当前设置为 JSON"][i]
            cfg.image = UIImage(systemName:["plus.circle.fill","square.and.arrow.down","square.and.arrow.up"][i])
        } else {
            let plan = items[path.row].plan
            cfg.text = plan.name; cfg.secondaryText = plan.summary
            cfg.image = UIImage(systemName:"slider.horizontal.3")
            cell.accessoryType = .disclosureIndicator
        }
        cell.contentConfiguration = cfg
        return cell
    }
    override func tableView(_ tableView:UITableView,didSelectRowAt path:IndexPath) {
        tableView.deselectRow(at:path,animated:true)
        guard !busy else { return }
        if path.section == 0 {
            switch onboarding ? 1 : path.row {
            case 0: namePlan(nil)
            case 1:
                let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.json],asCopy:true)
                picker.delegate = self; present(picker,animated:true)
            default:
                do { try export(PlanRuntime.snapshot("澄影当前设置").plan) }
                catch { panoAlert("导出失败",error.localizedDescription) }
            }
            return
        }
        let item = items[path.row]
        let menu = UIAlertController(title:item.plan.name,message:item.plan.summary,preferredStyle:.actionSheet)
        menu.addAction(UIAlertAction(title:"应用方案",style:.default) { [weak self] _ in self?.preview(item.plan,importing:false) })
        menu.addAction(UIAlertAction(title:"导出 JSON",style:.default) { [weak self] _ in
            do { try self?.export(item.plan) } catch { self?.panoAlert("导出失败",error.localizedDescription) }
        })
        if !onboarding {
            menu.addAction(UIAlertAction(title:"用当前设置更新方案",style:.default) { [weak self] _ in
                self?.confirm("更新「\(item.plan.name)」？","会用当前设置替换此方案的内容。","更新") {
                    try self?.library.save(PlanRuntime.snapshot(item.plan.name).plan,replacing:item)
                }
            })
        }
        menu.addAction(UIAlertAction(title:"重命名",style:.default) { [weak self] _ in self?.namePlan(item) })
        menu.addAction(UIAlertAction(title:"删除",style:.destructive) { [weak self] _ in
            self?.confirm("删除「\(item.plan.name)」？","不会改变正在使用的设置或已导出的文件。","删除") {
                try FileManager.default.removeItem(at:item.file)
            }
        })
        menu.addAction(UIAlertAction(title:"取消",style:.cancel))
        menu.popoverPresentationController?.sourceView = tableView.cellForRow(at:path)
        present(menu,animated:true)
    }
    private func confirm(_ title:String,_ message:String,_ action:String,perform:@escaping () throws -> Void) {
        let alert = UIAlertController(title:title,message:message,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"取消",style:.cancel))
        alert.addAction(UIAlertAction(title:action,style:.destructive) { [weak self] _ in
            do { try perform(); self?.reloadPlans() }
            catch { self?.panoAlert("操作失败",error.localizedDescription) }
        })
        present(alert,animated:true)
    }
    private func namePlan(_ item:PlanLibrary.Entry?) {
        let alert = UIAlertController(title:item == nil ? "保存当前方案" : "重命名",message:nil,preferredStyle:.alert)
        alert.addTextField { t in t.placeholder = "例如：夜景街拍"; t.text = item?.plan.name; t.clearButtonMode = .whileEditing }
        alert.addAction(UIAlertAction(title:"取消",style:.cancel))
        alert.addAction(UIAlertAction(title:"保存",style:.default) { [weak self,weak alert] _ in
            guard let self = self else { return }
            do {
                let title = try PersonalPlan.checkedName(alert?.textFields?.first?.text ?? "")
                var plan = try item?.plan ?? PlanRuntime.snapshot(title).plan
                plan.name = title
                try self.library.save(plan,replacing:item); self.reloadPlans()
            } catch { self.panoAlert("未保存",error.localizedDescription) }
        })
        present(alert,animated:true)
    }

    private func preview(_ plan:PersonalPlan,importing:Bool) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let resolved = try await Task.detached(priority:.userInitiated) { try PlanRuntime.resolve(plan) }.value
                let message = ([plan.summary,importing ? "将另存到个人方案，已有方案不会被覆盖。" : "应用后将更改当前相机和界面设置。"] + resolved.caveats).joined(separator:"\n\n")
                let box = UIAlertController(title:plan.name,message:message,preferredStyle:.alert)
                box.addAction(UIAlertAction(title:"取消",style:.cancel))
                if importing {
                    box.addAction(UIAlertAction(title:"仅保存",style:.default) { [weak self] _ in
                        guard let self = self else { return }
                        do { try self.library.save(plan); self.reloadPlans() }
                        catch { self.panoAlert("导入失败",error.localizedDescription) }
                    })
                }
                box.addAction(UIAlertAction(title:importing ? "保存并应用" : "确认应用",style:.default) { [weak self] _ in
                    guard let self = self,let apply = self.applyPlan else { return }
                    if importing {
                        do { try self.library.save(plan); self.reloadPlans() }
                        catch { self.panoAlert("导入失败",error.localizedDescription); return }
                    }
                    self.busy = true
                    apply(resolved) { [weak self] ok,note in
                        guard let self = self else { return }
                        self.busy = false
                        if !self.onboarding || !ok {
                            self.panoAlert(ok ? "方案已应用" : "未能应用方案",note ?? "已切换到「\(plan.name)」。")
                        }
                    }
                })
                present(box,animated:true)
            } catch { panoAlert("无法读取方案",error.localizedDescription) }
        }
    }

    private func export(_ plan:PersonalPlan) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let safe = plan.name.components(separatedBy:CharacterSet(charactersIn:"/\\:")).joined(separator:"-")
        let file = folder.appendingPathComponent("Lucida-"+safe+".json")
        try plan.json().write(to:file,options:.atomic)
        exportFolder = folder
        let picker = UIDocumentPickerViewController(forExporting:[file],asCopy:true)
        picker.delegate = self; present(picker,animated:true)
    }
    private func clearExport() {
        if let dir = exportFolder { try? FileManager.default.removeItem(at:dir); exportFolder = nil }
    }
    func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController) { clearExport() }
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        if exportFolder != nil { clearExport(); return }
        guard let file = urls.first else { return }
        do {
            var plan = try PersonalPlan.read(file,catalog:library.catalog)
            plan.name = try library.importedName(plan.name)
            preview(plan,importing:true)
        } catch { panoAlert("导入失败",error.localizedDescription) }
    }
}
