import Foundation

// Linux tests link the real settings catalog. Only its convenience UI accessors need stubs.
enum AppInfo { static let version = "test" }
enum SettingsStore {
    static func get(_ id:String)->String { SettingsRegistry.item(id)?.def ?? "" }
}

@main
enum PersonalPlanTests {
    static func main() throws {
        typealias Mode = VideoStabilization
        precondition(Mode.allCases.map(\.rawValue) == [0, 1, 2, 3])
        for saved in Mode.allCases {
            precondition(saved.forVideo(quickMotion: nil) == saved)
            precondition(saved.forVideo(quickMotion: true) == .motion)
            precondition(saved.forVideo(quickMotion: false) == (saved == .motion ? .off : saved))
        }
        precondition(Mode.off.choose { _ in true } == .off)
        precondition(Mode.standard.choose { _ in true } == .standard)
        precondition(Mode.enhanced.choose { _ in true } == .cinematic)
        precondition(Mode.enhanced.choose { $0 != .cinematic } == .standard)
        precondition(Mode.motion.choose { _ in true } == .extendedEnhanced)
        precondition(Mode.motion.choose { $0 != .extendedEnhanced } == .extended)
        precondition(Mode.motion.choose { $0 == .cinematic || $0 == .standard } == .cinematic)
        precondition(Mode.motion.choose { $0 == .standard } == .standard)
        precondition(Mode.motion.choose { _ in false } == .off)
        precondition(Mode.motion.status(.standard).contains("回退"))
        precondition(Mode.motion.status(.off).contains("未启用"))
        print("PASS motion stabilization, format fallback and actual-state labels")

        var profile = StudioProfile()
        let rgb = StudioCube(profile).rgb(0.5,0.2,0.8)
        precondition(abs(rgb[0]-0.5)<0.0001 && abs(rgb[1]-0.2)<0.0001 && abs(rgb[2]-0.8)<0.0001)
        var advanced = StudioProfile()
        advanced["目标色相"] = 120; advanced["替换强度"] = 100
        let cube = StudioCube(advanced)
        precondition(cube.rgb(1,0,0) == [0,1,0] && cube.rgb(0,0,1) == [0,0,1])
        advanced["高光柔化"] = 100; advanced["阴影染色"] = 80
        let graded = StudioCube(advanced)
        precondition(graded.rgb(1,1,1)[1] < 1 && graded.rgb(0,0,0)[0] > 0)
        let lut = graded.cubeText(9).split(separator:"\n")
        precondition(lut.count == 733 && lut[1] == "LUT_3D_SIZE 9")
        for line in lut.dropFirst(4) {
            let components = line.split(separator:" ").compactMap { Float($0) }
            precondition(components.count == 3 && components.allSatisfy { $0.isFinite && (0...1).contains($0) })
        }
        print("PASS targeted hue replacement, shadow tint, highlights and cube file")
        profile["快门颜色"] = 2; profile["实况帧率"] = 4; profile["红中间调"] = 20
        profile["快门颜色"] = 999
        precondition(profile.valid && profile["快门颜色"] == 2 && profile.fps == 120)
        precondition(profile.look["快门颜色"] == 0 && StudioCube(profile).rgb(0.5,0.2,0.8)[0] > 0.5)
        precondition(profile["玻璃效果"] == 0 && profile["实况标记位置"] == 0)
        profile["玻璃效果"] = 1; profile["实况标记位置"] = 3
        precondition(profile.look["玻璃效果"] == 0 && profile.look["实况标记位置"] == 0)
        var cleared = profile
        cleared.replaceLook(StudioProfile())
        precondition(cleared.look.values.isEmpty && cleared["玻璃效果"] == 1 && cleared["实况标记位置"] == 3)
        precondition(cleared["快门颜色"] == 2 && cleared.fps == 120 && profile["红中间调"] == 20)
        print("PASS advanced look isolation, Live badge position and classic glass")
        let restored = try JSONDecoder().decode(StudioProfile.self,from:JSONEncoder().encode(profile))
        precondition(profile == restored)
        let unsafe = try JSONDecoder().decode(StudioProfile.self,from:Data(#"{"values":{"快门颜色":999}}"#.utf8))
        precondition(!unsafe.valid && unsafe["快门颜色"] == 0)
        print("PASS studio profile limits, decoding, default colors, curve and isolation")
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        let suite = "LucidaPlanTests."+UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { try? fm.removeItem(at:root); prefs.removePersistentDomain(forName:suite) }
        let log = root.appendingPathComponent("lucida-log.json")
        precondition(CameraFirstRun.shouldShow(prefs,support:root))
        try Data().write(to:log)
        precondition(CameraFirstRun.shouldShow(prefs,support:root)) // unfinished
        CameraFirstRun.finish(prefs)
        precondition(!CameraFirstRun.shouldShow(prefs,support:root))
        prefs.removePersistentDomain(forName:suite)
        precondition(!CameraFirstRun.shouldShow(prefs,support:root)) // upgrade
        prefs.removePersistentDomain(forName:suite)
        try fm.removeItem(at:log)
        prefs.set(true,forKey:"lucida.dual2.grid")
        precondition(!CameraFirstRun.shouldShow(prefs,support:root))
        prefs.removePersistentDomain(forName:suite)
        precondition(CameraFirstRun.shouldShow(prefs,support:root)) // fresh container
        print("PASS first launch, interruption, completion, upgrade, clean reinstall")

        let catalog = PersonalPlan.Catalog(styles:stylePresets.map { $0.sid },filters:["none","classic"],
                                           tools:["pro","skin"],films:["原画面"])
        var settings = Dictionary(uniqueKeysWithValues:PersonalPlan.keys.map { ($0,SettingsStore.get($0)) })
        for (key,choices) in PersonalPlan.extra { settings[key] = choices.sorted().first }
        settings["fps"] = "60"; settings["res"] = "2160"
        let c = PersonalPlan.Color(preset:"standard",x:-0.5,y:0.35,strength:0.9,texture:2,levels:[0.2,0.3,0.4,0.5],grain:0.3)
        let pro = PersonalPlan.Pro(mode:3,kelvin:4900,tint:6,iso:100,shutter:1.0/125,ev:0,focus:0.4,format:1,wbManual:true,focusManual:false)
        let plan = PersonalPlan(name:"日常拍摄",settings:settings,rear:c,front:c,filter:"classic",film:"原画面",filmAmount:0.65,
                                sharpen:true,stabilization:2,tools:catalog.tools,styles:catalog.styles,pro:pro,lutHash:nil,skinHash:nil)
        let library = PlanLibrary(directory:root.appendingPathComponent("Plans"),catalog:catalog)
        for (key,value) in settings { precondition(PersonalPlan.accepts(key,value),"Invalid default \(key)=\(value)") }
        try library.save(plan)
        let list = try library.all()
        precondition(list.count == 1 && list[0].plan == plan)
        var twin = plan
        twin.name = try library.importedName(plan.name)
        precondition(twin.name != plan.name)
        try library.save(twin)
        do { try library.save(plan); preconditionFailure("same-name overwrite") } catch is PlanError {}
        var rename = plan; rename.name = "夜拍"
        rename.author = "摄影师"; rename.scene = "城市"; rename.details = "霓虹灯"
        try library.save(rename,replacing:list[0])
        let history = try fm.contentsOfDirectory(at:library.history(list[0]),includingPropertiesForKeys:nil)
        let archived = try PersonalPlan.read(history[0],catalog:catalog)
        precondition(history.count == 1 && archived == plan)
        var tooLong = rename; tooLong.details = String(repeating:"x",count:241)
        do { try tooLong.validate(catalog); preconditionFailure("invalid description") } catch is PlanError {}
        print("PASS plan description bounds and rollback copy")
        let renamed = try library.all()
        precondition(renamed.count == 2 && renamed.contains { $0.plan == rename })
        print("PASS round-trip with \(settings.count) settings, pro, color, save, conflict, rename")
        let input = root.appendingPathComponent("sample.json")
        let current = PersonalPlan.Catalog(styles:catalog.styles, filters:catalog.filters,
                                           tools:catalog.tools + ["appleStyle"], films:catalog.films)
        var previous = plan
        previous.tools.reverse()
        try previous.json().write(to:input)
        var withMotion = try PersonalPlan.read(input,catalog:current)
        precondition(withMotion.tools == ["skin", "pro", "appleStyle"] && withMotion.stabilization == 2)
        var upgraded = withMotion
        let lutCatalog = PersonalPlan.Catalog(styles:catalog.styles, filters:catalog.filters,
                                            tools:current.tools + ["lut"], films:catalog.films)
        try upgraded.migrate(lutCatalog)
        precondition(upgraded.tools == ["skin", "pro", "appleStyle", "lut"])
        precondition(upgraded.captureHDR == nil && upgraded.dolbyRequested == nil)
        upgraded.captureHDR = false
        upgraded.dolbyRequested = true
        try upgraded.json().write(to:input)
        let restoredCapture = try PersonalPlan.read(input,catalog:lutCatalog)
        precondition(restoredCapture == upgraded)
        var legacy = previous
        try legacy.migrate(lutCatalog)
        precondition(legacy.tools == upgraded.tools)
        print("PASS pre-LUT plan migration, HDR and Dolby switches")
        withMotion.stabilization = 3
        try withMotion.json().write(to:input)
        let newPlan = try PersonalPlan.read(input,catalog:current)
        precondition(newPlan == withMotion)
        for invalid in [-1,4] {
            var bad = withMotion
            bad.stabilization = invalid
            do { try bad.validate(current); preconditionFailure("invalid stabilization") } catch is PlanError {}
        }
        previous.tools = ["skin", "skin"]
        do { try previous.migrate(current); preconditionFailure("duplicate tool accepted") } catch is PlanError {}
        print("PASS motion plan roundtrip, legacy panel order, duplicate and invalid stabilization rejection")
        var old = plan
        old.settings.removeValue(forKey:"uiScale")
        try old.json().write(to:input)
        let migrated = try PersonalPlan.read(input,catalog:catalog)
        precondition(migrated.settings["uiScale"] == SettingsRegistry.item("uiScale")?.def)
        var classified = migrated
        classified.category = "风景"
        try classified.json().write(to:input)
        let decoded = try PersonalPlan.read(input,catalog:catalog)
        precondition(decoded.category == "风景")
        print("PASS schema migration and category roundtrip")
        func reject(_ data:Data) throws {
            try data.write(to:input)
            do { _ = try PersonalPlan.read(input,catalog:catalog); preconditionFailure("bad JSON accepted") }
            catch is PlanError {}
        }
        try reject(Data(repeating:0,count:PersonalPlan.byteLimit+1))
        try reject(Data("{".utf8))
        var bad = plan; bad.version = 99
        try reject(bad.json())
        var json = try JSONSerialization.jsonObject(with:plan.json()) as! [String:Any]
        for (k,v) in [("fps","500"),("grid","-1"),("fontScale","999"),("updateURL","unknown")] {
            var values = settings; values[k] = v
            json["settings"] = values
            try reject(JSONSerialization.data(withJSONObject:json))
        }
        json["settings"] = settings
        json["tools"] = ["skin","skin"]
        try reject(JSONSerialization.data(withJSONObject:json))
        json["tools"] = catalog.tools
        var rear = json["rear"] as! [String:Any]
        rear["texture"] = 100; json["rear"] = rear
        try reject(JSONSerialization.data(withJSONObject:json))
        print("PASS bad JSON, size limit, schema, range, unknown keys, invalid order and texture")
    }
}
