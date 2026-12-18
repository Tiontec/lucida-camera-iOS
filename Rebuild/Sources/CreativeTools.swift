import SwiftUI
import CoreImage
import AVFoundation

struct FileShare:UIViewControllerRepresentable {
    let items:[Any]
    func makeUIViewController(context:Context)->UIActivityViewController {
        UIActivityViewController(activityItems:items,applicationActivities:nil)
    }
    func updateUIViewController(_ controller:UIActivityViewController,context:Context) {}
}

extension UIViewController {
    func toolsMenu(_ name:String,_ note:String? = nil,options:[(String,()->Void)]) {
        let menu = UIAlertController(title:name,message:note,preferredStyle:.actionSheet)
        for (label,action) in options {
            menu.addAction(UIAlertAction(title:label,style:.default) { _ in action() })
        }
        menu.addAction(UIAlertAction(title:"取消",style:.cancel))
        menu.popoverPresentationController?.sourceView = view
        menu.popoverPresentationController?.sourceRect = CGRect(x:view.bounds.midX,y:view.bounds.midY,width:1,height:1)
        present(menu,animated:true)
    }
    func shareResult(_ file:URL) {
        let share = UIActivityViewController(activityItems:[file],applicationActivities:nil)
        share.completionWithItemsHandler = { _,_,_,_ in try? FileManager.default.removeItem(at:file) }
        share.popoverPresentationController?.sourceView = view
        present(share,animated:true)
    }
    func showTools<V:View>(_ page:V) {
        let vc = UIHostingController(rootView:page.preferredColorScheme(.dark).tint(.yellow))
        present(vc,animated:true)
    }
    func work<T>(_ title:String,job:@escaping () async throws->T,done:@escaping (T)->Void) {
        let box = UIAlertController(title:title,message:"正在处理…",preferredStyle:.alert)
        present(box,animated:true) {
            Task {
                let result = await Task.detached(priority:.userInitiated) { ()->Result<T,Error> in
                    do { return .success(try await job()) } catch { return .failure(error) }
                }.value
                box.dismiss(animated:true) {
                    switch result {
                    case .success(let value): done(value)
                    case .failure(let error): self.panoAlert("处理失败",error.localizedDescription)
                    }
                }
            }
        }
    }
}

struct ColorDropper:View {
    let photo:UIImage,source:UIImage
    @Binding var draft:StudioProfile
    @State private var point:CGPoint?
    @State private var picked:Color = .white
    var body:some View {
        GeometryReader { proxy in
            let rect = AVMakeRect(aspectRatio:photo.size,insideRect:CGRect(origin:.zero,size:proxy.size))
            ZStack {
                Image(uiImage:photo).resizable().scaledToFit().frame(width:proxy.size.width,height:proxy.size.height)
                if let pt = point {
                    Circle().fill(picked).overlay(Circle().stroke(.white,lineWidth:2)).frame(width:22,height:22).position(pt)
                }
            }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onEnded { event in
                let p = event.location
                guard rect.contains(p),let cg = source.cgImage else { return }
                let x = CGFloat(cg.width)*(p.x-rect.minX)/rect.width
                let y = CGFloat(cg.height)*(p.y-rect.minY)/rect.height
                guard let crop = cg.cropping(to:CGRect(x:x.rounded(.down),y:y.rounded(.down),width:1,height:1)),
                      let rgba = PanoStore.rgbaBytes(crop),rgba.count >= 4 else { return }
                let c = UIColor(red:CGFloat(rgba[0])/255,green:CGFloat(rgba[1])/255,blue:CGFloat(rgba[2])/255,alpha:1)
                var h:CGFloat = 0
                c.getHue(&h,saturation:nil,brightness:nil,alpha:nil)
                draft["选取色相"] = min(359,Int(h*360))
                if draft["色域宽度"] == 0 { draft["色域宽度"] = 22 }
                if draft["替换强度"] == 0 { draft["目标色相"] = draft["选取色相"] }
                point = p; picked = Color(uiColor:c)
            })
        }
    }
}

enum RGBScope {
    static func draw(_ cg:CGImage)->UIImage? {
        guard let small = ImageGuide.scaled(cg,width:192,height:112),let p = PanoStore.rgbaBytes(small) else { return nil }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size:CGSize(width:576,height:160),format:fmt).image { ctx in
            let c = ctx.cgContext
            c.setFillColor(UIColor.black.cgColor); c.fill(CGRect(x:0,y:0,width:576,height:160))
            c.setBlendMode(.plusLighter)
            for y in [0,40,80,120,159] {
                c.setFillColor(UIColor(white:0.3,alpha:1).cgColor)
                c.fill(CGRect(x:0,y:y,width:576,height:1))
            }
            for (k,color) in [UIColor.red,UIColor.green,UIColor.blue].enumerated() {
                c.setFillColor(color.withAlphaComponent(0.22).cgColor)
                for i in 0..<(192*112) {
                    let row = 158-Int(p[4*i+k])*158/255
                    c.fill(CGRect(x:i%192+192*k,y:row,width:1,height:2))
                }
            }
        }
    }
}

