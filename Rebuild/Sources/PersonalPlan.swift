import Foundation

/// First run is installation-local. Evaluate before booting the log or creating new preferences.
enum CameraFirstRun {
    private static let key = "lucida.setup.finished"
    static func shouldShow(_ defaults:UserDefaults, support:URL) -> Bool {
        if defaults.object(forKey:key) != nil { return !defaults.bool(forKey:key) }
        let legacyFile = ["lucida-log.json","lucida-kv.json"].contains {
            FileManager.default.fileExists(atPath:support.appendingPathComponent($0).path)
        }
        let legacySetting = defaults.dictionaryRepresentation().keys.contains {
            $0.hasPrefix("lucida.dual2.") || $0 == "lucida.pro.preset" || $0.hasPrefix("film.") || $0 == "selectedLook"
        }
        let existing = legacyFile || legacySetting
        defaults.set(existing,forKey:key)
        return !existing
    }
    static func finish(_ defaults:UserDefaults) { defaults.set(true,forKey:key) }
}

struct PlanError: LocalizedError {
    let message:String
    init(_ message:String) { self.message = message }
    var errorDescription:String? { message }
}

/// Portable settings only. Local identifiers, paths, media, permissions and update URLs
/// are never passed to SettingsStore by the importer.
struct PersonalPlan: Codable, Equatable {
    struct Color: Codable, Equatable {
        let preset:String
        let x:Double, y:Double, strength:Double
        let texture:Int, levels:[Double], grain:Double
        func valid(_ styles:[String])->Bool {
            styles.contains(preset) && (-1...1).contains(x) && (-1...1).contains(y) &&
            levels.count == 4 && levels.indices.contains(texture) &&
            (levels+[strength,grain]).allSatisfy { (0...1).contains($0) }
        }
    }
    struct Pro: Codable, Equatable {
        let mode:Int, kelvin:Double, tint:Double, iso:Double, shutter:Double
        let ev:Double, focus:Double, format:Int, wbManual:Bool, focusManual:Bool
        var valid:Bool {
            (0...3).contains(mode) && (2000...8000).contains(kelvin) && (-100...100).contains(tint) &&
            (1...200000).contains(iso) && (0.000001...1).contains(shutter) &&
            (-8...8).contains(ev) && (0...1).contains(focus) && (0...3).contains(format)
        }
    }
    struct Catalog {
        let styles:[String], filters:[String], tools:[String], films:[String]
    }
    var format = "lucida-ios-plan"
    var version = 1
    var name:String
    var category:String?
    var author:String?
    var details:String?
    var scene:String?
    var studio:StudioProfile?
    var settings:[String:String]
    var rear:Color, front:Color
    var filter:String, film:String, filmAmount:Double, sharpen:Bool, stabilization:Int
    var tools:[String], styles:[String]
    var pro:Pro?
    // Match separately installed assets by content, never by a user-provided path.
    var lutHash:String?, skinHash:String?
    // Optional fields keep older plans valid and preserve the user's switches when absent.
    var captureHDR: Bool?
    var dolbyRequested: Bool?

    static let extra:[String:Set<String>] = [
        "res":["720","1080","2160"],"fps":["24","30","60"],"heif":["0","1"],
        "live":["0","1"],"dualOn":["0","1"],"singleFront":["0","1"],
        "backMain":["0","1"],"split":["0","1"]
    ]
    static let keys:Set<String> = {
        var keys = Set(extra.keys)
        for section in SettingsRegistry.collections {
            for group in section.groups {
                for item in group.items where item.status == .live {
                    switch item.type {
                    case .toggle,.slider,.seg,.radio: keys.insert(item.id)
                    case .info,.link: break
                    }
                }
            }
        }
        return keys
    }()

    static func accepts(_ key:String,_ value:String)->Bool {
        if let choices = extra[key] { return choices.contains(value) }
        guard keys.contains(key),let item = SettingsRegistry.item(key) else { return false }
        switch item.type {
        case .toggle: return value == "0" || value == "1"
        case .slider:
            guard let n = Int(value) else { return false }
            return n >= item.min && n <= item.max
        case .radio,.seg: return item.options.contains { !$0.soon && $0.v == value }
        default: return false
        }
    }

    static func checkedName(_ input:String) throws -> String {
        let text = input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 40, text.utf8.count <= 240,
              text.rangeOfCharacter(from:.controlCharacters) == nil else {
            throw PlanError("请填写 1 到 40 个字符的方案名称。")
        }
        return text
    }
    func validate(_ catalog:Catalog) throws {
        guard format == "lucida-ios-plan",version == 1 else { throw PlanError("请选择澄影导出的 JSON 方案，或更新澄影后重试。") }
        guard try Self.checkedName(name) == name else { throw PlanError("方案名称格式不正确。") }
        guard (author ?? "").count <= 48,(details ?? "").count <= 240,(scene ?? "").count <= 72 else { throw PlanError("方案介绍过长。") }
        if let s = studio {
            let hidden = s.hiddenTools ?? []
            guard s.valid,hidden.count < catalog.tools.count,Set(hidden).isSubset(of:catalog.tools) else { throw PlanError("方案包含不支持的界面或拍摄参数。") }
        }
        guard (category ?? "").count <= 20 else { throw PlanError("分类名称过长。") }
        guard Set(settings.keys) == Self.keys else { throw PlanError("设置项缺失或不受支持，未更改现有设置。") }
        for (key,value) in settings where !Self.accepts(key,value) {
            throw PlanError("设置「\(SettingsRegistry.item(key)?.title ?? key)」的值无效。")
        }
        guard rear.valid(catalog.styles), front.valid(catalog.styles),
              catalog.filters.contains(filter), catalog.films.contains(film),
              (0...1).contains(filmAmount), VideoStabilization(rawValue: stabilization) != nil, pro?.valid != false,
              tools.count == catalog.tools.count, Set(tools) == Set(catalog.tools),
              styles.count == catalog.styles.count, Set(styles) == Set(catalog.styles), styles.first == "standard"
        else { throw PlanError("调色参数、拍摄预设或排列顺序不兼容。") }
        for hash in [lutHash,skinHash].compactMap({ $0 }) {
            guard hash.utf8.count == 64,hash.allSatisfy({ $0.isHexDigit }) else { throw PlanError("自定义资源标识无效。") }
        }
    }

