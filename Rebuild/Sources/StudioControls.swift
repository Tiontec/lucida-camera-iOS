import SwiftUI
import PhotosUI
import AVFoundation
import VideoToolbox

extension StudioProfile {
    var shutterColor:UIColor { [.white,.systemYellow,.systemMint,.systemPink][self["快门颜色"]] }
    var diameter:CGFloat { [62,52,68][self["快门大小"]] }
    var reduced:Bool { self["动效"] == 1 || UIAccessibility.isReduceMotionEnabled }
    func feedback() {
        let i = self["触觉"]
        if i == 1 { return }
        let h = UIImpactFeedbackGenerator(style:[.medium,.light,.light,.medium,.heavy][i])
        if i == 0 { h.impactOccurred() } else { h.impactOccurred(intensity:[1,0,0.35,0.65,1][i]) }
    }
    func material(liquid:Bool,interactive:Bool = false,tint:UIColor? = nil)->UIVisualEffect {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*),liquid {
            let effect = UIGlassEffect(style:self["玻璃色调"] == 1 ? .clear:.regular)
            effect.isInteractive = interactive
            effect.tintColor = tint ?? (self["玻璃色调"] == 2 ? UIColor.black.withAlphaComponent(0.22) : nil)
            return effect
        }
        #endif
        let styles:[UIBlurEffect.Style] = [.systemThinMaterialDark,.systemUltraThinMaterialDark,.systemThickMaterialDark]
        return UIBlurEffect(style:styles[self["材质厚度"]])
    }
}

private struct MaterialSample:UIViewRepresentable {
    let draft:StudioProfile
    func makeUIView(context:Context)->UIVisualEffectView { UIVisualEffectView() }
    func updateUIView(_ view:UIVisualEffectView,context:Context) {
        let active = !UIAccessibility.isReduceTransparencyEnabled && DualSettings.shared.glass && dualPanelTheme == .glass
        view.effect = active ? draft.material(liquid:dualGlassStyle == .liquid && draft["玻璃效果"] == 0):nil
        view.backgroundColor = active ? nil:UIColor(white:0.14,alpha:1)
    }
}

struct PhotoChooser:UIViewControllerRepresentable {
    let selected:(UIImage)->Void
    func makeCoordinator()->Delegate { Delegate(selected) }
    func makeUIViewController(context:Context)->PHPickerViewController {
        var options = PHPickerConfiguration()
        options.filter = .images; options.selectionLimit = 1
        let picker = PHPickerViewController(configuration:options)
        picker.delegate = context.coordinator; return picker
    }
    func updateUIViewController(_ vc:PHPickerViewController,context:Context) {}
    final class Delegate:NSObject,PHPickerViewControllerDelegate {
        let done:(UIImage)->Void
        init(_ f:@escaping (UIImage)->Void) { done = f }
        func picker(_ picker:PHPickerViewController,didFinishPicking results:[PHPickerResult]) {
            picker.dismiss(animated:true)
            guard let provider = results.first?.itemProvider else { return }
            provider.loadObject(ofClass:UIImage.self) { obj,_ in
                if let image = obj as? UIImage { DispatchQueue.main.async { self.done(image) } }
            }
        }
    }
}

