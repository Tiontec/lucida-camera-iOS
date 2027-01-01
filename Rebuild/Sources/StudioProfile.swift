import Foundation

/// Only portable controls live here. No media, file names, device IDs or access grants.
struct StudioProfile: Codable, Equatable {
    var hiddenTools:[String]?
    private(set) var values = [String:Int]()
    static let hues = ["红","橙","黄","绿","青","蓝","紫","洋红"]
    static let channels = ["RGB","红","绿","蓝"]
    static let sections:[(String,[String])] = [
        ("快门与操作",["手持","快门颜色","快门形状","快门大小","触觉","动效","浮动按钮","实况标记位置","实况翻页预览","相册 HDR 显示"]),
        ("玻璃材质",["玻璃色调","材质厚度","高光跟随","玻璃效果"]),
        ("计算摄影",["照片策略","长曝光","视频导出"]),
        ("实况与回溯",["实况规格","实况帧率","实况编码","实况画质","快门前","快门后","实况音频","输出"]),
        ("细节",["锐化量","降噪量","动态范围","高光保护","暗部提亮","纹理","肤色保护","局部对比"]),
        ("胶片",["银盐颗粒","光晕","暗角","柔焦","漏光","日期印章","胶片边框"]),
        ("局部调色",["区域","区域曝光","区域饱和","区域冷暖"]),
        ("参考色彩",["红偏移","绿偏移","蓝偏移","明暗对比","参考浓度"]),
        ("全景",["拼接上限","模糊提示"])
    ]
    static let choices:[String:[String]] = [
        "相册 HDR 显示":["开启","关闭"],
        "实况翻页预览":LivePreviewMode.allCases.map { $0.title },
        "实况标记位置":["左上","顶部居中","右上","工具栏上方","居中带长按提示"],
        "玻璃效果":["系统优先","经典折射 · 5.0"],
        "手持":["标准","左手","右手"],"快门颜色":["白色","金黄","薄荷","粉色"],
        "快门形状":["圆形","圆角方形"],"快门大小":["标准","小","大"],
        "触觉":["系统","关","轻","中","强"],"动效":["跟随系统","减弱"],
        "玻璃色调":["系统","清透","深色"],"材质厚度":["标准","轻薄","较厚"],
        "高光跟随":["关闭","轻微"],"浮动按钮":["沿用当前","全部隐藏"],
        "照片策略":["快速单帧","原色单帧","智能融合","精细融合"],
        "长曝光":["长边 1920","高分辨率"],"视频导出":["标准","高质量 HEVC"],
        "实况规格":["沿用原设置","720p","1080p","2K · 2560","4K · 3840"],
        "实况帧率":["沿用原设置","24","30","60","120"],
        "实况编码":["H.264","HEVC"],"实况画质":["高","标准","极致"],
        "快门前":["1.5 秒","0.5 秒","1 秒","2 秒","3 秒"],
        "快门后":["沿用总时长"]+(1...10).map { "\($0) 秒" },
        "实况音频":["开启","静音"],"输出":["沿用原设置","原生实况","照片和视频","仅视频"],
        "区域":["全部关闭","天空色域","人物","肤色","背景"],
        "日期印章":["关闭","白色","橙色"],"胶片边框":["关闭","白边","黑边","暖白"],
        "拼接上限":["自动","8K","12K","16K"],"模糊提示":["开启","关闭"]
    ]
    static let zones = ["阴影","中调","高光"]
    static let splitKeys = zones.flatMap { [$0+"色相",$0+"染色"] }+["高光柔化"]
    static let replaceKeys = ["选取色相","目标色相","色域宽度","替换强度","选区饱和","选区亮度"]
    static let permitted:[String:ClosedRange<Int>] = {
        var map = [String:ClosedRange<Int>]()
        for key in sections.flatMap({ $0.1 }) {
            if let options = choices[key] { map[key] = 0...(options.count-1) }
            else if ["区域曝光","区域饱和","区域冷暖","红偏移","绿偏移","蓝偏移","明暗对比"].contains(key) { map[key] = -100...100 }
            else { map[key] = 0...100 }
        }
        for key in splitKeys+replaceKeys {
            map[key] = key.hasSuffix("色相") ? 0...359 : (key.hasPrefix("选区") ? -100...100:0...100)
        }
        for h in hues { for k in ["色相","饱和度","明度"] { map[h+k] = -100...100 } }
        for c in channels { for k in ["暗部","中间调","亮部"] { map[c+k] = -40...40 } }
        for i in 0..<4 {
            map["visible\(i)"] = 0...1; map["x\(i)"] = 0...1000; map["y\(i)"] = 0...1000
        }
        return map
    }()
    var valid:Bool { values.allSatisfy { Self.permitted[$0.key]?.contains($0.value) == true } }
    subscript(_ id:String)->Int {
        get { guard let v = values[id],Self.permitted[id]?.contains(v) == true else { return 0 }; return v }
        set { guard Self.permitted[id]?.contains(newValue) == true else { return }; values[id] = newValue == 0 ? nil : newValue }
    }
    var albumHDR: Bool {
        get { self["相册 HDR 显示"] == 0 }
        set { self["相册 HDR 显示"] = newValue ? 0 : 1 }
    }
    var before:Double { [1.5,0.5,1,2,3][self["快门前"]] }
    var edge:Int { [1920,1280,1920,2560,3840][self["实况规格"]] }
    var fps:Int { [0,24,30,60,120][self["实况帧率"]] }
    var look:StudioProfile {
        var p = self; p.hiddenTools = nil; p.values = values.filter { Self.colorKeys.contains($0.key) }; return p
    }
    static let colorKeys = Set(permitted.keys.filter { k in
        !sections[0...3].flatMap({ $0.1 }).contains(k) && !sections[8].1.contains(k) && !k.hasPrefix("visible") && !k.hasPrefix("x") && !k.hasPrefix("y")
    })
    mutating func replaceLook(_ look:StudioProfile) {
        values = values.filter { !Self.colorKeys.contains($0.key) }
        values.merge(look.look.values) { _,new in new }
    }
    private static let lock = NSLock()
    private static var cache:StudioProfile = {
        if let data = UserDefaults.standard.data(forKey:"lucida.studio.v1"),
           let p = try? JSONDecoder().decode(StudioProfile.self,from:data),p.valid { return p }
        return StudioProfile()
    }()
    static func previewLook(_ look:StudioProfile) {
        // 拖动时直接更新渲染线程读取的缓存，禁止每帧编码和写入偏好设置。
        lock.lock(); cache.replaceLook(look); lock.unlock()
    }
    static func commitLook(_ look:StudioProfile) {
        var next = current
        next.replaceLook(look)
        current = next
    }
    static var current:StudioProfile {
        get { lock.lock(); defer { lock.unlock() }; return cache }
        set {
            guard newValue.valid,let data = try? JSONEncoder().encode(newValue) else { return }
            lock.lock(); cache = newValue; lock.unlock()
            UserDefaults.standard.set(data,forKey:"lucida.studio.v1")
        }
    }
    static func snapshot()->StudioProfile {
        var p = current
        let d = UserDefaults.standard
        for i in 0..<4 {
            p["visible\(i)"] = d.bool(forKey:"floating.\(i)") ? 1:0
            if let pos = d.array(forKey:"position.\(i)") as? [Double],pos.count == 2 {
                p["x\(i)"] = Int((min(0.92,max(0.08,pos[0]))*1000).rounded())
                p["y\(i)"] = Int((min(0.9,max(0.22,pos[1]))*1000).rounded())
            }
        }
        return p
    }
    func restorePositions() {
        let d = UserDefaults.standard
        for i in 0..<4 {
            d.set(self["visible\(i)"] == 1,forKey:"floating.\(i)")
            let x = self["x\(i)"],y = self["y\(i)"]
            if x > 0,y > 0 { d.set([Double(min(920,max(80,x)))/1000,Double(min(900,max(220,y)))/1000],forKey:"position.\(i)") }
            else { d.removeObject(forKey:"position.\(i)") }
        }
    }
}
