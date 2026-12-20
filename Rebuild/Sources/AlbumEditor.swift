import UIKit
import Photos
import AVFoundation

final class AlbumEditor: UIViewController {
    private let media: AlbumMedia
    private let action: AlbumAction
    private var plan: AlbumEditPlan
    private var history = [AlbumEditPlan](), future = [AlbumEditPlan]()
    private let canvas = UIImageView(), panel = UIStackView()
    private let indicator = UIActivityIndicatorView(style:.large)
    private let mint = UIColor(red:0.49, green:0.95, blue:0.80, alpha:1)
    private var setting = "曝光"
    private var selectedBrush = 0
    private var generation = 0
    private let originalView = UIImageView()
    private let divider = UIView()
    private var comparing = false
    private let previews = OperationQueue()
    private var undoButton: UIButton!, redoButton: UIButton!
    var saved: (() -> Void)?

    init(media: AlbumMedia, action: AlbumAction) {
        self.media = media; self.action = action; plan = media.initial
        super.init(nibName:nil, bundle:nil)
        modalPresentationStyle = .fullScreen
        previews.maxConcurrentOperationCount = 1
        previews.qualityOfService = .userInitiated
    }
    required init?(coder:NSCoder) { fatalError() }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var prefersStatusBarHidden: Bool { true }
    private var isStill: Bool { media.entry.isLive && ![AlbumAction.edit,.filter,.palette,.watermark].contains(action) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black; overrideUserInterfaceStyle = .dark
        let body = UIStackView()
        body.axis = .vertical; body.spacing = 6
        view.addSubview(body)
        body.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo:safe.topAnchor),
            body.bottomAnchor.constraint(equalTo:safe.bottomAnchor,constant:-5),
            body.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:12),
            body.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-12)
        ])
        let title = label(action.rawValue, size:17)
        let cancel = button("取消") { $0.dismiss(animated:true) }
        let save = button("另存", selected:true) { $0.saveCopy() }
        let replace = button("覆盖") { $0.saveCopy(overwrite:true) }
        replace.isEnabled = media.canOverwrite(action)
        replace.accessibilityHint = replace.isEnabled ? "保存到同一项目，可在更多里还原系统原件" : "此项目只支持另存"
        let more = button("更多") { $0.editOptions() }
        let top = UIStackView(arrangedSubviews:[cancel,title,more,replace,save])
        top.spacing = 3
        title.adjustsFontSizeToFitWidth = true; title.minimumScaleFactor = 0.6
        title.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        for control in [cancel,more,replace,save] {
            control.configuration?.contentInsets = NSDirectionalEdgeInsets(top:5,leading:6,bottom:5,trailing:6)
            control.widthAnchor.constraint(equalToConstant:52).isActive = true
        }
        top.heightAnchor.constraint(equalToConstant:42).isActive = true
        body.addArrangedSubview(top)
        canvas.contentMode = .scaleAspectFit; canvas.clipsToBounds = true
        canvas.setContentCompressionResistancePriority(.defaultLow, for:.vertical)
        canvas.setContentCompressionResistancePriority(.defaultLow, for:.horizontal)
        canvas.setContentHuggingPriority(.defaultLow, for:.vertical)
        body.addArrangedSubview(canvas)
        canvas.isUserInteractionEnabled = true
        originalView.contentMode = .scaleAspectFit
        originalView.isHidden = true; originalView.clipsToBounds = true
        divider.backgroundColor = .systemYellow; divider.isHidden = true
        canvas.addSubview(originalView); canvas.addSubview(divider)
        if action != .erase && action != .mosaic {
            canvas.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(splitComparison(_:))))
            canvas.addGestureRecognizer(UILongPressGestureRecognizer(target:self,action:#selector(holdOriginal(_:))))
        }
        if action == .erase || action == .mosaic {
            canvas.isUserInteractionEnabled = true
            let paint = UILongPressGestureRecognizer(target:self, action:#selector(draw(_:)))
            paint.numberOfTouchesRequired = 1
            let split = UIPanGestureRecognizer(target:self,action:#selector(splitComparison(_:)))
            split.minimumNumberOfTouches = 2
            canvas.addGestureRecognizer(split)
            paint.minimumPressDuration = 0
            canvas.addGestureRecognizer(paint)
        }
        if media.entry.isLive || media.entry.isVideo {
            let note = isStill ? "另存为静态照片" : (media.entry.isVideo ? "预览首帧 · 另存整段视频" : "另存为实况照片")
            body.addArrangedSubview(label(note))
        }
        undoButton = button("撤销") { $0.restore(forward:false) }
        redoButton = button("重做") { $0.restore(forward:true) }
        let restoreColor = action == .palette && media.hasOriginal
        let reset = button(restoreColor ? "还原原色" : "重置") { editor in
            editor.record(); editor.plan = editor.media.initial
            if restoreColor {
                editor.plan.studio = StudioProfile()
                editor.plan.values = ["强度":100,"浓度":100]
                editor.plan.film = Cinema.stock[0]
                editor.plan.secondGrade = nil; editor.plan.inset = nil; editor.plan.secondValues = nil
            }
            editor.refresh()
        }
        let compare = button("按住对比") { _ in }
        compare.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.comparing = true; self.canvas.image = UIImage(cgImage:self.media.preview)
        }, for:.touchDown)
        compare.addAction(UIAction { [weak self] _ in
            self?.comparing = false; self?.render()
        }, for:[.touchCancel,.touchUpInside,.touchUpOutside])
        let actions = UIStackView(arrangedSubviews:[undoButton,redoButton,reset,compare])
        actions.distribution = .fillEqually; actions.spacing = 4
        actions.heightAnchor.constraint(equalToConstant:38).isActive = true
        body.addArrangedSubview(actions)
        panel.axis = .vertical; panel.spacing = 5
        panel.cameraSurface(24,flat:UIColor(white:0.085,alpha:1))
        panel.layer.cornerRadius = 24; panel.layer.cornerCurve = .continuous
        panel.isLayoutMarginsRelativeArrangement = true
        panel.directionalLayoutMargins = NSDirectionalEdgeInsets(top:10,leading:12,bottom:10,trailing:12)
        body.addArrangedSubview(panel)
        indicator.hidesWhenStopped = true
        view.addSubview(indicator); indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.centerXAnchor.constraint(equalTo:view.centerXAnchor).isActive = true
        indicator.centerYAnchor.constraint(equalTo:canvas.centerYAnchor).isActive = true
        switch action {
        case .palette: setting = "强度"
        case .filter: setting = "浓度"
        case .mosaic: setting = "模糊程度"
        case .watermark: setting = "大小"
        case .spatial: setting = "左右"
        case .expand: setting = "扩展"
        case .erase: setting = "笔刷"
        default: break
        }
        canvas.image = UIImage(cgImage:media.preview)
        refresh()
    }

    private func label(_ name:String, size:CGFloat = 12) -> UILabel {
        let l = UILabel()
        l.text = name; l.textColor = size > 14 ? .white : .lightGray
        l.font = .systemFont(ofSize:size,weight:.medium); l.textAlignment = .center
        l.adjustsFontSizeToFitWidth = true; l.minimumScaleFactor = 0.7
        return l
    }

    private func button(_ name:String, selected:Bool = false, handler:@escaping (AlbumEditor) -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.cornerStyle = .capsule; c.title = name
        c.baseBackgroundColor = selected ? mint : UIColor(white:1,alpha:0.065)
        c.baseForegroundColor = selected ? .black : .white
        c.contentInsets = NSDirectionalEdgeInsets(top:6,leading:12,bottom:6,trailing:12)
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
            var output = input; output.font = UIFont.systemFont(ofSize:14,weight:.medium); return output
        }
        let b = UIButton(configuration:c,primaryAction:UIAction { [weak self] _ in
            if let self = self { handler(self) }
        })
        if cameraGlassEnabled && !selected {
            c.baseBackgroundColor = .clear
            b.cameraSurface(17)
        }
        b.configuration = c
        b.titleLabel?.adjustsFontSizeToFitWidth = true; b.titleLabel?.minimumScaleFactor = 0.8
        return b
    }

    private func row(_ buttons:[UIButton], height:CGFloat = 38, focus:Int? = nil) {
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        let list = UIStackView(arrangedSubviews:buttons)
        list.spacing = 6; list.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(list)
        let guide = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            scroll.heightAnchor.constraint(equalToConstant:height),
            list.heightAnchor.constraint(equalTo:scroll.frameLayoutGuide.heightAnchor),
            list.leadingAnchor.constraint(equalTo:guide.leadingAnchor),list.trailingAnchor.constraint(equalTo:guide.trailingAnchor),
            list.topAnchor.constraint(equalTo:guide.topAnchor),list.bottomAnchor.constraint(equalTo:guide.bottomAnchor)
        ])
        panel.addArrangedSubview(scroll)
        if let i = focus, buttons.indices.contains(i) {
            DispatchQueue.main.async { [weak scroll] in
                guard let scroll = scroll else { return }
                scroll.layoutIfNeeded()
                scroll.scrollRectToVisible(buttons[i].frame.insetBy(dx:-18,dy:0),animated:false)
            }
        }
    }

    private func choices(_ key:String, _ names:[String]) {
        let options = names.enumerated().map { i, name -> UIButton in
            let b = button(name, selected:Int(plan[key]) == i) { editor in
                editor.record(); editor.plan[key] = Double(i)
                if key == "风格" {
                    let p = stylePresets[i]
                    editor.plan["颜色"] = p.c/100; editor.plan["色调"] = p.t/100; editor.plan["强度"] = p.s
                }
                if key == "质感" && editor.plan["质感强度"] == 0 { editor.plan["质感强度"] = 50 }
                editor.refresh()
            }
            if key == "滤镜" {
                var config = b.configuration
                config?.image = FilterThumbs.image(FilterStore.items[i],width:64,height:42)
                config?.imagePlacement = .top; config?.imagePadding = 4; config?.cornerStyle = .medium
                b.configuration = config
            }
            return b
        }
        row(options,height:key == "滤镜" ? 78 : 38, focus:Int(plan[key]))
    }

    private func sliders(_ keys:[String]) {
        if keys.count > 1 {
            row(keys.map { key in button(key,selected:key == setting) { editor in
                editor.setting = key; editor.refresh()
            } },focus:keys.firstIndex(of:setting))
        }
        let key = setting
        let value = label("\(key)  \(Int(plan[key]))",size:14)
        value.widthAnchor.constraint(equalToConstant:105).isActive = true
        let slider = UISlider(); slider.minimumTrackTintColor = mint; slider.accessibilityLabel = key
        switch key {
        case "大小": slider.minimumValue = 50; slider.maximumValue = 160
        case "拉直": slider.minimumValue = -30; slider.maximumValue = 30
        case "笔刷": slider.minimumValue = 1; slider.maximumValue = 35
        case "扩展": slider.minimumValue = 5; slider.maximumValue = 50
        case "裁剪": slider.minimumValue = 0; slider.maximumValue = 80
        case "模糊程度": slider.minimumValue = 1; slider.maximumValue = 100
        case "曝光","亮度","对比度","饱和度","高光","阴影","自然饱和度","色温","偏色","水平","垂直","左右","上下":
            slider.minimumValue = -100; slider.maximumValue = 100
        default: slider.minimumValue = 0; slider.maximumValue = 100
        }
        slider.value = Float(plan[key])
        slider.addAction(UIAction { [weak self] _ in self?.record() },for:.touchDown)
        slider.addAction(UIAction { [weak self, weak slider] _ in
            guard let self = self, let slider = slider else { return }
            self.plan[key] = Double(slider.value.rounded())
            value.text = "\(key)  \(Int(self.plan[key]))"
            if key == "扩展" { self.plan.repaired = nil }
            self.render()
        },for:.valueChanged)
        let initial = max(slider.minimumValue,Float(AlbumEditPlan.defaultValues[key] ?? 0))
        let line = UIStackView(arrangedSubviews:[value,slider,sliderReset(slider,name:key,initial:initial)])
        line.spacing = 6; line.heightAnchor.constraint(equalToConstant:42).isActive = true
        panel.addArrangedSubview(line)
    }

    private func refresh() {
        panel.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch action {
        case .edit:
            row([button("旋转 90°") { e in e.record(); e.plan["旋转"] = Double((Int(e.plan["旋转"])+1)%4); e.refresh() },
                 toggle("翻转"),button("裁剪比例",selected:setting == "裁剪") { e in e.setting = "裁剪"; e.refresh() }])
            if ["裁剪","水平","垂直","拉直"].contains(setting) { choices("比例",["原比例","1:1","3:4","4:3","9:16","16:9"]) }
            sliders(["曝光","亮度","对比度","高光","阴影","饱和度","自然饱和度","色温","偏色","锐度","降噪","裁剪","水平","垂直","拉直"])
        case .palette:
            choices("风格",stylePresets.map { $0.name })
            let pad = PadView(frame:.zero)
            pad.setPreset(stylePresets[Int(plan["风格"])]); pad.set(x:plan["颜色"],y:plan["色调"])
            pad.heightAnchor.constraint(equalToConstant:view.bounds.height < 700 ? 80 : 130).isActive = true
            pad.onBegin = { [weak self] in self?.record() }
            pad.onMove = { [weak self] x,y in
                self?.plan["颜色"] = x; self?.plan["色调"] = y; self?.render()
            }
            panel.addArrangedSubview(pad)
            choices("质感",texNames)
            sliders(["强度","质感强度","颗粒"])
        case .filter: choices("滤镜",FilterStore.items.map { $0.name }); sliders(["浓度"])
        case .spatial:
            panel.addArrangedSubview(label(plan.selection == nil ? "透视调整" : "本机分析主体 · 调整前后景视差"))
            sliders(["左右","上下","推进"])
        case .mosaic,.erase:
            if action == .mosaic { choices("样式",["柔焦","像素","六边形","网点"]) }
            else {
                panel.addArrangedSubview(label("双指横滑对比原图 · 可用还原笔修正选区"))
                row([button("背景人物") { $0.process(selectPeople:true,selectionMode:1) },
                     button("灰尘斑点") { $0.process(selectPeople:true,selectionMode:2) }])
                row([button("选择人物") { $0.process(selectPeople:true) },
                     button("消除所选",selected:true) { $0.process() },button("模型管理") { $0.albumModelManager() }])
            }
            let brushes = ["画笔","矩形","还原"].enumerated().map { i,name in
                button(name,selected:i == selectedBrush) { e in e.selectedBrush = i; e.refresh() }
            }
            row(brushes + [button("清空选区") { e in e.record(); e.plan.strokes = []; e.plan.selection = nil; e.refresh() }])
            sliders(action == .erase ? ["笔刷"] : ["模糊程度","笔刷"])
        case .expand:
            panel.addArrangedSubview(label("调整四周留白，再生成扩展区域"))
            row([button("生成扩图",selected:true) { $0.process() },button("模型管理") { $0.albumModelManager() }])
            sliders(["扩展"])
        case .watermark:
            choices("版式",["液态玻璃药丸","白边参数条","黑边参数条","拍立得","胶片日期","极简角标","居中大标题","电影宽银幕","悬浮卡片","手写签名"])
            row([button("自定义文字") { $0.customTitle() },toggle("日期"),toggle("参数"),toggle("位置"),toggle("关闭")])
            choices("标识",["无标识","◉  镜头","●  圆点","◆  菱形"," Apple","Leica"])
            if plan["版式"] != 0 { setting = "大小" }
            sliders(plan["版式"] == 0 ? ["大小","透明度","折射"] : ["大小"])
        default: break
        }
        render()
    }

    private func toggle(_ key:String) -> UIButton {
        button(key,selected:plan[key] != 0) { e in
            if key == "位置" && e.plan.position.isEmpty { e.panoAlert("无位置数据","原片没有可用的拍摄位置。"); return }
            if key == "参数" && e.plan.caption.isEmpty { e.panoAlert("无拍摄参数","原片没有可用的曝光信息。"); return }
            e.record(); e.plan[key] = 1-e.plan[key]; e.refresh()
        }
    }

    private func customTitle() {
        let box = UIAlertController(title:"水印文字",message:nil,preferredStyle:.alert)
        box.addTextField { $0.text = self.plan.text; $0.placeholder = "澄影  /  LUCIDA" }
        box.addAction(UIAlertAction(title:"取消",style:.cancel))
        box.addAction(UIAlertAction(title:"完成",style:.default) { [weak box] _ in
            self.record(); self.plan.text = box?.textFields?.first?.text ?? ""; self.render()
        })
        present(box,animated:true)
    }

    @objc private func holdOriginal(_ gesture:UILongPressGestureRecognizer) {
        if gesture.state == .began {
            comparing = true; canvas.image = UIImage(cgImage:media.preview)
        } else if gesture.state != .changed { comparing = false; render() }
    }
    @objc private func splitComparison(_ g:UIPanGestureRecognizer) {
        guard g.state == .began || g.state == .changed else {
            originalView.isHidden = true; divider.isHidden = true; return
        }
        let x = min(canvas.bounds.width,max(0,g.location(in:canvas).x))
        originalView.frame = canvas.bounds; originalView.image = UIImage(cgImage:media.preview)
        let layer = CAShapeLayer()
        layer.path = UIBezierPath(rect:CGRect(x:0,y:0,width:x,height:canvas.bounds.height)).cgPath
        originalView.layer.mask = layer
        originalView.isHidden = false; divider.isHidden = false
        divider.frame = CGRect(x:x,y:0,width:2,height:canvas.bounds.height)
    }
    private func editOptions() {
        let box = UIAlertController(title:"编辑工具",message:"长按查看原片，横向拖动可分屏对比。画笔工具请使用按住对比。",preferredStyle:.actionSheet)
        if action == .watermark {
            let prefs = UserDefaults.standard
            for (key,title) in [("captureMark","拍摄时自动加澄影水印"),("plainMark","拍摄时使用简洁文字"),("darkMark","加深拍摄药丸底色")] {
                let enabled = prefs.bool(forKey:key)
                box.addAction(UIAlertAction(title:(enabled ? "关闭" : "开启") + title,style:.default) { _ in
                    prefs.set(!enabled,forKey:key)
                })
            }
        }
        if media.entry.ph?.hasAdjustments == true, media.entry.ph?.canPerform(.content) == true {
            box.addAction(UIAlertAction(title:"还原系统原件",style:.destructive) { [weak self] _ in
                guard let self = self else { return }
                let confirm = UIAlertController(title:"还原到系统原件？",message:"会移除这张照片在澄影和其他 App 中保存的所有编辑。",preferredStyle:.alert)
                confirm.addAction(UIAlertAction(title:"取消",style:.cancel))
                confirm.addAction(UIAlertAction(title:"还原",style:.destructive) { _ in
                    self.busy(true)
                    Task {
                        do {
                            try await self.media.revertInPhotos()
                            self.saved?(); self.dismiss(animated:true)
                        } catch { self.busy(false); self.panoAlert("还原失败",error.localizedDescription) }
                    }
                })
                self.present(confirm,animated:true)
            })
        }
        if action == .palette || action == .edit || action == .filter {
            box.addAction(UIAlertAction(title:"高级调色 · HSL、曲线与参考图",style:.default) { _ in
                self.studio(self.plan.studio,image:UIImage(cgImage:self.media.preview),scope:self.media.entry.id) { look in
                    self.record(); self.plan.studio = look.look; self.refresh()
                }
            })
        }
        box.addAction(UIAlertAction(title:"复制当前调色配方",style:.default) { _ in
            ColorCopy.current = ColorCopy(self.plan)
            self.panoAlert("已复制","在相册多选后可批量套用，也可在另一张的调色盘中粘贴。")
        })
        if let color = ColorCopy.current {
            box.addAction(UIAlertAction(title:"粘贴调色配方",style:.default) { _ in
                self.record(); color.paste(&self.plan); self.refresh()
            })
        }
        if media.entry.isLive {
            box.addAction(UIAlertAction(title:"原实况 · 封面、裁剪与静音",style:.default) { _ in
                self.busy(true)
                Task {
                    defer { self.busy(false) }
                    let file = AlbumMedia.temp("mov")
                    do {
                        var source = self.media; source.masterMovie = nil
                        let clip = try await source.pairedMovie(file)
                        guard clip.duration.seconds.isFinite,clip.duration.seconds > 0.1 else { throw PlanError("无法读取视频时长") }
                        self.present(MotionTrim(asset:clip,file:file),animated:true)
                    } catch { try? FileManager.default.removeItem(at:file); self.panoAlert("实况读取失败",error.localizedDescription) }
                }
            })
        }
        box.addAction(UIAlertAction(title:"取消",style:.cancel)); box.popoverPresentationController?.sourceView = canvas
        present(box,animated:true)
    }

    private func record() {
        history.append(plan); future.removeAll()
        if history.count > 30 { history.removeFirst() }
        undoButton.isEnabled = true; redoButton.isEnabled = false
    }

    private func restore(forward:Bool) {
        if forward, let p = future.popLast() { history.append(plan); plan = p }
        else if !forward, let p = history.popLast() { future.append(plan); plan = p }
        refresh()
    }

    @objc private func draw(_ gesture:UILongPressGestureRecognizer) {
        guard let image = canvas.image else { return }
        let bounds = AVMakeRect(aspectRatio:image.size,insideRect:canvas.bounds)
        let loc = gesture.location(in:canvas)
        let point = CGPoint(x:max(0,min(1,(loc.x-bounds.minX)/bounds.width)),y:max(0,min(1,(loc.y-bounds.minY)/bounds.height)))
        if gesture.state == .began {
            guard bounds.contains(loc) else { return }
            record(); plan.strokes.append(AlbumStroke(points:[point],width:CGFloat(plan["笔刷"]/100),kind:selectedBrush))
            painting = true
        } else if gesture.state == .changed, painting, !plan.strokes.isEmpty {
            let i = plan.strokes.count - 1
            if selectedBrush == 1, plan.strokes[i].points.count > 1 { plan.strokes[i].points.removeLast() }
            plan.strokes[i].points.append(point)
        } else { painting = false }
        render()
    }
    private var painting = false

    private func render() {
        undoButton.isEnabled = !history.isEmpty; redoButton.isEnabled = !future.isEmpty
        generation += 1
        let token = generation, edit = plan, tool = action, cg = media.preview
        previews.cancelAllOperations()
        previews.addOperation { [weak self] in
            var input = CIImage(cgImage:edit.repaired ?? cg)
            if edit.repaired != nil {
                let k = min(1,1200/max(input.extent.width,input.extent.height))
                input = input.transformed(by:CGAffineTransform(scaleX:k,y:k))
            }
            var output = edit.finish(edit.render(input,grade:edit.grade(),still:true),action:tool)
            if tool == .erase, let mask = edit.mask(output.extent.size) {
                let color = CIImage(color:CIColor(red:1,green:0.38,blue:0.15,alpha:0.55)).cropped(to:output.extent)
                output = color.composited(over:output).applyingFilter("CIBlendWithMask",parameters:[
                    kCIInputBackgroundImageKey:output,kCIInputMaskImageKey:CIImage(cgImage:mask)])
            }
            if tool == .expand && edit.repaired == nil {
                let e = output.extent
                let bg = CIImage(color:CIColor(red:0.2,green:0.21,blue:0.22))
                output = output.composited(over:bg.cropped(to:edit.expandedRect(e)))
            }
            let rendered = AlbumRepair.context.createCGImage(output,from:output.extent)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, token == self.generation, !self.comparing, let image = rendered else { return }
                self.canvas.image = UIImage(cgImage:image)
            }
        }
    }

    private func busy(_ flag:Bool) {
        view.isUserInteractionEnabled = !flag
        if flag { indicator.startAnimating() } else { indicator.stopAnimating() }
    }

    private func process(selectPeople:Bool = false,selectionMode:Int = 0) {
        busy(true)
        let edit = plan, src = media, tool = action
        AlbumRepair.queue.async {
            do {
                let result: CGImage
                if selectPeople {
                    let image = edit.repaired ?? src.preview
                    if selectionMode == 2 { result = try AlbumRepair.dust(image) }
                    else { result = try AlbumRepair.people(image,backgroundOnly:selectionMode == 1) }
                }
                else if tool == .expand { result = try edit.expand(src.full) }
                else {
                    let input = edit.repaired ?? src.full
                    guard let mask = edit.mask(CGSize(width:input.width,height:input.height)) else { throw PanoError.message("无法生成选区") }
                    result = try AlbumRepair.fill(input,mask:mask,useModel:AlbumRepair.installed)
                }
                DispatchQueue.main.async {
                    self.busy(false); self.record()
                    if selectPeople { self.plan.selection = result }
                    else {
                        self.plan.repaired = result; self.plan.selection = nil; self.plan.strokes = []
                        // 仅保留一次大图修复结果，避免多张高分辨率位图常驻内存。
                        if let last = self.history.last { self.history = [last] }
                    }
                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async { self.busy(false); self.panoAlert("处理失败",error.localizedDescription) }
            }
        }
    }

    private func saveCopy(overwrite:Bool = false) {
        if action == .erase && (plan.selection != nil || !plan.strokes.isEmpty) { panoAlert("还有选区","请先点「消除所选」或清空选区。"); return }
        if (action == .expand || action == .erase) && plan.repaired == nil { panoAlert("还没有处理图片","请先生成扩图或修复选区。"); return }
        busy(true)
        Task {
            do {
                if overwrite { try await media.overwrite(plan,action:action) }
                else { _ = try await media.save(plan,action:action) }
                saved?()
                let host = presentingViewController
                dismiss(animated:true) {
                    if overwrite { host?.panoAlert("已覆盖","再次编辑时可从「更多」还原系统原件。") }
                    else { host?.panoAlert("副本已保存","可在相册中查看，原件已保留。") }
                }
            } catch { busy(false); panoAlert("保存失败",error.localizedDescription) }
        }
    }
}

extension AlbumEditPlan {
    func expandedRect(_ e:CGRect) -> CGRect {
        let ratio = CGFloat(self["扩展"]/200)
        return e.insetBy(dx:-floor(e.width*ratio),dy:-floor(e.height*ratio))
    }
    func expand(_ original:CGImage) throws -> CGImage {
        let k = min(1,3072/CGFloat(max(original.width,original.height)))
        let src = CIImage(cgImage:original).transformed(by:CGAffineTransform(scaleX:k,y:k))
        let e = src.extent, region = expandedRect(e)
        let mask = CIImage(color:.black).cropped(to:e).composited(over:CIImage(color:.white).cropped(to:region))
        let context = AlbumRepair.context
        guard let input = context.createCGImage(src.clampedToExtent(),from:region),
              let matte = context.createCGImage(mask,from:region) else { throw PanoError.message("无法创建扩图画布") }
        return try AlbumRepair.fill(input,mask:matte,useModel:AlbumRepair.installed)
    }
}
