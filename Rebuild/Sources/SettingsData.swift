// 自动生成，请勿手改 —— 改 tools/gen_settings.py 后重新生成。
import Foundation

extension SettingsRegistry {
    static func build_appearance() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "frosted", title: "毛玻璃", sub: "半透明深色 + 高光描边", short: "毛玻璃", soon: false))
                opts.append(SOption(v: "liquid", title: "液态玻璃", sub: "iOS 26 及以上用系统原生液态玻璃；低版本自动用普通毛玻璃", short: "液态玻璃", soon: false))
                opts.append(SOption(v: "plain", title: "默认面板", sub: "关掉玻璃和模糊，取景和设置都用普通的深色样式（默认）", short: "默认面板", soon: false))
                items.append(SItem(id: "glassStyle", title: "界面风格", sub: "", type: .radio, scope: .both, status: .live, def: "plain", options: opts, notes: [], dest: "", inline: true, reconfigure: false, icon: "drop", min: 0, max: 0))
            }
            groups.append(SGroup(head: "界面风格", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "waveEntry", title: "波浪动画", sub: "开屏波浪动画和应用内其他波浪动画", type: .link, scope: .both, status: .live, def: "", options: opts, notes: [], dest: "col:wave", inline: false, reconfigure: false, icon: "waveform", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "mid", title: "原中版", sub: "默认皮肤", short: "原中版", soon: false))
                opts.append(SOption(v: "fish", title: "大肥鱼", sub: "带角色的皮肤", short: "大肥鱼", soon: false))
                items.append(SItem(id: "skin", title: "外观 / 皮肤", sub: "", type: .radio, scope: .both, status: .live, def: "mid", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "paintbrush", min: 0, max: 0))
            }
            groups.append(SGroup(head: "皮肤", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "glass", title: "默认（液态玻璃）", sub: "面板使用半透明玻璃效果", short: "默认（液态玻璃）", soon: false))
                opts.append(SOption(v: "dark", title: "黑色面板 UI", sub: "纯黑色面板，去掉玻璃和模糊，更省性能", short: "黑色面板 UI", soon: false))
                opts.append(SOption(v: "light", title: "白色面板 UI", sub: "纯白色面板，去掉玻璃和模糊，更省性能", short: "白色面板 UI", soon: false))
                items.append(SItem(id: "panelTheme", title: "面板样式", sub: "", type: .radio, scope: .both, status: .live, def: "glass", options: opts, notes: ["选中纯色面板后所有界面改成纯色，去掉玻璃和模糊，更省性能，适合老设备。选默认就是玻璃效果。"], dest: "", inline: true, reconfigure: false, icon: "rectangle.fill", min: 0, max: 0))
            }
            groups.append(SGroup(head: "面板", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "glassClear", title: "透明度", sub: "", type: .slider, scope: .both, status: .live, def: "55", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "drop", min: 0, max: 100))
            }
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "glassPower", title: "折射强度", sub: "", type: .slider, scope: .both, status: .live, def: "50", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "sun.max", min: 0, max: 100))
            }
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "glassWidth", title: "折射宽度", sub: "", type: .slider, scope: .both, status: .live, def: "60", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "circle.dashed", min: 5, max: 100))
            }
            groups.append(SGroup(head: "液态玻璃", foot: "选择液态玻璃后生效。相机小控件使用画面折射，其余表面调节透光与边缘高光。", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "uiScale", title: "界面大小", sub: "", type: .slider, scope: .both, status: .live, def: "100", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "arrow.up.left.and.arrow.down.right", min: 80, max: 115))
            }
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "fontScale", title: "字体大小", sub: "", type: .slider, scope: .both, status: .live, def: "100", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "textformat.size", min: 80, max: 135))
            }
            groups.append(SGroup(head: "大小与字体", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "uiReset", title: "每次启动恢复标准大小", sub: "", type: .toggle, scope: .both, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "arrow.counterclockwise", min: 0, max: 0))
            }
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "mascotOn", title: "显示互动角色", sub: "", type: .toggle, scope: .both, status: .live, def: "1", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "face.smiling", min: 0, max: 0))
            }
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "mascotBuzz", title: "点角色时振动", sub: "", type: .toggle, scope: .both, status: .live, def: "1", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "waveform", min: 0, max: 0))
            }
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "mascotJump", title: "角色登场动画", sub: "", type: .toggle, scope: .both, status: .live, def: "1", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "sparkles", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "island", title: "灵动岛", sub: "拍摄界面顶部中间显示黑色胶囊岛，拍实况时在里面显示进度（关掉就只显示左上角计时）", type: .toggle, scope: .both, status: .live, def: "1", options: opts, notes: ["岛的大小会跟着内容自动变宽变窄：内容比标准岛宽时向两边撑开（最宽约两倍），特别长时再换成两行，内容始终完整显示；选中后立即生效。"], dest: "", inline: false, reconfigure: false, icon: "capsule", min: 0, max: 0))
            }
            groups.append(SGroup(head: "灵动岛", foot: "", items: items))
        }
        return SCollection(id: "appearance", title: "界面与外观", kind: .page, summary: "皮肤 · 面板 · 大小 · 字体", intro: "液态玻璃、字体和控件大小可分别设置。自定义皮肤请在功能面板中导入。", icon: "paintbrush", groups: groups)
    }

    static func build_wave() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "splash", title: "开屏波浪动画", sub: "打开 App 时先显示图标和澄影文字，再用波浪过渡到拍摄界面。关闭时快速打开", type: .toggle, scope: .both, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "sparkles", min: 0, max: 0))
            }
            groups.append(SGroup(head: "开屏", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "soft", title: "快速冷启动", sub: "波浪推走旧页面，下面是实时的新页面，边播边能点（默认）", short: "快速冷启动", soon: false))
                opts.append(SOption(v: "clear", title: "截图折射", sub: "截图抓取页面，做折射效果（静态）", short: "截图折射", soon: false))
                items.append(SItem(id: "waveBlur", title: "开屏波浪动画选择", sub: "开屏的波浪用哪种效果。快速冷启动（默认）/ 截图折射", type: .radio, scope: .both, status: .live, def: "soft", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "waveform", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "otherWave", title: "其他波浪动画", sub: "除开屏外，应用内其他全部的波浪动画：设置页 → 故障日记、设置页 → 关于页（返回同理），以及其他地方。关闭后直接切换页面，不播波浪", type: .toggle, scope: .both, status: .live, def: "1", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "sparkles", min: 0, max: 0))
            }
            groups.append(SGroup(head: "其他", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "soft", title: "快速冷启动", sub: "波浪推走旧页面，下面是实时的新页面，边播边能点（默认）", short: "快速冷启动", soon: false))
                opts.append(SOption(v: "clear", title: "折射", sub: "截图抓取页面，做折射效果（静态）", short: "折射", soon: false))
                items.append(SItem(id: "otherWaveBlur", title: "其他波浪动画选择", sub: "其他波浪动画用哪种效果。快速冷启动（默认）/ 折射；和开屏的选择互不影响", type: .radio, scope: .both, status: .live, def: "soft", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "waveform", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        return SCollection(id: "wave", title: "波浪动画", kind: .page, summary: "开屏 · 其他", intro: "波浪动画分两类：开屏（打开 App 时）和其他（应用内切换页面时）。两类可以分别开关、分别选效果。", icon: "waveform", groups: groups)
    }

    static func build_shoot() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "16:9", title: "16:9", sub: "", short: "16:9", soon: false))
                opts.append(SOption(v: "4:3", title: "4:3", sub: "", short: "4:3", soon: false))
                opts.append(SOption(v: "1:1", title: "1:1", sub: "", short: "1:1", soon: false))
                items.append(SItem(id: "ratio", title: "画幅比例", sub: "取景、拍照、录像、实况的成品都按这个比例。片门全开时固定为 4:3", type: .seg, scope: .both, status: .live, def: "16:9", options: opts, notes: [], dest: "", inline: false, reconfigure: true, icon: "aspectratio", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "sFull", title: "片门全开（单摄）", sub: "单摄时用 4:3 整块传感器规格，成品 3:4。双摄的片门全开在「双摄设置」里，两者互不影响", type: .toggle, scope: .single, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: true, icon: "rectangle.expand.vertical", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "0", title: "关", sub: "", short: "关", soon: false))
                opts.append(SOption(v: "1", title: "自动", sub: "", short: "自动", soon: false))
                opts.append(SOption(v: "2", title: "开", sub: "", short: "开", soon: false))
                items.append(SItem(id: "flash", title: "闪光灯", sub: "拍照补光；自动 = 暗处才闪；拍实况时不起作用", type: .seg, scope: .both, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "bolt", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "0", title: "关", sub: "", short: "关", soon: false))
                opts.append(SOption(v: "3", title: "3 秒", sub: "", short: "3 秒", soon: false))
                opts.append(SOption(v: "5", title: "5 秒", sub: "", short: "5 秒", soon: false))
                opts.append(SOption(v: "10", title: "10 秒", sub: "", short: "10 秒", soon: false))
                items.append(SItem(id: "timerSec", title: "倒计时拍摄", sub: "点快门后倒数，数到 0 自动拍；倒数中再点一下快门取消", type: .seg, scope: .both, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "timer", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "countVibrate", title: "倒计时震动", sub: "倒计时每数一秒轻震一下；关掉就只有数字，没有震动", type: .toggle, scope: .both, status: .live, def: "1", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "iphone.radiowaves.left.and.right", min: 0, max: 0))
            }
            groups.append(SGroup(head: "倒计时", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "grid", title: "取景网格线", sub: "在取景框里画三分线，方便构图", type: .toggle, scope: .both, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "grid", min: 0, max: 0))
            }
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "level", title: "水平仪", sub: "取景框中间显示水平线：竖拿手机时线跟地平线平行，歪在 0.8° 内变黄；手机平放俯拍时变成圆圈 + 小圆点", type: .toggle, scope: .both, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "level", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        return SCollection(id: "shoot", title: "取景与拍摄", kind: .inline, summary: "", intro: "", icon: "", groups: groups)
    }

    static func build_photo() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "15", title: "15 帧", sub: "最省内存和电量", short: "15 帧", soon: false))
                opts.append(SOption(v: "30", title: "30 帧（推荐）", sub: "流畅，内存适中", short: "30 帧", soon: false))
                opts.append(SOption(v: "60", title: "60 帧", sub: "最顺滑；每帧像素会比 30 帧略小", short: "60 帧", soon: false))
                items.append(SItem(id: "sLiveFps", title: "实况帧率", sub: "", type: .radio, scope: .single, status: .live, def: "30", options: opts, notes: [], dest: "", inline: true, reconfigure: false, icon: "speedometer", min: 0, max: 0))
            }
            groups.append(SGroup(head: "实况帧率", foot: "实况不超过采集帧率。拍摄 60 帧实况时，拍摄规格也要选择 60 帧。高温或负载过大时可能降帧。", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "3", title: "3 秒（默认）", sub: "快门前 1.5 秒 + 快门后 1.5 秒", short: "3 秒", soon: false))
                opts.append(SOption(v: "5", title: "5 秒", sub: "快门前 1.5 秒 + 快门后 3.5 秒", short: "5 秒", soon: false))
                opts.append(SOption(v: "6", title: "6 秒", sub: "快门前 1.5 秒 + 快门后 4.5 秒", short: "6 秒", soon: false))
                opts.append(SOption(v: "8", title: "8 秒", sub: "快门前 1.5 秒 + 快门后 6.5 秒；建议配 15～30 帧", short: "8 秒", soon: false))
                items.append(SItem(id: "sLiveDur", title: "实况时长", sub: "", type: .radio, scope: .single, status: .live, def: "3", options: opts, notes: [], dest: "", inline: true, reconfigure: false, icon: "timer", min: 0, max: 0))
            }
            groups.append(SGroup(head: "实况时长", foot: "只影响之后拍的实况。快门前固定记录 1.5 秒，其余时间在按下快门后继续记录；时间越长，合成越久。", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "pair", title: "照片 + 视频", sub: "实况存成一张照片和一段 3 秒视频两个文件，苹果 / 安卓都一样，都能保存", short: "照片 + 视频", soon: false))
                opts.append(SOption(v: "native", title: "只存实况", sub: "优先适配 iPhone：保存时按 iPhone 实况照片的格式存入系统相册（需要原生 App 壳）", short: "只存实况", soon: false))
                items.append(SItem(id: "sLiveStill", title: "实况保存方式", sub: "", type: .radio, scope: .single, status: .live, def: "pair", options: opts, notes: ["原生 App：保存时会把照片 + 视频交给系统，写成系统「实况照片」。"], dest: "", inline: false, reconfigure: false, icon: "livephoto", min: 0, max: 0))
            }
            groups.append(SGroup(head: "实况保存", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "sLiveTimer", title: "实况计时显示", sub: "拍实况时在取景框左上角显示已经拍到第几秒、有没有拍完", type: .toggle, scope: .single, status: .live, def: "1", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "clock", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        return SCollection(id: "photo", title: "拍照与实况", kind: .inline, summary: "", intro: "", icon: "", groups: groups)
    }

    static func build_palette() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "order", title: "调色盘预设顺序", sub: "拖动调整 13 个预设的顺序，调色盘里左右滑动就按这个顺序切换；「标准」固定在第一位", type: .link, scope: .both, status: .live, def: "", options: opts, notes: [], dest: "order", inline: false, reconfigure: false, icon: "circle.hexagongrid", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        return SCollection(id: "palette", title: "调色盘", kind: .inline, summary: "", intro: "", icon: "", groups: groups)
    }

    static func build_zoom() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "0", title: "1× → 10×　快速变焦", sub: "手指横向滑动约 1/3 屏宽，变焦从 1× → 10×", short: "1× → 10×", soon: false))
                opts.append(SOption(v: "1", title: "1× → 15×　快速变焦", sub: "手指横向滑动约 1/3 屏宽，变焦从 1× → 15×", short: "1× → 15×", soon: false))
                opts.append(SOption(v: "2", title: "1× → 20×　快速变焦", sub: "手指横向滑动约 1/3 屏宽，变焦从 1× → 20×", short: "1× → 20×", soon: false))
                opts.append(SOption(v: "3", title: "1× → 25×　快速变焦", sub: "手指横向滑动约 1/3 屏宽，变焦从 1× → 25×", short: "1× → 25×", soon: false))
                opts.append(SOption(v: "4", title: "1× → 30×　极速变焦", sub: "手指横向滑动约 1/3 屏宽，变焦从 1× → 30×", short: "1× → 30×", soon: false))
                items.append(SItem(id: "zoomSpeed", title: "变焦速度", sub: "", type: .radio, scope: .both, status: .live, def: "4", options: opts, notes: ["用于调节变焦转盘的跟手程度：档位越高，手指滑动同样距离，变焦变化越大。"], dest: "", inline: false, reconfigure: false, icon: "slider.horizontal.3", min: 0, max: 0))
            }
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "off", title: "关闭 0.5×", sub: "设备没有超广角镜头时选这个，最小变焦为 1×", short: "关闭", soon: false))
                opts.append(SOption(v: "0.6", title: "开启 0.6×", sub: "适用于超广角为 0.6× 的安卓设备", short: "0.6×", soon: false))
                opts.append(SOption(v: "0.5", title: "开启 0.5×", sub: "标准超广角（iPhone 等，默认）", short: "0.5×", soon: false))
                items.append(SItem(id: "uwScale", title: "超广角倍数", sub: "", type: .radio, scope: .both, status: .live, def: "0.5", options: opts, notes: ["不同手机的超广角倍数不同。选对后，变焦条、转盘的最小倍数和画面视野会与镜头一致；若设备自己的最小变焦更高，会自动取更高的值。"], dest: "", inline: false, reconfigure: false, icon: "eye", min: 0, max: 0))
            }
            groups.append(SGroup(head: "变焦", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "auto", title: "自动", sub: "先按机型推测，第一次切到长焦时再用画面比对校准", short: "自动", soon: false))
                opts.append(SOption(v: "2", title: "2×", sub: "iPhone 11 / 12 / 13 / 14 / 15 / 16 双摄", short: "2×", soon: false))
                opts.append(SOption(v: "2.5", title: "2.5×", sub: "iPhone 12 Pro Max", short: "2.5×", soon: false))
                opts.append(SOption(v: "3", title: "3×", sub: "iPhone 13 Pro、14 Pro、15 Pro", short: "3×", soon: false))
                opts.append(SOption(v: "4", title: "4×", sub: "iPhone 17 Pro 系列", short: "4×", soon: false))
                opts.append(SOption(v: "5", title: "5×", sub: "iPhone 15 Pro Max、16 Pro 系列", short: "5×", soon: false))
                items.append(SItem(id: "teleScale", title: "长焦镜头倍数", sub: "", type: .radio, scope: .both, status: .live, def: "auto", options: opts, notes: ["手机有长焦镜头时，变焦到这个倍数，就会换成长焦镜头；再往上放大（例如 30×）是在长焦画面上继续数码放大，比主摄直接放大更清晰。自动识别不准时请在这里手动选。"], dest: "", inline: false, reconfigure: false, icon: "scope", min: 0, max: 0))
            }
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "10", title: "大于 10× 变焦显示取景框", sub: "默认", short: ">10×", soon: false))
                opts.append(SOption(v: "20", title: "大于 20× 变焦显示取景框", sub: "较晚出现", short: ">20×", soon: false))
                opts.append(SOption(v: "25", title: "大于 25× 变焦显示取景框", sub: "", short: ">25×", soon: false))
                opts.append(SOption(v: "30", title: "大于 30× 变焦显示取景框", sub: "", short: ">30×", soon: false))
                opts.append(SOption(v: "50", title: "大于 50× 变焦显示取景框", sub: "", short: ">50×", soon: false))
                opts.append(SOption(v: "80", title: "大于 80× 变焦显示取景框", sub: "", short: ">80×", soon: false))
                opts.append(SOption(v: "100", title: "大于 100× 变焦显示取景框", sub: "只在最大倍数附近出现", short: ">100×", soon: false))
                items.append(SItem(id: "zoomFrame", title: "变焦放大取景框", sub: "", type: .radio, scope: .both, status: .live, def: "10", options: opts, notes: ["放大到设定倍数后，取景画面左上角出现一个小方框，用黄色方框标出画面现在放大到的位置，方便在高倍数下找准目标。"], dest: "", inline: false, reconfigure: false, icon: "viewfinder", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "30", title: "不扩充（最高 30×）", sub: "原来的范围", short: "最高 30×", soon: false))
                opts.append(SOption(v: "50", title: "扩充到 50×", sub: "超出镜头本身的部分为数码放大", short: "扩充到 50×", soon: false))
                opts.append(SOption(v: "80", title: "扩充到 80×", sub: "画质会下降，但变焦动作保持顺滑", short: "扩充到 80×", soon: false))
                opts.append(SOption(v: "100", title: "扩充到 100×", sub: "最大范围，数码放大最多", short: "扩充到 100×", soon: false))
                items.append(SItem(id: "zoomRange", title: "变焦倍率扩充", sub: "", type: .radio, scope: .both, status: .live, def: "30", options: opts, notes: [], dest: "", inline: true, reconfigure: false, icon: "plus.magnifyingglass", min: 0, max: 0))
            }
            groups.append(SGroup(head: "变焦倍率扩充", foot: "选择转盘、双指和滚轮变焦的最高倍数。超过镜头本身的部分是数码放大。", items: items))
        }
        return SCollection(id: "zoom", title: "变焦与镜头", kind: .page, summary: "变焦 · 镜头 · 倍率扩充", intro: "变焦与镜头的设置还在逐项适配中，暂时都不可用。", icon: "plus.magnifyingglass", groups: groups)
    }

    static func build_pano() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "soft", title: "柔和羽化（推荐）", sub: "接缝处按离画面中心远近柔和过渡，整体自然、没有硬接缝（第一版的效果）", short: "柔和羽化", soon: false))
                opts.append(SOption(v: "detail", title: "细节优先（两频段）", sub: "低频柔和、细节取最近一张，近处物体更少重影，但接缝处可能出现切割线", short: "细节优先", soon: false))
                items.append(SItem(id: "panoBlend", title: "360° 全景拼接融合", sub: "拼接时接缝处怎么过渡", type: .radio, scope: .both, status: .live, def: "soft", options: opts, notes: [], dest: "", inline: true, reconfigure: false, icon: "waveform.path", min: 0, max: 0))
            }
            groups.append(SGroup(head: "360° 全景拼接融合", foot: "", items: items))
        }
        return SCollection(id: "pano", title: "全景", kind: .page, summary: "拼接融合", intro: "360° 全景拍摄和查看都在多功能面板的「360° 全景」里。", icon: "pano", groups: groups)
    }

    static func build_device() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "cams", title: "摄像头检测", sub: "列出这台设备的所有摄像头、是否支持多摄同时工作", type: .link, scope: .both, status: .live, def: "", options: opts, notes: [], dest: "cams", inline: false, reconfigure: false, icon: "camera", min: 0, max: 0))
            }
            groups.append(SGroup(head: "设备", foot: "", items: items))
        }
        return SCollection(id: "device", title: "设备与检测", kind: .page, summary: "摄像头检测", intro: "", icon: "camera", groups: groups)
    }

    static func build_dual() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "3", title: "3 秒", sub: "", short: "3 秒", soon: false))
                opts.append(SOption(v: "5", title: "5 秒", sub: "", short: "5 秒", soon: false))
                opts.append(SOption(v: "6", title: "6 秒", sub: "", short: "6 秒", soon: false))
                opts.append(SOption(v: "8", title: "8 秒", sub: "", short: "8 秒", soon: false))
                items.append(SItem(id: "liveDur", title: "实况时长", sub: "快门前固定记录 1.5 秒", type: .seg, scope: .dual, status: .live, def: "3", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "0", title: "只存实况", sub: "", short: "只存实况", soon: false))
                opts.append(SOption(v: "1", title: "实况 + 静态照片", sub: "", short: "实况 + 静态照片", soon: false))
                items.append(SItem(id: "liveStill", title: "实况保存方式", sub: "", type: .seg, scope: .dual, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "liveTimer", title: "实况计时显示", sub: "拍实况时在取景框左上角显示已经拍到第几秒、有没有拍完", type: .toggle, scope: .dual, status: .live, def: "1", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "full", title: "片门全开", sub: "前后摄像头都用 4:3 整块传感器规格，成品 3:4；帧率尽量保持所选值", type: .toggle, scope: .dual, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: true, icon: "", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "fullRate", title: "满帧画面运行录制", sub: "开：不因手机发烫自动降帧，取景和录制都按所选帧率；关：发烫时自动降到 30 帧、60 帧取景隔帧刷新，降低功耗，保证录完的视频流畅", type: .toggle, scope: .dual, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "0", title: "无", sub: "", short: "无", soon: false))
                opts.append(SOption(v: "1", title: "白色", sub: "", short: "白色", soon: false))
                opts.append(SOption(v: "2", title: "黑色", sub: "", short: "黑色", soon: false))
                items.append(SItem(id: "border", title: "小窗边框", sub: "", type: .seg, scope: .dual, status: .live, def: "0", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "mirror", title: "前置画面镜像", sub: "", type: .toggle, scope: .dual, status: .live, def: "1", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "", items: items))
        }
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                opts.append(SOption(v: "30", title: "30 帧", sub: "", short: "30 帧", soon: false))
                opts.append(SOption(v: "60", title: "60 帧", sub: "", short: "60 帧", soon: false))
                opts.append(SOption(v: "120", title: "120 帧", sub: "", short: "120 帧", soon: false))
                items.append(SItem(id: "pipDragFps", title: "小窗滑动帧率", sub: "拖动双摄小窗时的画面刷新帧率；越高越顺滑，也更耗电。受屏幕刷新率和前置摄像头帧率限制，120 帧不一定能达到。", type: .seg, scope: .dual, status: .live, def: "60", options: opts, notes: [], dest: "", inline: false, reconfigure: false, icon: "", min: 0, max: 0))
            }
            groups.append(SGroup(head: "", foot: "说明：同时开前后摄像头时，系统不提供 ProRAW；小窗滑动帧率 120 需要支持 120Hz 的屏幕；录下来的视频帧率以「帧率」档位为准。", items: items))
        }
        return SCollection(id: "dual", title: "双摄设置", kind: .page, summary: "实况 · 片门 · 小窗 · 镜像", intro: "这里的设置只作用于双摄（前后摄像头同时拍摄）。单摄的实况设置在「拍照与实况」里。", icon: "rectangle.on.rectangle", groups: groups)
    }

    static func build_support() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "donate", title: "赞赏", sub: "支持作者", type: .link, scope: .both, status: .live, def: "", options: opts, notes: [], dest: "donate", inline: false, reconfigure: false, icon: "heart", min: 0, max: 0))
            }
            groups.append(SGroup(head: "支持", foot: "", items: items))
        }
        return SCollection(id: "support", title: "支持", kind: .page, summary: "赞赏", intro: "", icon: "heart", groups: groups)
    }

    static func build_about() -> SCollection {
        var groups: [SGroup] = []
        do {
            var items: [SItem] = []
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "log", title: "故障报错日志", sub: "", type: .link, scope: .both, status: .live, def: "", options: opts, notes: [], dest: "log", inline: false, reconfigure: false, icon: "doc.text", min: 0, max: 0))
            }
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "version", title: "版本更新", sub: "{version}", type: .link, scope: .both, status: .live, def: "", options: opts, notes: [], dest: "version", inline: false, reconfigure: false, icon: "arrow.down.to.line", min: 0, max: 0))
            }
            do {
                var opts: [SOption] = []
                items.append(SItem(id: "about", title: "关于澄影", sub: "", type: .link, scope: .both, status: .live, def: "", options: opts, notes: [], dest: "about", inline: false, reconfigure: false, icon: "info.circle", min: 0, max: 0))
            }
            groups.append(SGroup(head: "关于", foot: "", items: items))
        }
        return SCollection(id: "about", title: "关于", kind: .inline, summary: "", intro: "", icon: "", groups: groups)
    }

    static func buildAll() -> [SCollection] {
        var all: [SCollection] = []
        all.append(build_appearance())
        all.append(build_wave())
        all.append(build_shoot())
        all.append(build_photo())
        all.append(build_palette())
        all.append(build_zoom())
        all.append(build_pano())
        all.append(build_device())
        all.append(build_dual())
        all.append(build_support())
        all.append(build_about())
        return all
    }

    /// 只有存储键、没有设置页入口的键：(id, 默认值)
    static let extraDefaults: [(String, String)] = [
        ("logOn", "1"),
        ("nativeSave", "1"),
    ]
}
