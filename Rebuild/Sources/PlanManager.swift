import UIKit
import PhotosUI
import UniformTypeIdentifiers

final class PlanManager: UITableViewController, UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
    @objc private func scanCode() {
        var config = PHPickerConfiguration()
        config.filter = .images; config.selectionLimit = 1
        let picker = PHPickerViewController(configuration:config)
        picker.delegate = self; present(picker,animated:true)
    }
    func picker(_ picker:PHPickerViewController,didFinishPicking results:[PHPickerResult]) {
        picker.dismiss(animated:true) {
            guard let provider = results.first?.itemProvider else { return }
            self.busy = true
            provider.loadObject(ofClass:UIImage.self) { object,_ in
                let result = Result { try PlanCode.read((object as? UIImage) ?? UIImage()) }
                DispatchQueue.main.async {
                    self.busy = false
                    do {
                        var plan = try result.get()
                        plan.name = try self.library.importedName(plan.name)
                        self.group = nil; self.preview(plan,importing:true)
                    } catch { self.panoAlert("导入失败",error.localizedDescription) }
                }
            }
        }
    }
    var applyPlan:PlanApplication?
    var onboarding = false
    private let library = PlanRuntime.library
    private var items = [PlanLibrary.Entry]()
    private var group:String?
    private var choosingFolder = false
    private func syncFolder() {
        let alert = UIAlertController(title:"同步方案快照",message:"选择自己的 iCloud 云盘或其他文件夹。会把全部方案参数与介绍写入 LucidaPlans 子目录，并合并新版本。封面、照片和自定义素材不上传。下次选同一文件夹再次同步。",preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"取消",style:.cancel))
        alert.addAction(UIAlertAction(title:"选择文件夹",style:.default) { _ in
            let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.folder],asCopy:false)
            self.choosingFolder = true; picker.delegate = self; self.present(picker,animated:true)
        })
        present(alert,animated:true)
    }
    @objc private func groups() {
        let menu = UIAlertController(title:"筛选方案",message:nil,preferredStyle:.actionSheet)
        if !onboarding {
            menu.addAction(UIAlertAction(title:"同步至 iCloud 云盘或文件夹",style:.default) { _ in self.syncFolder() })
        }
        for name in ["全部"] + PlanTools.categories {
            menu.addAction(UIAlertAction(title:name,style:.default) { _ in
                self.group = name == "全部" ? nil : name; self.reloadPlans()
            })
        }
        menu.addAction(UIAlertAction(title:"取消",style:.cancel))
        menu.popoverPresentationController?.barButtonItem = navigationItem.leftBarButtonItem
        present(menu,animated:true)
    }
    private func organize(_ item:PlanLibrary.Entry) {
        let menu = UIAlertController(title:item.plan.name,message:"选择分类，或绑定桌面和锁屏小组件",preferredStyle:.actionSheet)
        for name in PlanTools.categories {
            menu.addAction(UIAlertAction(title:name,style:.default) { _ in
                var plan = item.plan; plan.category = name
                do { try self.library.save(plan,replacing:item); self.group = nil; self.reloadPlans() }
                catch { self.panoAlert("分类失败",error.localizedDescription) }
            })
        }
        for i in 1...3 {
            menu.addAction(UIAlertAction(title:"绑定快捷入口 "+String(i),style:.default) { _ in
                UserDefaults.standard.set(item.file.lastPathComponent,forKey:"plan.slot."+String(i))
                self.panoAlert("已绑定","添加澄影小组件后点入口 "+String(i)+" 即可启动本方案。")
            })
        }
        menu.addAction(UIAlertAction(title:"取消",style:.cancel))
        menu.popoverPresentationController?.sourceView = view
        present(menu,animated:true)
    }
    private func importURL(_ file:URL) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let pack = try await Task.detached { try PlanTools.read(file) }.value
                var plan = pack.plan
                plan.name = try library.importedName(plan.name)
                group = nil
                if pack.lut == nil && pack.skin == nil { preview(plan,importing:true); return }
                let candidate = plan
                let box = UIAlertController(title:"安装配套素材？",message:candidate.summary+"\n将导入包内的皮肤或 LUT 到本机，再预览方案。",preferredStyle:.alert)
                box.addAction(UIAlertAction(title:"取消",style:.cancel))
                box.addAction(UIAlertAction(title:"导入素材",style:.default) { _ in
                    do { try pack.install(); self.preview(candidate,importing:true) }
                    catch { self.panoAlert("导入失败",error.localizedDescription) }
                })
                present(box,animated:true)
            } catch { panoAlert("导入失败",error.localizedDescription) }
        }
    }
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
        navigationItem.leftBarButtonItems = [UIBarButtonItem(title:"分类与同步",style:.plain,target:self,action:#selector(groups)),UIBarButtonItem(image:UIImage(systemName:"qrcode.viewfinder"),style:.plain,target:self,action:#selector(scanCode))]
        reloadPlans()
    }
    @objc private func finish() { dismiss(animated:true) }
    private func reloadPlans() {
        do { items = try library.all().filter { group == nil || ($0.plan.category ?? "其他") == group }; title = group ?? "个人方案"; tableView.reloadData() }
        catch { DispatchQueue.main.async { self.panoAlert("无法读取方案",error.localizedDescription) } }
    }
    override func tableView(_ tableView:UITableView,heightForRowAt path:IndexPath)->CGFloat {
        path.section == 0 ? 58 : UITableView.automaticDimension
    }
    override func numberOfSections(in tableView:UITableView)->Int { 2 }
    override func tableView(_ tableView:UITableView,numberOfRowsInSection section:Int)->Int {
        section == 0 ? (onboarding ? 1 : 6) : items.count
    }
    override func tableView(_ tableView:UITableView,titleForHeaderInSection section:Int)->String? {
        section == 0 ? nil : "已保存的方案 · \(items.count)"
    }
    override func tableView(_ tableView:UITableView,titleForFooterInSection section:Int)->String? {
        if section == 0 { return "包含拍摄规格、实况、前后摄调色、电影影调、专业预设、外观和排列顺序。自定义 LUT 和皮肤需另行导入。JSON 不含相册内容、日志或更新地址。要连 LUT 和全景一起搬走，请用「备份与迁移」。" }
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
            cfg.text = ["保存当前设置为方案","导入 JSON","导出当前设置为 JSON","生成当前方案二维码","重置引导","备份与迁移（含 LUT、全景）"][i]
            cfg.image = UIImage(systemName:["plus.circle.fill","square.and.arrow.down","square.and.arrow.up","qrcode","arrow.counterclockwise","externaldrive"][i])
        } else {
            let plan = items[path.row].plan
            cfg.text = plan.name; cfg.secondaryText = (plan.category ?? "其他")+" · "+plan.summary
            cfg.image = UIImage(systemName:"slider.horizontal.3")
            if let img = UIImage(contentsOfFile:PlanTools.cover(items[path.row]).path) {
                cfg.image = img; cfg.imageProperties.maximumSize = CGSize(width:50,height:62)
                cfg.imageProperties.cornerRadius = 8
            }
            cell.accessoryType = .disclosureIndicator
        }
        cell.contentConfiguration = cfg
        if cameraGlassEnabled {
            let holder = UIView()
            let bg = DualBackdrop(radius:14); bg.apply(glass:true)
            bg.frame = holder.bounds.insetBy(dx:0,dy:0)
            holder.addSubview(bg)
            bg.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([bg.topAnchor.constraint(equalTo:holder.topAnchor,constant:4),
                bg.bottomAnchor.constraint(equalTo:holder.bottomAnchor,constant:-4),
                bg.leadingAnchor.constraint(equalTo:holder.leadingAnchor),bg.trailingAnchor.constraint(equalTo:holder.trailingAnchor)])
            cell.backgroundView = holder; cell.backgroundColor = .clear
        }
        return cell
    }
    override func tableView(_ tableView:UITableView,didSelectRowAt path:IndexPath) {
        tableView.deselectRow(at:path,animated:true)
        guard !busy else { return }
        if path.section == 0 {
            switch onboarding ? 1 : path.row {
            case 5:
                present(UINavigationController(rootViewController: BackupViewController()), animated: true)
            case 4:
                let guide = CameraSetup()
                guide.modalPresentationStyle = .fullScreen
                guide.completed = { [weak guide] in guide?.dismiss(animated:true) }
                present(guide,animated:true)
            case 0: namePlan(nil)
            case 1:
                let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.json],asCopy:true)
                picker.delegate = self; present(picker,animated:true)
            case 3:
                do { try showPlanCode(PlanRuntime.snapshot("澄影当前设置").plan) }
                catch { panoAlert("生成失败",error.localizedDescription) }
            default:
                do { try export(PlanRuntime.snapshot("澄影当前设置").plan) }
                catch { panoAlert("导出失败",error.localizedDescription) }
            }
            return
        }
        let item = items[path.row]
        let menu = UIAlertController(title:item.plan.name,message:item.plan.summary+"\n"+item.plan.introduction,preferredStyle:.actionSheet)
        if !onboarding {
            menu.addAction(UIAlertAction(title:"作者、适用场景及介绍",style:.default) { _ in
                let box = UIAlertController(title:"编辑方案资料",message:"文字会随方案一起导出。",preferredStyle:.alert)
                for (title,value) in [("作者",item.plan.author),("适用场景",item.plan.scene),("介绍",item.plan.details)] {
                    box.addTextField { $0.placeholder = title; $0.text = value }
                }
                box.addAction(UIAlertAction(title:"取消",style:.cancel))
                box.addAction(UIAlertAction(title:"保存",style:.default) { [weak box] _ in
                    guard let fields = box?.textFields else { return }
                    var p = item.plan
                    p.author = fields[0].text; p.scene = fields[1].text; p.details = fields[2].text
                    do { try self.library.save(p,replacing:item); self.reloadPlans() } catch { self.panoAlert("保存失败",error.localizedDescription) }
                })
                self.present(box,animated:true)
            })
            menu.addAction(UIAlertAction(title:"复制为新方案",style:.default) { _ in
                do {
                    var p = item.plan; p.name = try self.library.importedName(p.name)
                    try self.library.save(p)
                    if let copy = try self.library.all().first(where:{ $0.plan.name == p.name }) {
                        try? FileManager.default.copyItem(at:PlanTools.cover(item),to:PlanTools.cover(copy))
                    }
                    self.reloadPlans()
                } catch { self.panoAlert("复制失败",error.localizedDescription) }
            })
            menu.addAction(UIAlertAction(title:"版本历史与恢复",style:.default) { _ in
                let urls = (try? FileManager.default.contentsOfDirectory(at:self.library.history(item),includingPropertiesForKeys:[.creationDateKey])) ?? []
                let options:[(String,()->Void)] = urls.sorted { $0.lastPathComponent > $1.lastPathComponent }.compactMap { url in
                    guard let old = try? PersonalPlan.read(url,catalog:self.library.catalog) else { return nil }
                    let created = try? url.resourceValues(forKeys:[.creationDateKey]).creationDate
                    return ((created?.formatted() ?? "")+" · "+old.name,{
                        self.confirm("恢复历史设置？",old.summary,"恢复") {
                            var restored = old; restored.name = item.plan.name
                            try self.library.save(restored,replacing:item)
                        }
                    })
                }
                if options.isEmpty { self.panoAlert("暂无历史","更新方案后会保留修改前的参数。") }
                else { self.toolsMenu("版本历史",options:options) }
            })
            menu.addAction(UIAlertAction(title:"分享海报（含封面和二维码）",style:.default) { _ in
                do {
                    let image = try PlanDrive.poster(item)
                    let vc = UIActivityViewController(activityItems:[image],applicationActivities:nil)
                    vc.popoverPresentationController?.sourceView = self.view
                    self.present(vc,animated:true)
                } catch { self.panoAlert("无法生成海报",error.localizedDescription) }
            })
        }
        menu.addAction(UIAlertAction(title:"预览、对比与应用方案",style:.default) { [weak self] _ in self?.preview(item.plan,importing:false) })
        menu.addAction(UIAlertAction(title:"分类与桌面快捷入口",style:.default) { _ in self.organize(item) })
        if !onboarding {
            menu.addAction(UIAlertAction(title:"用当前取景作封面（仅本机）",style:.default) { _ in
                do {
                    guard let bytes = PlanTools.preview?()?.jpegData(compressionQuality:0.8) else { throw PlanError("没有可用的取景画面。") }
                    try bytes.write(to:PlanTools.cover(item),options:.atomic); self.reloadPlans()
                } catch { self.panoAlert("无法更新封面",error.localizedDescription) }
            })
        }
        menu.addAction(UIAlertAction(title:"分享配方卡片和 JSON",style:.default) { _ in PlanTools.share(item,self) })
        menu.addAction(UIAlertAction(title:"导出完整包（含皮肤和 LUT）",style:.default) { _ in
            do { try self.export(item.plan,packed:true) } catch { self.panoAlert("导出失败",error.localizedDescription) }
        })
        menu.addAction(UIAlertAction(title:"分享方案二维码（仅参数）",style:.default) { _ in
            do {
                try self.showPlanCode(item.plan)
            } catch { self.panoAlert("分享失败",error.localizedDescription) }
        })
        let id = item.file.lastPathComponent
        let count = UserDefaults.standard.integer(forKey:"uses."+id)
        if !onboarding {
            menu.addAction(UIAlertAction(title:"查看作品 · 已应用 \(count) 次",style:.default) { _ in
                let ids = Set(UserDefaults.standard.stringArray(forKey:"works."+id) ?? [])
                guard !ids.isEmpty else { self.panoAlert("暂无作品","应用此方案后，本次启动内拍摄并成功存入相册的最近 1000 项会记录在本机。"); return }
                let vc = DualAlbumViewController()
                vc.portfolio = ids; vc.modalPresentationStyle = .fullScreen
                self.present(vc,animated:true)
            })
        }
        menu.addAction(UIAlertAction(title:"导出 JSON",style:.default) { [weak self] _ in
            do { try self?.export(item.plan) } catch { self?.panoAlert("导出失败",error.localizedDescription) }
        })
        if !onboarding {
            menu.addAction(UIAlertAction(title:"用当前设置更新方案",style:.default) { [weak self] _ in
                self?.confirm("更新「\(item.plan.name)」？","会用当前设置替换此方案的内容。","更新") {
                    var update = try PlanRuntime.snapshot(item.plan.name).plan
                    update.category = item.plan.category; update.author = item.plan.author; update.scene = item.plan.scene; update.details = item.plan.details
                    try self?.library.save(update,replacing:item)
                }
            })
        }
        menu.addAction(UIAlertAction(title:"重命名",style:.default) { [weak self] _ in self?.namePlan(item) })
        menu.addAction(UIAlertAction(title:"删除",style:.destructive) { [weak self] _ in
            self?.confirm("删除「\(item.plan.name)」？","不会改变正在使用的设置或已导出的文件。","删除") {
                try FileManager.default.removeItem(at:item.file)
                PlanWorks.forget(id)
                try? FileManager.default.removeItem(at:PlanTools.cover(item))
            }
        })
        menu.addAction(UIAlertAction(title:"取消",style:.cancel))
        menu.popoverPresentationController?.sourceView = tableView.cellForRow(at:path)
        present(menu,animated:true)
    }
    private func showPlanCode(_ plan:PersonalPlan) throws {
        let code = try PlanCode.render(plan)
        let page = UIViewController()
        page.title = plan.name
        page.view.backgroundColor = .systemBackground
        let image = UIImageView(image:code)
        image.layer.magnificationFilter = .nearest
        image.contentMode = .scaleAspectFit
        image.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        image.setContentCompressionResistancePriority(.defaultLow,for:.vertical)
        let note = UILabel()
        note.text = "请用另一台手机拍下二维码，在澄影「个人方案」顶部的扫码入口选取照片。二维码只包含配置，外部 LUT 与皮肤需另外导入。"
        note.numberOfLines = 0; note.font = .preferredFont(forTextStyle:.footnote); note.textColor = .secondaryLabel
        let send = UIButton(type:.system)
        send.setTitle("分享或保存二维码",for:.normal)
        send.addAction(UIAction { [weak page, weak send] _ in
            let share = UIActivityViewController(activityItems:[code],applicationActivities:nil)
            share.popoverPresentationController?.sourceView = send
            page?.present(share,animated:true)
        },for:.touchUpInside)
        let stack = UIStackView(arrangedSubviews:[image,note,send])
        stack.axis = .vertical; stack.spacing = 18; stack.translatesAutoresizingMaskIntoConstraints = false
        page.view.addSubview(stack)
        let guide = page.view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:guide.leadingAnchor,constant:16),
            stack.trailingAnchor.constraint(equalTo:guide.trailingAnchor,constant:-16),
            stack.topAnchor.constraint(equalTo:guide.topAnchor,constant:12),
            stack.bottomAnchor.constraint(equalTo:guide.bottomAnchor,constant:-20),
            send.heightAnchor.constraint(equalToConstant:48)])
        send.cameraSurface(24, flat:.secondarySystemBackground)
        navigationController?.pushViewController(page,animated:true)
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
        guard !onboarding,let base = try? PlanRuntime.snapshot("当前设置").plan else { confirmPlan(plan,importing:importing); return }
        showTools(PlanReview(baseline:base,plan:plan,compare:items.map { $0.plan },photo:PlanTools.preview?(),importing:importing) { [weak self] mode in
            self?.dismiss(animated:true) {
                if mode >= 0 { self?.confirmPlan(mode == 0 ? plan:plan.partial(base,color:mode == 1),importing:importing) }
            }
        })
    }
    private func confirmPlan(_ plan:PersonalPlan,importing:Bool) {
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
                        if ok,let item = self.items.first(where:{ $0.plan.name == plan.name }) { PlanWorks.select(item) }
                        if !self.onboarding || !ok {
                            self.panoAlert(ok ? "方案已应用" : "未能应用方案",note ?? "已切换到「\(plan.name)」。")
                        }
                    }
                })
                present(box,animated:true)
            } catch { panoAlert("无法读取方案",error.localizedDescription) }
        }
    }

    private func export(_ plan:PersonalPlan,packed:Bool = false) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let safe = plan.name.components(separatedBy:CharacterSet(charactersIn:"/\\:")).joined(separator:"-")
        let file = folder.appendingPathComponent("Lucida-"+safe+(packed ? ".pack.json":".json"))
        try (packed ? PlanTools.pack(plan) : plan.json()).write(to:file,options:.atomic)
        exportFolder = folder
        let picker = UIDocumentPickerViewController(forExporting:[file],asCopy:true)
        picker.delegate = self; present(picker,animated:true)
    }
    private func clearExport() {
        if let dir = exportFolder { try? FileManager.default.removeItem(at:dir); exportFolder = nil }
    }
    func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController) { choosingFolder = false; clearExport() }
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        if exportFolder != nil { clearExport(); return }
        guard let file = urls.first else { return }
        if choosingFolder {
            choosingFolder = false
            let lib = library
            work("同步个人方案") { try PlanDrive.sync(file,lib) } done: { note in
                self.reloadPlans(); self.panoAlert("同步结果",note)
            }
        } else { importURL(file) }
    }
}