struct ColorHistoryBar:View {
    @Binding var draft:StudioProfile
    let image:UIImage?
    @State private var previous:StudioProfile?
    @State private var past = [StudioProfile]()
    @State private var future = [StudioProfile]()
    @State private var last = Date.distantPast
    @State private var scope = false
    @State private var waveform:UIImage?
    var body:some View {
        VStack(spacing:3) {
            HStack {
                Button("撤销") {
                    guard let p = past.popLast() else { return }
                    future.append(draft.look); previous = p; draft.replaceLook(p); last = .distantPast
                }.disabled(past.isEmpty)
                Spacer()
                Button(scope ? "收起波形":"RGB 波形") { scope.toggle() }.disabled(image == nil)
                Spacer()
                Button("重做") {
                    guard let p = future.popLast() else { return }
                    past.append(draft.look); previous = p; draft.replaceLook(p); last = .distantPast
                }.disabled(future.isEmpty)
            }.font(.subheadline).padding(.horizontal,24).frame(height:38)
            if scope,let chart = waveform { Image(uiImage:chart).resizable().scaledToFit().frame(height:74) }
        }
        .onAppear { previous = draft.look }
        .onChange(of:draft.look) { next in
            if let p = previous,p != next {
                if Date().timeIntervalSince(last)>0.4 || past.isEmpty { past = Array((past+[p]).suffix(100)) }
                last = Date(); future.removeAll()
            }
            previous = next
        }
        .task(id:scope ? image:nil) {
            guard scope,let cg = image?.cgImage else { return }
            let result = await Task.detached { RGBScope.draw(cg) }.value
            if !Task.isCancelled { waveform = result }
        }
    }
}

private struct LookTile:View {
    let image:UIImage?,look:StudioProfile
    @State private var rendered:UIImage?
    var body:some View {
        Group {
            if let v = rendered ?? image { Image(uiImage:v).resizable().scaledToFit() }
            else { Image(systemName:"paintpalette") }
        }.frame(width:112,height:110).task(id:look) {
            guard let cg = image?.cgImage else { return }
            rendered = await Task.detached { StudioColor.preview(cg,look) }.value
        }
    }
}
struct LookLibrary:View {
    @Binding var draft:StudioProfile
    let source:UIImage?,scope:String
    private var key:String { "lucida.looks."+scope }
    @State private var variants = [StudioProfile]()
    @State private var selection = Set<String>()
    @State private var pasted = false
    @State private var file:URL?
    @State private var sharing = false
    @State private var generating = false
    @State private var failure = ""
    private static var copied = [String:Int]()
    var body:some View {
        Section("本机版本 · 最近 12 份") {
            Button("保存当前调色版本") {
                variants = Array((variants+[draft.look]).suffix(12))
                UserDefaults.standard.set(try? JSONEncoder().encode(variants),forKey:key)
            }.onAppear {
                if let d = UserDefaults.standard.data(forKey:key),let a = try? JSONDecoder().decode([StudioProfile].self,from:d) {
                    variants = a.filter { $0.valid }
                }
                selection = Set(draft.look.values.keys)
            }
            ScrollView(.horizontal) {
                LazyHStack {
                    ForEach(variants.indices,id:\.self) { i in
                        Button { draft.replaceLook(variants[i]) } label:{
                            VStack { LookTile(image:source,look:variants[i]); Text("版本 \(i+1)") }
                        }.buttonStyle(.borderless)
                    }
                }
            }
            Button(generating ? "正在生成…":"导出高级色彩 LUT · 33³ .cube") {
                generating = true
                let look = draft.look
                Task {
                    defer { generating = false }
                    do {
                        file = try await Task.detached {
                            let f = AlbumMedia.temp("cube")
                            try StudioCube(look).cubeText().write(to:f,atomically:true,encoding:.utf8)
                            return f
                        }.value
                        sharing = true
                    } catch { failure = error.localizedDescription }
                }
            }.disabled(generating).sheet(isPresented:$sharing,onDismiss:{
                if let url = file { try? FileManager.default.removeItem(at:url) }; file = nil
            }) { if let f = file { FileShare(items:[f]) } }
            if !failure.isEmpty { Text(failure) }
        }
        Section("按参数复制") {
            Button(pasted ? "已复制，点此重新复制":"复制已选参数") {
                Self.copied = Dictionary(uniqueKeysWithValues:selection.map { ($0,draft[$0]) }); pasted = true
            }.disabled(selection.isEmpty)
            Button("粘贴已复制参数") { for (k,v) in Self.copied { draft[k] = v } }.disabled(Self.copied.isEmpty)
            ForEach(draft.look.values.keys.sorted(),id:\.self) { key in
                Toggle("\(key)  \(draft[key])",isOn:Binding(get:{selection.contains(key)},set:{ on in
                    if on { selection.insert(key) } else { selection.remove(key) }
                }))
            }
        }
    }
}
