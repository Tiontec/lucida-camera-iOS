import UIKit
import MetalKit
import AVFoundation

struct TourPoint:Codable {
    var yaw:Float,pitch:Float,fov:Float
    var title:String
    var picture:String?
    var destination:String?
    static func url(_ id:String)->URL { PanoStore.shared.sphereURL(id).deletingPathExtension().appendingPathExtension("tour.json") }
    static func load(_ id:String)->[TourPoint] {
        guard let data = try? Data(contentsOf:url(id)),let points = try? JSONDecoder().decode([TourPoint].self,from:data) else { return [] }
        return points
    }
    static func save(_ points:[TourPoint],_ id:String)throws {
        guard points.count <= 32 else { throw PlanError("每个全景可添加 32 个导览点。") }
        try JSONEncoder().encode(points).write(to:url(id),options:.atomic)
    }
    static func web(_ points:[TourPoint],_ id:String)throws -> URL {
        let data = try PanoStore.shared.readPanorama(id).0
        guard let cg = PanoStore.decode(data,maxW:4096),let jpg = UIImage(cgImage:cg).jpegData(compressionQuality:0.93) else { throw PlanError("无法读取全景图") }
        let file = AlbumMedia.temp("html")
        let publicPoints = points.map { point -> TourPoint in
            var value = point; value.destination = nil; return value
        }
        let page = """
        <!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><title>澄影 · 360°</title>
        <style>*{box-sizing:border-box}body{margin:0;background:#111;color:white;font:16px system-ui}canvas{width:100vw;height:100dvh;position:fixed;inset:0;touch-action:none}nav,aside{position:fixed;left:4%;max-width:92%;padding:12px;border-radius:18px;background:#151515c9}nav{bottom:6%;display:flex;gap:8px;overflow:auto}aside{top:7%;overflow-wrap:anywhere;pointer-events:none}button{font:inherit;color:white;background:#444;border:0;border-radius:12px;min-height:42px;padding:0 16px;white-space:nowrap}button.active{background:#ffd346;color:#161616}img{display:block;max-height:30vh;max-width:72vw;margin-top:10px;border-radius:10px}img[hidden]{display:none}</style>
        <canvas></canvas><aside><span>拖动画面环顾四周</span><img hidden alt="导览图片"></aside><nav></nav>
        <script>
        const marks=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob('\(try JSONEncoder().encode(publicPoints).base64EncodedString())'),c=>c.charCodeAt(0))));
        const find=s=>document.querySelector(s),can=find('canvas'),ctx=can.getContext('2d'),im=new Image(),pi=Math.PI;
        let yaw=0,pitch=0,fov=75,map,pend=false,drag;
        function draw(){
          pend=false;if(!map)return;
          const w=can.width,h=can.height,t=Math.tan(fov*pi/360)*2/h,cp=Math.cos(pitch),sp=Math.sin(pitch),img=ctx.createImageData(w,h),out=img.data,src=map.data;
          for(let j=0;j<h;j++){
            const b=(h/2-j)*t,z=cp-b*sp,y=sp+b*cp;
            for(let i=0;i<w;i++){
              const a=(i-w/2)*t,lon=Math.atan2(a,z)+yaw,lat=Math.atan2(y,Math.sqrt(a*a+z*z));
              let u=lon/(2*pi)+.5;u-=Math.floor(u);
              const x=Math.floor(u*map.width),v=Math.min(map.height-1,Math.floor((.5-lat/pi)*map.height)),p=4*(v*map.width+x),d=4*(j*w+i);
              out[d]=src[p];out[d+1]=src[p+1];out[d+2]=src[p+2];out[d+3]=255;
            }
          }
          ctx.putImageData(img,0,0);
        }
        function request(){if(!pend){pend=true;requestAnimationFrame(draw)}}
        function resize(){const k=Math.min(1,960/Math.max(innerWidth,innerHeight));can.width=innerWidth*k;can.height=innerHeight*k;request()}
        onresize=resize;resize();
        im.onload=()=>{const tmp=document.createElement('canvas');tmp.width=im.width;tmp.height=im.height;const c=tmp.getContext('2d');c.drawImage(im,0,0);map=c.getImageData(0,0,im.width,im.height);request()};
        im.src='data:image/jpeg;base64,\(jpg.base64EncodedString())';
        can.onpointerdown=e=>{can.setPointerCapture(e.pointerId);drag=[e.clientX,e.clientY,yaw,pitch]};
        can.onpointermove=e=>{if(!drag)return;const k=fov*pi/180/innerHeight;yaw=drag[2]-(e.clientX-drag[0])*k;pitch=Math.min(pi/2,Math.max(-pi/2,drag[3]+(e.clientY-drag[1])*k));request()};
        can.onpointerup=can.onpointercancel=()=>{drag=null};
        function zoom(d){fov=Math.max(5,Math.min(160,fov+d));request()}
        can.onwheel=e=>zoom(e.deltaY*.05);
        function button(name,fn){const b=document.createElement('button');b.textContent=name;b.onclick=fn;find('nav').append(b);return b}
        button('＋',()=>zoom(-10));button('−',()=>zoom(10));
        marks.forEach((m,i)=>{const b=button(String(i+1)+' · '+m.title,()=>{
          ({yaw,pitch,fov}=m);document.querySelectorAll('button').forEach(t=>t.classList.remove('active'));b.classList.add('active');
          find('span').textContent=m.title;const img=find('img');img.hidden=!m.picture;if(m.picture)img.src='data:image/jpeg;base64,'+m.picture;request();
        });if(i===0)b.click()});
        </script></html>
        """
        try page.write(to:file,atomically:true,encoding:.utf8)
        return file
    }
    static func frames(_ points:[TourPoint],width:Float)->[PanoUniforms] {
        var output = [PanoUniforms]()
        for (a,b) in zip(points,points.dropFirst()) {
            let arc = atan2f(sinf(b.yaw-a.yaw),cosf(b.yaw-a.yaw))
            for i in 0..<60 {
                let t = Float(i)/59,f = t*t*(3-2*t)
                output.append(PanoViewerViewController.projection(size:CGSize(width:1920,height:1080),yaw:a.yaw+arc*f,pitch:a.pitch+(b.pitch-a.pitch)*f,fov:a.fov+(b.fov-a.fov)*f,texW:width))
            }
        }
        return output
    }
    static func render(_ frames:[PanoUniforms],_ queue:MTLCommandQueue,_ pipeline:MTLRenderPipelineState,_ tex:MTLTexture,_ sampler:MTLSamplerState,progress:(Int)->Bool)throws -> URL {
        let file = AlbumMedia.temp("mp4")
        let writer = try AVAssetWriter(outputURL:file,fileType:.mp4)
        var complete = false
        defer { if !complete { if writer.status == .writing { writer.cancelWriting() }; try? FileManager.default.removeItem(at:file) } }
        let input = AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:1920,AVVideoHeightKey:1080])
        let attrs:[String:Any] = [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:1920,kCVPixelBufferHeightKey as String:1080,kCVPixelBufferMetalCompatibilityKey as String:true]
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:attrs)
        let failed = PlanError("视频导出失败，请检查剩余空间。")
        guard writer.canAdd(input) else { throw failed }
        writer.add(input)
        guard writer.startWriting() else { throw failed }
        writer.startSession(atSourceTime:.zero)
        var cache:CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil,nil,queue.device,nil,&cache) == kCVReturnSuccess,
              let pool = adapter.pixelBufferPool,let cache = cache else { throw failed }
        for (i,frame) in frames.enumerated() {
            guard progress(i*100/frames.count) else { throw PlanError("已取消导出") }
            let deadline = Date().addingTimeInterval(15)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing,Date() < deadline else { throw failed }
                Thread.sleep(forTimeInterval:0.008)
            }
            try autoreleasepool {
                var pixel:CVPixelBuffer?,cv:CVMetalTexture?
                guard CVPixelBufferPoolCreatePixelBuffer(nil,pool,&pixel) == kCVReturnSuccess,let pixel = pixel,
                      CVMetalTextureCacheCreateTextureFromImage(nil,cache,pixel,nil,.bgra8Unorm,1920,1080,0,&cv) == kCVReturnSuccess,
                      let cv = cv,let target = CVMetalTextureGetTexture(cv) else { throw failed }
                let rp = MTLRenderPassDescriptor()
                rp.colorAttachments[0].texture = target; rp.colorAttachments[0].storeAction = .store
                guard let cb = queue.makeCommandBuffer(),let enc = cb.makeRenderCommandEncoder(descriptor:rp) else { throw failed }
                var u = frame
                enc.setRenderPipelineState(pipeline)
                enc.setFragmentBytes(&u,length:MemoryLayout<PanoUniforms>.stride,index:0)
                enc.setFragmentTexture(tex,index:0); enc.setFragmentSamplerState(sampler,index:0)
                enc.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
                enc.endEncoding(); cb.commit(); cb.waitUntilCompleted()
                withExtendedLifetime(cv) {}
                guard cb.status == .completed,adapter.append(pixel,withPresentationTime:CMTime(value:Int64(i),timescale:30)) else { throw failed }
            }
        }
        input.markAsFinished()
        let wait = DispatchSemaphore(value:0)
        writer.finishWriting { wait.signal() }
        guard wait.wait(timeout:.now()+60) == .success,writer.status == .completed else { throw failed }
        complete = true; return file
    }
}
