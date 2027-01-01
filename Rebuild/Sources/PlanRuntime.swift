import Foundation
import CryptoKit

struct PlanRuntime {
    static let library = PlanLibrary(
        directory:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("CameraPlans"),
        catalog:PersonalPlan.Catalog(styles:stylePresets.map { $0.sid },filters:FilterStore.items.map { $0.sid },
            tools:PanelRegistry.items.map { $0.id },films:Cinema.stock))

    let plan:PersonalPlan
    let skin:String?
    let lut:String?
    var caveats:[String] {
        var lines = [String]()
        if skin == nil && plan.skinHash != nil { lines.append("未找到配套皮肤，将使用内置皮肤。") }
        if lut == nil && plan.lutHash != nil { lines.append("未找到配套 LUT，将使用原画面。") }
        if plan.settings["dualOn"] == "1" && !DualCamEngine.isSupported { lines.append("设备不支持双摄，将改用单摄。") }
        if let profile = plan.studio,StudioLimits.issue(profile) != nil { lines.append("当前设备或镜头未确认此实况规格，可能恢复兼容设置。") }
        if plan.stabilization == VideoStabilization.motion.rawValue {
            lines.append("运动防抖会裁切画面。实际档位随镜头和拍摄规格变化，可在电影模式里查看。")
        }
        if plan.pro != nil { lines.append("会同时替换专业模式中保存的预设。") }
        return lines
    }

    static func digest(_ file:URL)->String? {
        guard let size = try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize, size > 0, size <= 6_000_000,
              let data = try? Data(contentsOf:file,options:.mappedIfSafe) else { return nil }
        return SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }

    static func resolve(_ plan:PersonalPlan) throws -> PlanRuntime {
        try plan.validate(library.catalog)
        func locate(_ key:String?,_ root:URL,_ suffix:String)->String? {
            guard let key = key, let list = try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) else { return nil }
            return list.first { $0.pathExtension == suffix && digest($0) == key }?.lastPathComponent
        }
        return PlanRuntime(plan:plan,skin:locate(plan.skinHash,SkinLibrary.folder,"lskin"),lut:locate(plan.lutHash,Cinema.root,"lut"))
    }

    static func snapshot(_ name:String) throws -> PlanRuntime {
        let camera = DualSettings.shared
        func color(_ state:GradeState)->PersonalPlan.Color {
            let snap = state.snapshot()
            var levels = snap.tvm; levels[snap.tex] = snap.tv
            return PersonalPlan.Color(preset:snap.preset.sid,x:snap.x,y:snap.y,strength:snap.str,
                texture:snap.tex,levels:levels,grain:snap.gr)
        }
        let values = Dictionary(uniqueKeysWithValues:PersonalPlan.keys.map { ($0,SettingsStore.get($0)) })
        let pro = UserDefaults.standard.data(forKey:"lucida.pro.preset").flatMap { try? JSONDecoder().decode(PersonalPlan.Pro.self,from:$0) }
        let film = Cinema.choice
        let lut = Cinema.files.contains(film) ? film : nil
        let skin = SkinLibrary.current
        let plan = PersonalPlan(name:try PersonalPlan.checkedName(name),studio:StudioProfile.snapshot(),settings:values,
            rear:color(camera.gradeBack),front:color(camera.gradeFront),filter:FilterStore.current.sid,
            film:Cinema.stock.contains(film) ? film : Cinema.stock[0],
            filmAmount:Cinema.amount,sharpen:Cinema.sharp,stabilization:Cinema.stabilizer,
            tools:PanelRegistry.ordered().map { $0.id },styles:PresetOrder.sids,
            pro:pro?.valid == true ? pro : nil,
            lutHash:lut.flatMap { digest(Cinema.root.appendingPathComponent($0)) },
            skinHash:skin.flatMap { digest(SkinLibrary.folder.appendingPathComponent($0)) },
            captureHDR:camera.hdr, dolbyRequested:camera.dolby)
        try plan.validate(library.catalog)
        return PlanRuntime(plan:plan,skin:skin,lut:lut)
    }

    func apply() {
        for (id,value) in plan.settings { SettingsStore.set(id,value) }
        let st = DualSettings.shared
        if let hdr = plan.captureHDR { st.hdr = hdr }
        if let dolby = plan.dolbyRequested { st.dolby = dolby }
        if !DualCamEngine.isSupported { st.dualOn = false }
        if var profile = plan.studio {
            if StudioLimits.issue(profile) != nil {
                for key in StudioProfile.sections[3].1 { profile[key] = 0 }
            }
            profile.restorePositions(); StudioProfile.current = profile
        }
        st.panelOrder = plan.tools; PresetOrder.sids = plan.styles
        st.gradeBack.restorePlan(plan.rear); st.gradeFront.restorePlan(plan.front)
        FilterStore.select(FilterStore.items.firstIndex { $0.sid == plan.filter } ?? 0)
        SkinLibrary.current = skin
        Cinema.choice = lut ?? plan.film; Cinema.amount = plan.filmAmount
        Cinema.defaults.set(plan.sharpen,forKey:"film.sharp")
        Cinema.defaults.set(plan.stabilization,forKey:"film.stabilizer")
        if let pro = plan.pro,let bytes = try? JSONEncoder().encode(pro) {
            UserDefaults.standard.set(bytes,forKey:"lucida.pro.preset")
        }
    }
}

typealias PlanApplication = (PlanRuntime, @escaping (Bool,String?) -> Void) -> Void
