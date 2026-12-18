import AVFoundation
import Vision
import UIKit
import PhotosUI
import MapKit
import os

final class CaptureMeter {
    private let lock = NSLock()
    private var start = 0.0,preview = 0,record = 0,input = 0
    private var status = ""
    private var live = ""
    private var bitrate = 0.0
    private var measured = false
    private var displayedFPS = 0
    var compactText: String {
        lock.lock()
        let fps = displayedFPS, rate = bitrate
        lock.unlock()
        let bytes = (try? FileManager.default.temporaryDirectory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        let space = rate > 0 ? "\(Int(Double(bytes) * 8 / rate / 60)) 分" : String(format:"%.1f GB",Double(bytes) / 1e9)
        return "\(fps) fps  ·  \(space)"
    }
    var text:String {
        lock.lock(); defer { lock.unlock() }
        let free = (try? FileManager.default.temporaryDirectory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        let storage = bitrate > 0 ? String(format:"估余 %.0f 分钟",Double(free)*8/bitrate/60) : "等待码率"
        let heat = ["正常","温热","较热","过热"][min(3,ProcessInfo.processInfo.thermalState.rawValue)]
        var mem = mach_task_basic_info()
        var n = mach_msg_type_number_t(MemoryLayout.size(ofValue:mem)/4)
        let result = withUnsafeMutablePointer(to:&mem) {
            $0.withMemoryRebound(to:integer_t.self,capacity:Int(n)) {
                task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&n)
            }
        }
        let used = result == KERN_SUCCESS ? "\(mem.resident_size/1048576) MB" : "—"
        return status+"\n"+live+"\n内存 \(used) · \(heat) · "+storage
    }
    func tick(_ time:Double,expected:Int,drew:Bool,wrote:Bool,encoder:LiveEncoder?,estimate:Double) {
        if start == 0 || time-start > 4 || time < start { start = time; input = 0; preview = 0; record = 0 }
        input += 1; if drew { preview += 1 }; if wrote { record += 1 }
        let dt = time-start
        guard dt >= 1 else { return }
        let target = max(1,Double(expected)*dt)
        let dropped = max(0,100*(1-Double(record > 0 ? record:input)/target))
        let line = String(format:"取景 %.1f · 录制 %.1f fps · 估丢 %.1f%%",Double(preview)/dt,Double(record)/dt,dropped)
        let info = encoder?.metrics ?? ("实况未缓存",0.0)
        lock.lock()
        displayedFPS = Int((Double(record > 0 ? record : preview) / dt).rounded())
        status = line; live = info.0
        bitrate = info.1 > 0 ? info.1:estimate
        lock.unlock()
        start = time; input = 0; preview = 0; record = 0
    }
}

enum ImageGuide {
    static func scaled(_ cg:CGImage,width:Int,height:Int)->CGImage? {
        let size = CGSize(width:width,height:height)
        let bounds = CGRect(origin:.zero,size:size)
        let k = max(size.width/CGFloat(cg.width),size.height/CGFloat(cg.height))
        var img = CIImage(cgImage:cg).transformed(by:CGAffineTransform(scaleX:k,y:k))
        img = img.transformed(by:CGAffineTransform(translationX:(size.width-img.extent.width)/2,y:(size.height-img.extent.height)/2))
        return StudioColor.context.createCGImage(img,from:bounds)
    }
    static func shift(_ a:CGImage,_ b:CGImage)->CGPoint? {
        guard let ref = scaled(a,width:180,height:240),let frame = scaled(b,width:180,height:240) else { return nil }
        let req = VNTranslationalImageRegistrationRequest(targetedCGImage:ref,options:[:])
        do { try VNImageRequestHandler(cgImage:frame,options:[:]).perform([req]) } catch { return nil }
        guard let match = req.results?.first as? VNImageTranslationAlignmentObservation else { return nil }
        let transform = match.alignmentTransform
        guard abs(transform.tx) < 60,abs(transform.ty) < 80,
              let lhs = PanoStore.rgbaBytes(ref),let rhs = PanoStore.rgbaBytes(frame) else { return nil }
        // Check the correspondence before telling a user they are lined up.
        var score = 0.0, energy = 0.0, other = 0.0
        for y in stride(from:4,to:236,by:4) {
            for x in stride(from:4,to:176,by:4) {
                let xx = x+Int(transform.tx.rounded()),yy = y-Int(transform.ty.rounded())
                if xx < 4 || yy < 4 || xx >= 176 || yy >= 236 { continue }
                let i = (y*180+x)*4+1,j = (yy*180+xx)*4+1
                let u = Double(lhs[i])-Double(lhs[i-12])
                let v = Double(rhs[j])-Double(rhs[j-12])
                score += u*v; energy += u*u; other += v*v
            }
        }
        guard score > 0.15*sqrt(energy*other),energy > 1000 else { return nil }
        return CGPoint(x:transform.tx/180,y:transform.ty/240)
    }
    static func sharpness(_ cg:CGImage)->Double {
        guard let image = scaled(cg,width:180,height:240),let bytes = PanoStore.rgbaBytes(image) else { return 0 }
        var sum = 0.0
        for i in stride(from:724,to:bytes.count-724,by:12) {
            let h = abs(Int(bytes[i+4])+Int(bytes[i-4])-2*Int(bytes[i]))
            let v = abs(Int(bytes[i+720])+Int(bytes[i-720])-2*Int(bytes[i]))
            sum += Double(h+v)
        }
        return sum*12/Double(bytes.count)
    }
}

final class RepeatOverlay:NSObject,PHPickerViewControllerDelegate {
    let image = UIImageView()
    let hint = UILabel()
    var snapshot:(()->UIImage?)?
    private var timer:Timer?
    private var pending = false
    private var steady = 0
    var armed = false { didSet { steady = 0 } }
    var exportFrame:(()->CGImage?)?
    var onAligned:(()->Void)?
    var id:String?
    var place:CLLocation?
    var mm:Int?
    private var epoch = 0
    override init() {
        super.init()
        image.contentMode = .scaleAspectFill; image.clipsToBounds = true; image.alpha = 0.35
        hint.textColor = .systemYellow; hint.backgroundColor = .black.withAlphaComponent(0.6)
        hint.textAlignment = .center; hint.font = .preferredFont(forTextStyle:.caption1)
    }
    func choose(_ vc:UIViewController) {
        var cfg = PHPickerConfiguration(photoLibrary:.shared()); cfg.filter = .images; cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration:cfg); picker.delegate = self
        vc.present(picker,animated:true)
    }
    func stop() {
        epoch += 1; id = nil; mm = nil; place = nil; steady = 0; armed = false
        timer?.invalidate(); timer = nil; image.image = nil; hint.text = nil; hint.isHidden = true
    }
    deinit { timer?.invalidate() }
    func picker(_ picker:PHPickerViewController,didFinishPicking results:[PHPickerResult]) {
        picker.dismiss(animated:true)
        let assetID = results.first?.assetIdentifier
        results.first?.itemProvider.loadDataRepresentation(forTypeIdentifier:"public.image") { [weak self] bytes,_ in
            guard let bytes = bytes,let cg = PanoStore.decode(bytes,maxW:1200) else { return }
            var focal:Int?
            if let s = CGImageSourceCreateWithData(bytes as CFData,nil),
               let props = CGImageSourceCopyPropertiesAtIndex(s,0,nil) as? [CFString:Any],
               let exif = props[kCGImagePropertyExifDictionary] as? [CFString:Any] {
                focal = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Int
            }
            let lens = focal
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.stop(); self.id = assetID; self.mm = lens
                if let key = assetID {
                    self.place = PHAsset.fetchAssets(withLocalIdentifiers:[key],options:nil).firstObject?.location
                    self.mm = LensInfo.read(key)?.mm ?? lens
                }
                self.image.image = UIImage(cgImage:cg); self.hint.isHidden = false
                self.timer = Timer.scheduledTimer(withTimeInterval:0.5,repeats:true) { [weak self] _ in self?.sample() }
            }
        }
    }
    func openMap() {
        guard let coordinate = place?.coordinate else { return }
        let item = MKMapItem(placemark:MKPlacemark(coordinate:coordinate))
        item.name = "参考照片拍摄地点"; item.openInMaps()
    }
    func compare(_ host:UIViewController,movie:Bool) {
        guard let a = image.image?.cgImage,let b = exportFrame?() ?? snapshot?()?.cgImage else { host.panoAlert("无法对比","请先选择参考照片并回到取景。"); return }
        host.work("生成前后对比") {
            let first = CIImage(cgImage:a),box = first.extent
            let next = FrameMovie.fit(CIImage(cgImage:b),in:box)
            if movie {
                return try FrameMovie.write(count:90,fps:30) { i in
                    let t = min(1,max(0,Double(i-15)/60))
                    return first.applyingFilter("CIDissolveTransition",parameters:[kCIInputTargetImageKey:next,kCIInputTimeKey:t])
                }
            }
            let result = next.cropped(to:CGRect(x:box.midX,y:0,width:box.width/2,height:box.height)).composited(over:first)
            let file = AlbumMedia.temp("jpg")
            try StudioColor.context.writeJPEGRepresentation(of:result,to:file,colorSpace:CGColorSpaceCreateDeviceRGB())
            return file
        } done: { host.shareResult($0) }
    }
    private func sample() {
        guard !pending,let a = image.image?.cgImage,let b = snapshot?()?.cgImage else { return }
        pending = true
        let token = epoch
        DispatchQueue.global(qos:.utility).async {
            let delta = ImageGuide.shift(a,b)
            DispatchQueue.main.async {
                self.pending = false
                guard token == self.epoch else { return }
                guard let d = delta else { self.steady = 0; self.hint.text = "请参照叠影靠近原构图"; return }
                let dist = max(abs(d.x),abs(d.y))
                if dist < 0.025 {
                    self.steady += 1
                    self.hint.text = self.armed ? "对齐中 · \(min(3,self.steady))/3":"已对齐 · 可拍摄"
                    if self.armed && self.steady >= 3 { self.armed = false; self.onAligned?() }
                }
                else { self.steady = 0; self.hint.text = abs(d.x) > abs(d.y) ? (d.x > 0 ? "向右 →":"← 向左") : (d.y > 0 ? "↑ 向上":"↓ 向下"); self.hint.text = (self.hint.text ?? "") + String(format:" · 偏移约 %.1f%%",dist*100) }
            }
        }
    }
}
