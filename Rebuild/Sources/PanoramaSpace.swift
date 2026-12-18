import UIKit
import SceneKit
import AVFoundation
import Vision

enum PanoramaPlan: Int, CaseIterable {
    case circles, anchored, frames
    var name: String {
        switch self {
        case .circles: return "① 圆圈定位（需陀螺仪）"
        case .anchored: return "② 圆圈定位＋定格照片（需陀螺仪）"
        case .frames: return "③ 空间分格＋定格照片（不用陀螺仪）"
        }
    }
}

/// R is camera-to-world, row-major. Planes use exactly the angular extent used by the stitcher.
final class PanoramaSpace: SCNView {
    private let eye = SCNNode()
    private var panels: [SCNNode] = []
    private var outlines: [SCNNode] = []
    private var targets: [Int?] = []
    private var fov = 67.0
    private var orange = false

    init() {
        super.init(frame:.zero,options:nil)
        scene = SCNScene(); backgroundColor = .clear; isOpaque = false
        isUserInteractionEnabled = false
        eye.camera = SCNCamera(); eye.camera?.projectionDirection = .vertical
        eye.camera?.zNear = 0.03; eye.camera?.zFar = 40
        scene?.rootNode.addChildNode(eye); pointOfView = eye
        preferredFramesPerSecond = 30
    }
    required init?(coder:NSCoder) { fatalError() }

    static func pose(yaw:Double, pitch:Double) -> [Float] {
        let a = Float(cos(yaw)), b = Float(sin(yaw)), c = Float(cos(pitch)), d = Float(sin(pitch))
        return [a,-b*d,-b*c, 0,c,-d, b,a*d,a*c]
    }
    static func pose(_ d: SIMD3<Double>) -> [Float] {
        pose(yaw:atan2(d.x,-d.z), pitch:asin(min(1,max(-1,d.y))))
    }
    private func transform(_ r:[Float], distance:Float) -> simd_float4x4 {
        simd_float4x4(columns: (
            SIMD4(r[0],r[3],r[6],0), SIMD4(r[1],r[4],r[7],0), SIMD4(r[2],r[5],r[8],0),
            SIMD4(-distance*r[2],-distance*r[5],-distance*r[8],1)))
    }
    func look(_ r:[Float]) { eye.simdTransform = transform(r,distance:0); setNeedsDisplay() }

    private func texture(_ image:UIImage?, ink:UIColor) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let rect = CGRect(x:0,y:0,width:216,height:288)
        return UIGraphicsImageRenderer(size:rect.size,format:fmt).image { _ in
            image?.draw(in:rect,blendMode:.normal,alpha:0.77)
            let line = UIBezierPath(rect:rect.insetBy(dx:1.6,dy:1.6))
            UIColor.black.withAlphaComponent(0.7).setStroke(); line.lineWidth = 3.2; line.stroke()
            ink.setStroke(); line.lineWidth = image == nil ? 1 : 1.9; line.stroke()
        }
    }
    private func plane(_ r:[Float], _ img:UIImage, order:Int) -> SCNNode {
        let h = CGFloat(20*tan(fov*Double.pi/360))
        let mesh = SCNPlane(width:h*0.75,height:h)
        let mat = SCNMaterial()
        mat.lightingModel = .constant; mat.diffuse.contents = img
        mat.writesToDepthBuffer = false; mat.readsFromDepthBuffer = false
        mat.blendMode = .alpha; mesh.materials = [mat]
        let node = SCNNode(geometry:mesh)
        node.simdTransform = transform(r,distance:10); node.renderingOrder = order
        scene?.rootNode.addChildNode(node)
        return node
    }
    func clear() {
        for node in panels + outlines { node.removeFromParentNode() }
        panels = []; outlines = []; targets = []
    }
    func prepare(_ guide:PanoGuide, angle:Double, framed:Bool) {
        clear(); fov = angle; orange = framed
        eye.camera?.fieldOfView = CGFloat(fov)
        if framed {
            let white = texture(nil,ink:.white)
            outlines = guide.targets.map { plane(Self.pose($0.direction), white, order:10000) }
        }
    }
    func freeze(_ jpg:Data, _ r:[Float], _ index:Int?) {
        let im = PanoStore.decode(jpg,maxW:288).map { UIImage(cgImage:$0) }
        panels.append(plane(r,texture(im,ink:orange ? .systemOrange : .systemYellow),order:panels.count+1))
        targets.append(index)
        if let i = index, outlines.indices.contains(i) { outlines[i].isHidden = true }
        setNeedsDisplay()
    }
    func undo() {
        panels.popLast()?.removeFromParentNode()
        if let i = targets.popLast() ?? nil, outlines.indices.contains(i) { outlines[i].isHidden = false }
        setNeedsDisplay()
    }
}

/// No motion services. Integrate shifts between consecutive portrait camera frames.
/// A manual frame advance is also available for flat walls, darkness and large jumps.
final class FrameTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let output = AVCaptureVideoDataOutput()
    let queue = DispatchQueue(label:"pano.visual",qos:.userInitiated)
    private let context = CIContext(options:[.cacheIntermediates:false])
    private var last: CGImage?
    private var time: Double = 0
    var moved: ((Double,Double)->Void)?
    private var matching:((CGImage)->Void)?
    private var sampled = -Double.infinity
    func match(_ block:((CGImage)->Void)?) {
        queue.async { self.matching = block }
    }
    func attach(to session:AVCaptureSession) {
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        if let c = output.connection(with:.video), c.isVideoOrientationSupported { c.videoOrientation = .portrait }
        output.setSampleBufferDelegate(self,queue:queue)
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput buffer:CMSampleBuffer,from connection:AVCaptureConnection) {
        let t = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        guard t-time > 0.065, let pb = CMSampleBufferGetImageBuffer(buffer) else { return }
        let image = CIImage(cvPixelBuffer:pb)
        let k = 256/image.extent.height
        let small = image.transformed(by:CGAffineTransform(scaleX:k,y:k))
        guard let frame = context.createCGImage(small,from:small.extent) else { return }
        if let check = matching,t-sampled > 0.45 { sampled = t; check(frame) }
        guard moved != nil else { time = t+0.25; return }
        defer { last = frame; time = t }
        guard let old = last,t-time < 0.45 else { return }
        let reg = VNTranslationalImageRegistrationRequest(targetedCGImage:frame,options:[:])
        try? VNImageRequestHandler(cgImage:old,options:[:]).perform([reg])
        guard let result = reg.results?.first as? VNImageTranslationAlignmentObservation else { return }
        let shift = result.alignmentTransform
        guard abs(shift.tx) < 64,abs(shift.ty) < 85 else { return }
        DispatchQueue.main.async { [weak self] in self?.moved?(Double(shift.tx)/256,Double(shift.ty)/256) }
    }
}
