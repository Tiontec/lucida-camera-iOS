import UIKit
import AVFoundation
import UniformTypeIdentifiers

struct FilmCube {
    let dim:Int
    let bytes:Data
    static func parse(_ data:Data, ext:String) throws -> FilmCube {
        let bad = PanoError.message("请使用 2–64 阶标准 .cube、方格或横排 LUT 图片。")
        var n = 0, values = [Float]()
        if ext == "cube" {
            guard let source = String(data:data,encoding:.utf8) else { throw bad }
            for line in source.split(whereSeparator: { $0.isNewline }) {
                let tokens = line.prefix(while: { $0 != "#" }).split(whereSeparator: { $0.isWhitespace })
                guard let key = tokens.first else { continue }
                if key == "TITLE" { continue }
                if key == "LUT_3D_SIZE",tokens.count == 2,let count = Int(tokens[1]),(2...64).contains(count) {
                    n = count; continue
                }
                if key == "DOMAIN_MIN" || key == "DOMAIN_MAX" {
                    let expected:Float = key == "DOMAIN_MIN" ? 0 : 1
                    guard tokens.count == 4, tokens.dropFirst().allSatisfy({ Float($0) == expected }) else { throw bad }
                    continue
                }
                let colors = tokens.compactMap { Float($0) }
                guard n>0, values.count < n*n*n*4, colors.count == 3,colors.allSatisfy({ $0.isFinite }) else { throw bad }
                values.append(contentsOf:colors.map { min(1,max(0,$0)) }); values.append(1)
            }
        } else {
            guard let dims = PanoStore.bounds(data),dims.0 <= 4096,dims.1 <= 4096,
                  let img = PanoStore.decode(data,maxW:4096),let rgba = PanoStore.rgbaBytes(img) else { throw bad }
            let w = img.width,h = img.height
            n = Int(pow(Double(w*h),1.0/3.0).rounded())
            guard (2...64).contains(n),w*h == n*n*n,w%n == 0,h%n == 0 else { throw bad }
            for b in 0..<n {
                for g in 0..<n {
                    for r in 0..<n {
                        let x = b%(w/n)*n+r, y = b/(w/n)*n+g, j = (y*w+x)*4
                        for i in 0..<3 { values.append(Float(rgba[j+i])/255) }
                        values.append(1)
                    }
                }
            }
        }
        guard n >= 2,values.count == n*n*n*4 else { throw bad }
        return FilmCube(dim:n,bytes:values.withUnsafeBytes { Data($0) })
    }
}

enum Cinema {
    static let root = SkinLibrary.folder.appendingPathComponent("LUT")
    static let stock = ["原画面","暖调负片","冷调都市","黑白银幕","褪色胶片"]
    static let defaults = UserDefaults.standard
    static let cache = NSCache<NSString,NSData>()
    static var choice: String {
        get { defaults.string(forKey:"film.look") ?? stock[0] }
        set { defaults.set(newValue,forKey:"film.look") }
    }
    static var amount:Double {
        get { defaults.object(forKey:"film.power") as? Double ?? 0.85 }
        set { defaults.set(newValue,forKey:"film.power") }
    }
    static var sharp: Bool { defaults.bool(forKey:"film.sharp") }
    static var stabilizer: Int {
        (VideoStabilization(rawValue: defaults.integer(forKey: "film.stabilizer")) ?? .off).rawValue
    }
    static var files:[String] {
        ((try? FileManager.default.contentsOfDirectory(atPath:root.path)) ?? []).filter { $0.hasSuffix(".lut") }.sorted()
    }
    static func add(_ data:Data,name:String) throws {
        let ext = (name as NSString).pathExtension.lowercased()
        let cube = try FilmCube.parse(data,ext:ext)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let short = String(((name as NSString).lastPathComponent as NSString).deletingPathExtension.prefix(30))
        let file = short + "-" + String(UUID().uuidString.prefix(6)) + ".lut"
        try cube.bytes.write(to:root.appendingPathComponent(file),options:.atomic)
        choice = file
    }
    static func process(_ image:CIImage, name:String, amount:Double, sharpen:Bool) -> CIImage {
        var out = image
        switch name {
        case stock[1]: out = image.applyingFilter("CIPhotoEffectTransfer")
        case stock[2]: out = image.applyingFilter("CIPhotoEffectProcess")
        case stock[3]: out = image.applyingFilter("CIPhotoEffectNoir")
        case stock[4]: out = image.applyingFilter("CIPhotoEffectFade")
        default:
            if name.hasSuffix(".lut"), name == (name as NSString).lastPathComponent {
                let key = name as NSString
                if cache.object(forKey:key) == nil, let d = try? Data(contentsOf:root.appendingPathComponent(name)) {
                    cache.setObject(d as NSData,forKey:key,cost:d.count)
                }
                if let d = cache.object(forKey:key) {
                    let n = Int(pow(Double(d.length/16),1.0/3.0).rounded())
                    if (2...64).contains(n), d.length == n*n*n*16 {
                        out = image.applyingFilter("CIColorCubeWithColorSpace",parameters:[
                            "inputCubeDimension":n,"inputCubeData":d,"inputColorSpace":CGColorSpace(name:CGColorSpace.sRGB)!])
                    }
                }
            }
        }
        if name != stock[0],amount < 1 {
            out = image.applyingFilter("CIDissolveTransition",parameters:["inputTargetImage":out,"inputTime":amount])
        }
        if sharpen {
            // Suppress fine sensor noise before a local luminance edge pass.
            let k = min(1.0,Double(image.extent.width)/1920)
            out = out.clampedToExtent().applyingFilter("CINoiseReduction",parameters:["inputNoiseLevel":0.018,"inputSharpness":0.2])
                .applyingFilter("CISharpenLuminance",parameters:["inputSharpness":0.24+0.32*k,"inputRadius":1.1])
        }
        return out.cropped(to:image.extent)
    }
}