private struct StudioForm:View {
    let scope:String
    let shutter: ((StudioProfile) -> Void)?
    init(draft:StudioProfile,image:UIImage?,colorOnly:Bool,scope:String,shutter:((StudioProfile)->Void)? = nil,complete:@escaping (StudioProfile?)->Void) {
        _draft = State(initialValue:draft); self.image = image; self.colorOnly = colorOnly; self.complete = complete; self.scope = scope; self.shutter = shutter
    }
    @State var draft:StudioProfile
    let image:UIImage?
    let colorOnly:Bool
    let complete:(StudioProfile?)->Void
    @State private var section = 0
    @State private var hue = 0
    @State private var channel = 0
    @State private var picking = false
    @State private var reset = false
    @State private var rendered:UIImage?
    @State private var notice = ""
    private var names:[String] { StudioProfile.sections.map { $0.0 } + ["HSL","曲线","工具显示","色彩分级","吸管与颜色替换","调色版本与 LUT"] }
    private var sections:[Int] { colorOnly ? [4,5,6,7,9,10,12,13,14] : [0,1,2,3,4,5,6,7,9,10,12,13,14,11,8] }
    private var current:Int { sections[section] }
    private var fields:[String] {
        if current == 9 { return ["色相","饱和度","明度"].map { StudioProfile.hues[hue]+$0 } }
        if current == 10 { return ["暗部","中间调","亮部"].map { StudioProfile.channels[channel]+$0 } }
        if current == 12 { return StudioProfile.splitKeys }
        if current == 13 { return StudioProfile.replaceKeys }
        if current >= 11 { return [] }
        return StudioProfile.sections[current].1
    }
    private var hint:String {
        switch current {
        case 0: return "标准与右手模式的工具在右侧，左手模式镜像排列底栏和未拖动的浮钮。取景器点「方案」可切换极简模式，双指轻点恢复。\n实况翻页默认以拍照帧为中心静音播放 1 秒。系统短预览由 iOS 决定片段。轻点实况标记或长按照片仍可完整播放。"
        case 1:
            if UIAccessibility.isReduceTransparencyEnabled { return "系统已开启降低透明度，使用实色背景。" }
            if !DualSettings.shared.glass || dualPanelTheme != .glass { return "当前使用平面样式，在界面风格中开启玻璃后生效。" }
            if draft["玻璃效果"] == 1 && dualGlassStyle == .liquid { return "预览仅显示底层材质。应用后，经典折射会在取景控件与设置页标题上显示；只在本机处理。" }
            return dualNativeGlassAvailable && dualGlassStyle == .liquid ? "正在使用系统液态玻璃，可更改色调。折射和模糊由 iOS 调整。" : "正在使用系统毛玻璃，可调节材质厚度。液态玻璃色调需要 iOS 26 和液态玻璃样式。"
        case 2: return "智能与精细使用多帧配准，适合静止场景。实况优先单帧。原色单帧保留相机原始色彩，非 RAW。"
        case 3: return "上限受镜头、设备和温度影响。120 fps 仅用于支持的单摄视频回溯。高帧率、长时段或超高清请用视频输出。"
        case 6: return "天空和肤色按颜色近似选取。人物和背景在相册静态图中用 Vision 分割。"
        case 7: return "参考照片只在本机分析，按亮度、对比度与颜色统计近似匹配。"
        case 8: return "大图需要足够的内存与素材分辨率。实际输出会按设备和原片调整。"
        case 10: return "固定黑白端点，调节 25%、50%、75% 三个控制点。"
        case 13: return "在预览图上轻点取色。调整目标色相与替换强度，选区亮度和饱和度可独立修改。"
        case 14: return "版本只记录高级调色参数。LUT 包含色域替换、HSL、曲线、参考色、色彩分级和高光柔化，不含空间滤镜、纹理、局部蒙版与水印。"
        case 11: return "在多功能面板中长按编辑排序。至少保留一个工具。"
        default: return "修改只在点「应用」后生效。"
        }
    }
    private func control(_ key:String)->some View {
        HStack(spacing:8) {
            field(key)
            Button { draft[key] = 0 } label: {
                Image(systemName:"arrow.counterclockwise").frame(width:32,height:40)
            }.buttonStyle(.borderless).accessibilityLabel("重置" + key).disabled(draft[key] == 0)
        }
    }
    @ViewBuilder private func field(_ key:String)->some View {
        if let options = StudioProfile.choices[key] {
            Picker(key,selection:Binding(get:{draft[key]},set:{ value in
                draft[key] = value
                if key == "触觉" { draft.feedback() }
            })) {
                ForEach(options.indices,id:\.self) { i in Text(options[i]).tag(i).disabled(!StudioLimits.supports(key,i,draft)) }
            }.pickerStyle(.menu)
        } else if let range = StudioProfile.permitted[key] {
            VStack(alignment:.leading) {
                HStack { Text(key); Spacer(); Text(String(draft[key])).monospacedDigit().foregroundColor(.secondary) }
                Slider(value:Binding(get:{Double(draft[key])},set:{draft[key] = Int($0.rounded())}),
                       in:Double(range.lowerBound)...Double(range.upperBound),step:1)
            }
        }
    }
    private var sample:some View {
        ZStack {
            Color(white:0.1)
            if let photo = rendered ?? image {
                if current == 13 { ColorDropper(photo:photo,source:image ?? photo,draft:$draft) }
                else { Image(uiImage:photo).resizable().scaledToFit() }
            }
            if current < 2 {
                HStack(spacing:20) {
                    Text("澄影").padding(.horizontal,18).padding(.vertical,12)
                        .background(MaterialSample(draft:draft)).clipShape(Capsule())
                    RoundedRectangle(cornerRadius:draft["快门形状"] == 0 ? 40:14)
                        .fill(Color(uiColor:draft.shutterColor)).frame(width:draft.diameter,height:draft.diameter)
                }
            }
        }.frame(height:150).clipped()
    }
    var body:some View {
        NavigationView {
            VStack(spacing:0) {
                HStack {
                Picker("分类",selection:$section) {
                    ForEach(sections.indices,id:\.self) { i in Text(names[sections[i]]).tag(i) }
                }.pickerStyle(.menu).padding(.vertical,4)
                if let shutter = shutter {
                    Spacer()
                    Button { shutter(draft) } label: {
                        Image(systemName:"camera.fill").foregroundColor(.black).frame(width:58,height:40).background(.yellow,in:Capsule())
                    }.accessibilityLabel("应用并拍摄")
                }
                }.padding(.horizontal,16)
                if shutter == nil || current == 13 { sample }
                if colorOnly || [4,5,6,7,9,10,12,13,14].contains(current) {
                    ColorHistoryBar(draft:$draft,image:rendered ?? image)
                }
                Form {
                    if current == 14 { LookLibrary(draft:$draft,source:image,scope:scope) }
                    Section(footer:Text(hint)) {
                        if current == 9 {
                            Picker("颜色",selection:$hue) {
                                ForEach(0..<8,id:\.self) { i in Text(StudioProfile.hues[i]).tag(i) }
                            }.pickerStyle(.segmented)
                        }
                        if current == 10 {
                            Picker("通道",selection:$channel) {
                                ForEach(0..<4,id:\.self) { i in Text(StudioProfile.channels[i]).tag(i) }
                            }.pickerStyle(.segmented)
                        }
                        if current == 7 { Button(image == nil ? "请先打开取景画面或照片":"从照片提取色彩") { picking = true }.disabled(image == nil) }
                        if current == 11 {
                            ForEach(PanelRegistry.ordered(),id:\.id) { item in
                                Toggle(item.title,isOn:Binding(get:{!(draft.hiddenTools ?? []).contains(item.id)},set:{ visible in
                                    var hidden = Set(draft.hiddenTools ?? [])
                                    if visible { hidden.remove(item.id) } else if hidden.count+1 < PanelRegistry.items.count { hidden.insert(item.id) }
                                    draft.hiddenTools = Array(hidden).sorted()
                                }))
                            }
                        }
                        ForEach(fields,id:\.self) { key in control(key) }
                    }
                    Button("还原本组默认值",role:.destructive) {
                        for k in fields { draft[k] = 0 }
                        if current == 11 { draft.hiddenTools = nil }
                    }
                    Button(colorOnly ? "清空高级调色":"恢复全部工作室默认值",role:.destructive) { reset = true }
                }.id(current).cameraForm()
            }
            .navigationTitle(colorOnly ? "高级调色":"拍摄工作室").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { complete(nil) } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("应用") {
                        if !colorOnly,let error = StudioLimits.issue(draft) { notice = error }
                        else { complete(draft) }
                    }
                }
            }
            .alert("无法应用当前组合",isPresented:Binding(get:{!notice.isEmpty},set:{_ in notice = ""})) { Button("知道了") {} } message:{ Text(notice) }
            .confirmationDialog("恢复默认值？",isPresented:$reset) { Button("恢复",role:.destructive) { draft = StudioProfile() } }
            .sheet(isPresented:$picking) {
                PhotoChooser { ref in
                    picking = false
                    if let base = image { StudioColor.match(base,ref,into:&draft) }
                }
            }
            .onChange(of:draft) { value in
                if shutter != nil { StudioProfile.previewLook(value) }
            }
            .task(id:draft) {
                guard let source = image,let cg = source.cgImage else { return }
                let look = draft.look
                if look.values.isEmpty { rendered = nil; return }
                try? await Task.sleep(nanoseconds:120_000_000)
                if Task.isCancelled { return }
                let output = await Task.detached { StudioColor.preview(cg,look) }.value
                if !Task.isCancelled { rendered = output }
            }
        }.navigationViewStyle(.stack).preferredColorScheme(.dark).tint(.yellow)
    }
}