    static let byteLimit = 262144
    static func read(_ file:URL,catalog:Catalog) throws -> PersonalPlan {
        // Darwin can cache URL resource values across rewrites of the same file.
        // Stat the current file and bound the actual read even if it grows afterwards.
        let info = try FileManager.default.attributesOfItem(atPath:file.path)
        guard info[.type] as? FileAttributeType == .typeRegular,
              let count = (info[.size] as? NSNumber)?.uint64Value, count <= UInt64(byteLimit) else {
            throw PlanError("请选择不超过 256 KB 的方案文件。")
        }
        let handle = try FileHandle(forReadingFrom:file)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount:min(65536, byteLimit+1-data.count)), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= byteLimit else { throw PlanError("请选择不超过 256 KB 的方案文件。") }
        }
        guard UInt64(data.count) == count,
              var plan = try? JSONDecoder().decode(PersonalPlan.self,from:data) else {
            throw PlanError("无法读取方案，请检查 JSON 文件是否完整。")
        }
        try plan.migrate(catalog)
        return plan
    }
    // Older files may lack controls introduced after the first portable schema.
    mutating func migrate(_ catalog:Catalog) throws {
        guard version == 1 else { throw PlanError("请升级澄影后导入此方案。") }
        let core = Set(Self.extra.keys).union(["ratio","level","grid","glassStyle"])
        guard core.isSubset(of:settings.keys) else { throw PlanError("方案缺少必要的拍摄参数。") }
        for key in Self.keys.subtracting(settings.keys) {
            settings[key] = SettingsRegistry.item(key)?.def
        }
        // Preserve the order of existing tools. Only backfill known new entries.
        let missing = Set(catalog.tools).subtracting(tools)
        if !missing.isEmpty, missing.isSubset(of: ["appleStyle", "lut"]),
           tools.count == Set(tools).count, Set(tools).isSubset(of: catalog.tools) {
            tools.append(contentsOf: catalog.tools.filter { missing.contains($0) })
        }
        try validate(catalog)
    }
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    var summary:String {
        let size = settings["res"] == "2160" ? "4K" : (settings["res"] ?? "")+"p"
        let ratio = settings[settings["dualOn"] == "1" ? "full":"sFull"] == "1" ? "4:3" : (settings["ratio"] ?? "")
        let live = settings["live"] == "1" ? "实况开" : "实况关"
        let camera = settings["dualOn"] == "1" ? "双摄" : (settings["singleFront"] == "1" ? "前置" : "后置")
        return "\(camera) · \(size) / \(settings["fps"] ?? "") fps · \(ratio) · \(live)"
    }
}

struct PlanLibrary {
    let directory:URL
    let catalog:PersonalPlan.Catalog
    struct Entry { let file:URL; let plan:PersonalPlan }
    func all() throws -> [Entry] {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let files = try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let item = try? PersonalPlan.read(file,catalog:catalog) else { return nil }
            return Entry(file:file,plan:item)
        }.sorted { $0.plan.name.localizedStandardCompare($1.plan.name) == .orderedAscending }
    }
    func save(_ plan:PersonalPlan, replacing:Entry? = nil) throws {
        try plan.validate(catalog)
        let files = try all()
        guard !files.contains(where:{ $0.file != replacing?.file && $0.plan.name.caseInsensitiveCompare(plan.name) == .orderedSame })
        else { throw PlanError("已有同名方案，请使用其他名称。") }
        let url = replacing?.file ?? directory.appendingPathComponent(UUID().uuidString+".json")
        if let old = replacing,old.plan != plan {
            let folder = history(old)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let id = String(Int(Date().timeIntervalSince1970*1000))+"-"+UUID().uuidString
            try old.plan.json().write(to:folder.appendingPathComponent(id+".json"),options:.atomic)
        }
        try plan.json().write(to:url,options:.atomic)
    }
    func history(_ item:Entry)->URL {
        directory.appendingPathComponent("History").appendingPathComponent(item.file.deletingPathExtension().lastPathComponent)
    }
    func importedName(_ name:String) throws -> String {
        let taken = Set(try all().map { $0.plan.name.lowercased() })
        var result = name, n = 2
        while taken.contains(result.lowercased()) {
            let suffix = " (\(n))"
            result = String(name.prefix(40-suffix.count)) + suffix; n += 1
        }
        return result
    }
}
