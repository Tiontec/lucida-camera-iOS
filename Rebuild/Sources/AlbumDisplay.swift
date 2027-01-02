import AVKit
import Photos
import SwiftUI

/// A viewing preference. It never changes capture, editing, or exported files.
enum AlbumDisplay {
    static var hdr: Bool {
        get { StudioProfile.current.albumHDR }
        set {
            var profile = StudioProfile.current
            profile.albumHDR = newValue
            StudioProfile.current = profile
        }
    }

    @MainActor static func configure(_ view: UIImageView, enabled: Bool) {
        if #available(iOS 17, *) {
            view.preferredImageDynamicRange = enabled ? .high : .standard
        }
    }

    // PhotoKit first exposed these properties in the iOS 27 SDK. Older SDKs
    // use the current-version file reader below for gain-map stills.
    @MainActor static func configure(image request: PHImageRequestOptions, enabled: Bool) {
        #if compiler(>=6.4)
        if #available(iOS 17, *) {
            request.preferHDR = enabled
            request.targetHDRHeadroom = enabled ? max(1, UIScreen.main.potentialEDRHeadroom) : 1
        }
        #endif
    }

    @MainActor static func configure(livePhoto request: PHLivePhotoRequestOptions, enabled: Bool) {
        #if compiler(>=6.4)
        if #available(iOS 17, *) { request.preferHDR = enabled }
        #endif
    }

    @available(iOS 17, *)
    static func read(_ url: URL, edge: CGFloat) -> UIImage? {
        var config = UIImageReader.Configuration()
        config.prefersHighDynamicRange = true
        config.preparesImagesForDisplay = true
        config.preferredThumbnailSize = CGSize(width:edge,height:edge)
        return UIImageReader(configuration:config).image(contentsOf:url)
    }

    // Only the on-screen page may request the high-quality representation.
    // Serializing the actual decode bounds memory while swiping in large libraries.
    private static let decode = DispatchQueue(label:"lucida.album.display",qos:.userInitiated)
    private static var noRequest: (() -> Void) { {} }
    @MainActor static func request(_ asset: PHAsset, completion: @escaping (UIImage) -> Void) -> () -> Void {
        guard #available(iOS 17, *), hdr, asset.mediaType == .image,
              !asset.mediaSubtypes.contains(.photoScreenshot) else { return noRequest }
        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = true
        // Keep Photos edits. The default adjustment policy returns rendered current pixels.
        var id: PHContentEditingInputRequestID?
        var work: DispatchWorkItem?
        var cancelled = false
        let start = DispatchWorkItem {
            guard !cancelled else { return }
            id = asset.requestContentEditingInput(with:options) { input,_ in
                DispatchQueue.main.async {
                    id = nil
                    guard !cancelled,let input = input,let file = input.fullSizeImageURL,file.isFileURL else { return }
                    let operation = DispatchWorkItem {
                        autoreleasepool {
                            // Keep the Photos lease alive while decoding the temporary file.
                            let image = withExtendedLifetime(input) { read(file,edge:3000) }
                            guard let image = image,image.isHighDynamicRange else { return }
                            DispatchQueue.main.async { if !cancelled { completion(image) } }
                        }
                    }
                    work = operation
                    decode.async(execute:operation)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.24,execute:start)
        return {
            cancelled = true
            start.cancel()
            work?.cancel()
            if let id = id { asset.cancelContentEditingInputRequest(id) }
        }
    }

    @MainActor static func video(_ item: AVPlayerItem, from host:UIViewController) {
        let enabled = hdr
        let controller = AVPlayerViewController()
        func play() {
            guard host.viewIfLoaded?.window != nil,host.presentedViewController == nil else { return }
            controller.player = AVPlayer(playerItem:item)
            host.present(controller,animated:true) { controller.player?.play() }
        }
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            controller.preferredDisplayDynamicRange = enabled ? .high : .standard
            play()
            return
        }
        #endif
        guard !enabled else { play(); return }
        // Earlier AVKit has no presentation override. Ask AVFoundation's
        // built-in playback compositor to map HDR tracks to SDR (no export).
        Task {
            if let tracks = try? await item.asset.loadTracks(withMediaType:.video),
               tracks.contains(where:{ $0.hasMediaCharacteristic(.containsHDRVideo) }) {
                let sdr = (item.videoComposition?.mutableCopy() as? AVMutableVideoComposition)
                    ?? AVMutableVideoComposition(propertiesOf:item.asset)
                sdr.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
                sdr.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
                sdr.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
                item.videoComposition = sdr
            }
            play()
        }
    }
}

struct AlbumOptions: View {
    enum Destination { case browsing, model, permissions, limited }
    let limited: Bool
    let changed: () -> Void
    let open: (Destination) -> Void
    @State private var enabled = AlbumDisplay.hdr

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:10) {
                Text("澄影相册").font(.headline)
                Text("版本 " + AppInfo.version).foregroundStyle(.secondary).font(.subheadline)
                Toggle("显示完整 HDR",isOn:$enabled).font(.headline).tint(.yellow)
                    .onChange(of:enabled) { value in AlbumDisplay.hdr = value; changed() }
                Text("仅影响相册浏览，不改变拍摄和原片。照片需 iOS 17 或更高版本及支持 HDR 的屏幕。")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                row("浏览、实况与玻璃材质",.browsing)
                row("消除与扩图模型",.model)
                row("系统照片访问权限",.permissions)
                if limited { row("管理可访问的照片",.limited) }
            }.padding(18)
        }
    }
    private func row(_ name:String, _ target:Destination) -> some View {
        Button { open(target) } label: {
            Text(name).font(.body.weight(.medium)).frame(maxWidth:.infinity,minHeight:46)
                .background(Capsule().fill(.primary).opacity(0.13)).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
}

struct AlbumBrowsingPreferences: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profile = StudioProfile.current
    let changed: () -> Void
    private let browse = ["动效","实况标记位置","实况翻页预览"]
    private let material = ["玻璃色调","材质厚度","高光跟随","玻璃效果"]
    private func rows(_ names:[String]) -> some View {
        ForEach(names,id:\.self) { name in
            let options = StudioProfile.choices[name] ?? []
            Picker(name,selection:Binding(get:{profile[name]},set:{profile[name] = $0})) {
                ForEach(options.indices,id:\.self) { i in Text(options[i]).tag(i) }
            }
        }
    }
    var body: some View {
        NavigationView {
            Form {
                Section(footer:Text("轻点实况标记或长按照片仍可完整播放。")) { rows(browse) }
                Section(footer:Text("玻璃材质与相机共用。关闭玻璃或开启系统降低透明度时，部分效果不显示。")) { rows(material) }
                Button("还原以上选项") { for key in browse+material { profile[key] = 0 } }
            }.cameraForm()
            .navigationTitle("浏览、实况与玻璃材质").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("应用") {
                        var current = StudioProfile.current
                        for key in browse+material { current[key] = profile[key] }
                        StudioProfile.current = current
                        changed()
                        dismiss()
                    }
                }
            }
        }
    }
}

extension DualAlbumViewController: UIPopoverPresentationControllerDelegate {
    func adaptivePresentationStyle(for controller:UIPresentationController) -> UIModalPresentationStyle { .none }
    func adaptivePresentationStyle(for controller:UIPresentationController,
                                   traitCollection:UITraitCollection) -> UIModalPresentationStyle { .none }
}

extension Notification.Name {
    static let albumRangeChanged = Notification.Name("lucida.albumRangeChanged")
}