/// The movie settings are intentionally independent of camera exposure mode.
final class StudioPanel: UITableViewController, UIDocumentPickerDelegate {
    var skins = false
    var changed: (() -> Void)?
    weak var camera: DualCamEngine?
    private var stabilizationResult = "正在确认实际档位…"
    private let slider = UISlider()
    private var names:[String] = []
    private var looks:[String] = []
    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        navigationItem.title = skins ? "皮肤与互动角色" : "电影模式"
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem:.done,target:self,action:#selector(close))
        slider.minimumValue = 0; slider.maximumValue = 1; slider.value = Float(Cinema.amount)
        slider.addTarget(self,action:#selector(power),for:.valueChanged)
        refresh()
        if !skins { updateStabilization() }
    }

    private func updateStabilization(resetShortcut: Bool = false) {
        guard let camera = camera else {                       // 从电影模式里打开：录像开始时才套用
            stabilizationResult = "电影模式开始录像时，按镜头支持情况生效。"
            tableView.reloadData(); return
        }
        camera.applyStabilization(change: resetShortcut ? .reset : .keep) { [weak self] message in
            guard let self = self, self.stabilizationResult != message else { return }
            self.stabilizationResult = message
            self.tableView.reloadSections(IndexSet(integer: 3), with: .none)
        }
    }