enum StudioLimits {
    static func supports(_ key:String,_ option:Int,_ p:StudioProfile)->Bool {
        let native = dualNativeGlassAvailable && dualGlassStyle == .liquid && p["玻璃效果"] == 0
        if key == "玻璃色调" { return native }
        if key == "材质厚度" { return !native }
        if key == "实况编码",option == 1 { return VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) && AVAssetExportSession.allExportPresets().contains(AVAssetExportPresetHEVCHighestQuality) }
        if key == "实况规格",option >= 3 { return !DualSettings.shared.dualOn && ProcessInfo.processInfo.physicalMemory >= 4_000_000_000 }
        if key == "实况帧率",option == 4 { return !DualSettings.shared.dualOn && p["输出"] >= 2 && p.edge <= 1920 && has120 }
        if key == "区域",option == 2 || option == 4 { return true }
        return true
    }
    static var has120:Bool {
        let position:AVCaptureDevice.Position = DualSettings.shared.singleFront ? .front:.back
        return AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:position)?.formats.contains { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return size.width >= 1280 && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 120 }
        } ?? false
    }
    static func issue(_ p:StudioProfile)->String? {
        if p["输出"] < 2 && (p["快门后"] > 5 || p.edge > 1920 || p.fps > 60) { return "请选择「照片和视频」或「仅视频」，以保留当前时长、分辨率或帧率。" }
        for key in ["实况编码","实况规格","实况帧率"] where !supports(key,p[key],p) { return "当前镜头与输出不支持「"+key+"」，请降低规格。" }
        return nil
    }
}
extension UIViewController {
    func liveColorCard(look:StudioProfile,image:UIImage?,shutter:@escaping (StudioProfile)->Void,finish:@escaping (StudioProfile?)->Void) -> UIViewController {
        let form = StudioForm(draft:look,image:image,colorOnly:true,scope:"camera",shutter:shutter,complete:finish)
        let card = UIHostingController(rootView:form)
        card.view.backgroundColor = .clear
        return card
    }
    func studio(_ color:StudioProfile? = nil,image:UIImage?,scope:String = "camera",apply:@escaping (StudioProfile)->Void) {
        let form = StudioForm(draft:color ?? StudioProfile.snapshot(),image:image,colorOnly:color != nil,scope:scope) { [weak self] value in
            self?.dismiss(animated:true) { if let value = value { apply(value) } }
        }
        let host = UIHostingController(rootView:form)
        host.modalPresentationStyle = .pageSheet
        present(host,animated:true)
    }
}