    private func refresh() {
        if skins {
            names = ((try? FileManager.default.contentsOfDirectory(atPath:SkinLibrary.folder.path)) ?? []).filter { $0.hasSuffix(".lskin") }
            looks = ["原中版","大肥鱼"] + names.map {
                guard let d = try? Data(contentsOf:SkinLibrary.folder.appendingPathComponent($0)) else { return $0 }
                return (try? CameraSkin(d).name) ?? $0
            }
        } else { looks = Cinema.stock + Cinema.files }
        tableView.reloadData()
    }
    @objc private func close() { dismiss(animated:true,completion:changed) }
    @objc private func power() { Cinema.amount = Double(slider.value) }
    override func numberOfSections(in tableView:UITableView)->Int { skins ? 2 : 4 }
    override func tableView(_ tableView:UITableView,numberOfRowsInSection section:Int)->Int {
        [looks.count,1,2,VideoStabilization.allCases.count][section]
    }
    override func tableView(_ tableView:UITableView,titleForHeaderInSection section:Int)->String? {
        [skins ? "选择皮肤" : "电影影调 · 同步取景和拍摄","本地文件","画面","运动防抖 · 以相机支持为准"][section]
    }
    override func tableView(_ tableView:UITableView,titleForFooterInSection section:Int)->String? {
        if section == 1 { return skins ? "兼容 .lskin 的颜色、卡片、壁纸和角色图片。角色开关在界面设置中。" : "支持 .cube、平铺 LUT 图片、ZIP。向左划可移除导入项。" }
        if section == 3 {
            return "实际生效\n" + stabilizationResult + "\n\n增强和运动会裁切视野，可能增加取景延迟。运动优先使用系统扩展防抖，镜头、双摄或帧率受限时，依次尝试增强、标准或关闭。"
        }
        return nil
    }
    override func tableView(_ tableView:UITableView,cellForRowAt ip:IndexPath)->UITableViewCell {
        let cell = UITableViewCell(style:.default,reuseIdentifier:nil)
        let i = ip.row
        cell.tintColor = dualYellow
        switch ip.section {
        case 0:
            let active = skins ? (i < 2 ? (SkinLibrary.current == nil && dualSkinIsFish == (i==1)) : SkinLibrary.current == names[i-2]) : Cinema.choice == looks[i]
            cell.textLabel?.text = looks[i]; cell.accessoryType = active ? .checkmark : .none
        case 1: cell.textLabel?.text = skins ? "导入 .lskin 皮肤" : "导入 LUT"; cell.accessoryType = .disclosureIndicator
        case 2:
            if i == 0 {
                cell.textLabel?.text = "强度"; slider.frame = CGRect(x:0,y:0,width:180,height:34)
                let group = UIStackView(arrangedSubviews:[slider,sliderReset(slider,name:"电影强度",initial:0.85)])
                group.frame = CGRect(x:0,y:0,width:214,height:36)
                cell.accessoryView = group
            } else { cell.textLabel?.text = "智能锐化"; cell.accessoryType = Cinema.sharp ? .checkmark : .none }
        default:
            cell.textLabel?.text = VideoStabilization.allCases[i].title; cell.accessoryType = Cinema.stabilizer == i ? .checkmark : .none
        }
        return cell
    }
    override func tableView(_ tableView:UITableView,didSelectRowAt ip:IndexPath) {
        let i = ip.row
        switch ip.section {
        case 0:
            if skins {
                SkinLibrary.current = i < 2 ? nil : names[i-2]
                if i < 2 { SettingsStore.set("skin",i == 1 ? "fish" : "mid") }
            } else { Cinema.choice = looks[i] }
        case 1:
            let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.data],asCopy:true)
            picker.delegate = self; present(picker,animated:true); return
        case 2: if i == 1 { Cinema.defaults.set(!Cinema.sharp,forKey:"film.sharp") }
        default:
            Cinema.defaults.set(VideoStabilization.allCases[i].rawValue, forKey:"film.stabilizer")
            stabilizationResult = "正在确认实际档位…"
            updateStabilization(resetShortcut: true)
        }
        tableView.reloadData()
    }
    override func tableView(_ tableView:UITableView,canEditRowAt ip:IndexPath)->Bool {
        ip.section == 0 && ip.row >= (skins ? 2 : Cinema.stock.count)
    }
    override func tableView(_ tableView:UITableView,commit editingStyle:UITableViewCell.EditingStyle,forRowAt ip:IndexPath) {
        guard editingStyle == .delete else { return }
        do {
            let file = skins ? names[ip.row-2] : looks[ip.row]
            try FileManager.default.removeItem(at:(skins ? SkinLibrary.folder : Cinema.root).appendingPathComponent(file))
            if skins && SkinLibrary.current == file { SkinLibrary.current = nil }
            if !skins && Cinema.choice == file { Cinema.choice = Cinema.stock[0] }
            refresh()
        } catch { panoAlert("移除失败",error.localizedDescription) }
    }
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard let url = urls.first else { return }
        let skin = skins
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let data = try Data(contentsOf:url,options:.mappedIfSafe)
                guard data.count <= 25000000 else { throw PanoError.message("请选择小于 25 MB 的文件") }
                if skin { try SkinLibrary.install(data) }
                else if url.pathExtension.lowercased() == "zip" {
                    let list = try PanoStore.readZip(data,limit:48_000_000)
                    var added = 0
                    for (n,d) in list where added < 12 && !n.hasPrefix("__MACOSX") && ["cube","png","jpg"].contains((n as NSString).pathExtension.lowercased()) {
                        if (try? Cinema.add(d,name:n)) != nil { added += 1 }
                    }
                    guard added > 0 else { throw PanoError.message("包内没有可用 LUT") }
                } else { try Cinema.add(data,name:url.lastPathComponent) }
                DispatchQueue.main.async { self.refresh() }
            } catch { DispatchQueue.main.async { self.panoAlert("导入失败",error.localizedDescription) } }
        }
    }
}
