// 自动生成，请勿手改 —— 改 tools/content_src 下的 json 后运行 tools/gen_content.py。
import Foundation

struct UpdateItem { let title: String; let body: String }
struct UpdateEntry { let version: String; let date: String; let group: String; let items: [UpdateItem] }
struct AboutSection { let heading: String; let paragraph: String }

enum ContentData {
    /// 更新记录，新的在前（来源 updates.json）
    static let updates: [UpdateEntry] = [
        UpdateEntry(version: "7.2.0", date: "2027-01-02", group: "new", items: [
            UpdateItem(title: "", body: "视频模式下，点相册和快门之间的跑步图标切换运动防抖。白色斜杠代表关闭，实际启用后变黄。镜头和录像规格会影响可用档位。"),
            UpdateItem(title: "", body: "改善 1× 与超广角之间的连续变焦、录像启动与写入。录制时轻点快门圆环内任意位置即可停止，不用对准小红方块。"),
        ]),
        UpdateEntry(version: "7.1.0", date: "2026-12-31", group: "old", items: [
            UpdateItem(title: "", body: "相册顶部新增设置，可单独开关 HDR 显示，管理浏览、实况、玻璃材质、消除与扩图模型以及系统照片权限。"),
            UpdateItem(title: "", body: "照片、实况和夜景支持 HDR：HDR 开关打开时写入增益图，系统「照片」按 HDR 显示（iOS 18 起）。亮部按成片扩展，滤镜和水印保留。"),
        ]),
        UpdateEntry(version: "7.0.0", date: "2026-12-31", group: "old", items: [
            UpdateItem(title: "", body: "画质面板新增 HDR 开关，照片、实况、录像和夜景共用；在当前镜头规格支持时生效。"),
            UpdateItem(title: "", body: "录像模式顶部新增「杜比视界」开关：单摄录 10 位 HLG，杜比视界元数据取决于设备和编码能力。滤镜、影调和数码裁切不写入成片。"),
            UpdateItem(title: "", body: "多功能面板新增 LUT 按钮：底部横滑选择影调，末尾卡片导入自己的 LUT。"),
            UpdateItem(title: "", body: "新增「备份与迁移」：设置、个人方案、导入的 LUT 和 360° 全景（含原片）打包成 ZIP，逐项勾选导出和导入，可与安卓 4.2.0 互传 LUT 和全景。"),
        ]),
        UpdateEntry(version: "6.9.0", date: "2026-12-29", group: "old", items: [
            UpdateItem(title: "", body: "修复：从专业模式返回拍照后画面很卡。返回时会把摄像头的取景规格、自动对焦、曝光和白平衡恢复回来，从 360° 全景返回同样处理。"),
            UpdateItem(title: "", body: "修复：录下的视频在系统「照片」里没有机型和镜头信息。录像改为 .mov，写入机型、镜头型号和等效焦距。"),
            UpdateItem(title: "", body: "专业模式改版：ISO、快门、EV、白平衡、对焦常驻显示实时读数，手动时变黄；点开是带震动的刻度尺拨盘，「自动」一键复位。M 档的 EV 格显示测光偏差。"),
            UpdateItem(title: "", body: "电影模式改为独立拍摄界面：时间码、帧率、快门角、ISO、白平衡、手动对焦、影调监看与写入成片、画幅线；点按开始和停止，横持录横屏。影调强度、导入 LUT 和防抖在「影调」里。"),
            UpdateItem(title: "", body: "相册「关于」按系统「照片」的信息面板重新排版，加入拍摄地点地图，原有的拍摄记录和文件信息保留在下方。"),
            UpdateItem(title: "", body: "修复：专业模式返回、相册和选项按钮显示为空白圆，顶部开关选中项没有文字，对焦峰值方向与画面不一致。"),
            UpdateItem(title: "", body: "双摄：前置画面几乎是单一颜色时会提示检查遮挡，并把实际规格和负载记入故障日记。SE (2020) 上反馈的问题还在排查。"),
        ]),
        UpdateEntry(version: "6.8.1", date: "2026-12-23", group: "old", items: [
            UpdateItem(title: "", body: "「图库、精选集、搜索」与「年、月、全部」使用相同规则。底座始终清透，滚动相册时，底座会持续折射经过下方的照片。"),
            UpdateItem(title: "", body: "平时只在选中项下方显示高亮。静止、点按切换和滑块归位时，滑块本身不折射，文字与图标保持原尺寸。"),
            UpdateItem(title: "", body: "长按或横向拖动时，滑块同时折射经过的图标、文字与底下的照片。抬手、取消或切到后台，立即去掉滑块的临时折射。原地长按松开不切页，拖动松开后再切换。"),
        ]),
        UpdateEntry(version: "6.8.0", date: "2026-12-23", group: "old", items: [
            UpdateItem(title: "", body: "「图库、精选集、搜索」与「年、月、全部」两排的底座和滑块在液态玻璃模式下都能折射下方照片。长按或拖动时突出滑块，文字与图标保持原尺寸。原地长按松开只预览，横拖松开切换。"),
            UpdateItem(title: "", body: "照片向上滚动时会经过悬浮标题和按钮下方，顶部不再预留固定黑条。主标签按位置切换，右侧页面从右进入，反向从左进入。保留年月缩放和精选集卡片原位展开。"),
            UpdateItem(title: "", body: "iOS 26 系统液态玻璃使用原生清透材质。经典折射和较早系统使用已显示的照片缩略图计算折射。保留毛玻璃、纯色和辅助功能选项。"),
            UpdateItem(title: "", body: "多功能面板新增「苹果摄影风格」。从「照片」或「文件」选取不超过 35 MB 的原始 HEIC，本地补充风格信息，另存到系统照片或导出文件。保留原片、相册原有入口和基础调色盘。实况只处理静帧。系统「照片」能否在编辑时显示摄影风格取决于原图、机型和系统。"),
            UpdateItem(title: "", body: "在「多功能面板 → 电影模式 → 运动防抖」新增「运动」。优先选择苹果扩展增强或扩展防抖，显示前后镜头实际档位。受限时退回增强、标准或关闭。更强防抖可能收窄视野并增加预览延迟，效果取决于当前镜头和拍摄规格。"),
            UpdateItem(title: "", body: "旧个人方案保留工具顺序，新入口追加到末尾。新方案可记住运动档。"),
            UpdateItem(title: "", body: "「版本更新」点整行或右箭头即可在原处展开、收起更新内容，可同时对照多个版本。检查更新后也在当前页显示说明。"),
            UpdateItem(title: "", body: "「关于澄影」新增可点按重播的镜头动效，介绍非线性丝滑变焦、360° 全景与双摄片门全开的原创设计，提供作者 GitHub、源码、问题反馈和第三方许可入口。"),
        ]),
        UpdateEntry(version: "6.7.6", date: "2026-12-21", group: "old", items: [
            UpdateItem(title: "", body: "相册底部「图库、精选集、搜索」和「年、月、全部」的选中底色放在图文下方。静止、点按切换和松手归位时，图标和文字均以原尺寸显示。"),
            UpdateItem(title: "", body: "液态玻璃模式下，长按或横向拖动才会出现折射。长按后原地松手可预览而不切换，拖到其他选项松手再切换。"),
            UpdateItem(title: "", body: "抬手、取消、离开页面或切到后台时立即关闭透镜，清除局部放大画面。iOS 26 系统模式使用原生玻璃，经典折射及较早系统使用局部放大，保留减少动态效果和减少透明度。"),
        ]),
        UpdateEntry(version: "6.7.5", date: "2026-12-21", group: "old", items: [
            UpdateItem(title: "", body: "图库、精选集、搜索和年、月、全部使用常驻滑块。点按平滑切换，拖动松手只移动到最近的中心，已对齐就原地停住。"),
            UpdateItem(title: "", body: "滑块移到图标和文字上方。iOS 26 系统液态玻璃模式使用原生清透效果，经典折射和较早系统拖动时局部放大符号与下方相册画面。保留毛玻璃、纯色和减少透明度。"),
            UpdateItem(title: "", body: "精选集的常用、相簿和媒体类型从点中的位置放大打开。左上角返回或点原标签缩回，收起后再重置筛选，保留原浏览位置。打开途中也能反向收回。"),
        ]),
        UpdateEntry(version: "6.7.4", date: "2026-12-21", group: "old", items: [
            UpdateItem(title: "", body: "夜景合成后按画面亮度和高光比例调整阴影及曝光，减少亮部泛白，保留日间合成与调色方案。"),
            UpdateItem(title: "", body: "相册标题选择「由澄影拍摄」先显示可确认的作品，再分批补齐旧照片。切换筛选可取消旧任务。被改名、清除元数据或未授权的作品可能无法识别。"),
            UpdateItem(title: "", body: "图库、精选集、搜索和年月选择按住可拖动玻璃滑块，松开后切换。相机模式滑动增加跟手反馈。"),
            UpdateItem(title: "", body: "故障报错日志保持原有玻璃样式，分批加载，点开单条只更新该行。发热通知、状态和提示框切回主线程，防止后台更新布局。"),
            UpdateItem(title: "", body: "相册编辑中的液态玻璃药丸增加边缘折射和高光，加入 Apple、Leica 风格标识。原拍摄水印开关移至「编辑 → 水印 → 更多」，保留原设置。"),
        ]),
        UpdateEntry(version: "6.7.3", date: "2026-12-20", group: "old", items: [
            UpdateItem(title: "", body: "相册底栏支持拖动切换。年、月、全部直接在原位过渡，图库来源箭头使用玻璃按钮。精选集后台刷新时保留上次分类，权限变化时清除缓存。"),
            UpdateItem(title: "", body: "个人方案增大行距，点「重置引导」可重新设置或跳过，不删除方案。"),
            UpdateItem(title: "", body: "常规实况直接保存为系统实况照片，移除单摄和双摄重复的保存方式设置。保留创作输出和失败时的静态照片保护。"),
            UpdateItem(title: "", body: "照片补入 ISO、曝光时间、光圈和估算等效焦距。新录像记录机型、软件及开录参数。打开「拍摄保留位置」且定位可用时，录像也会在系统照片中附带位置。"),
        ]),
        UpdateEntry(version: "6.7.2", date: "2026-12-20", group: "old", items: [
            UpdateItem(title: "", body: "设置新增「拍摄保留位置」。默认关闭，允许定位后在系统照片中查看拍摄地。没有近期定位仍可保存，分享原图可能包含位置。"),
            UpdateItem(title: "", body: "轻点图库标题选择「全部照片」或「由澄影拍摄」。按拍摄文件标识识别，旧图改名后可能无法识别。"),
            UpdateItem(title: "", body: "拍摄水印可选液态玻璃药丸或简洁文字，可加深底色。优化圆角边缘和背景模糊。应用于照片与实况封面，RAW 和动态片段不加印。"),
            UpdateItem(title: "", body: "相册的魔法橡皮擦入口改为「消除」。可选择背景人物或灰尘斑点，双指横滑对比原图。默认保护最大人物区域，建议先手动修正选区，再点消除所选。"),
        ]),
        UpdateEntry(version: "6.7.1", date: "2026-12-20", group: "old", items: [
            UpdateItem(title: "", body: "从精选集打开最近 7 天等分类后，轻点左上角箭头回到精选集。搜索结果也可返回搜索页。"),
            UpdateItem(title: "", body: "全部、月、年之间切换时，屏幕上对应的照片随卡片缩放移动。开启减弱动态效果时直接切换。"),
            UpdateItem(title: "", body: "图库默认从旧到新排列，打开时定位到底部最新照片。仍可手动切换排序。"),
        ]),
        UpdateEntry(version: "6.7.0", date: "2026-12-20", group: "old", items: [
            UpdateItem(title: "高倍变焦", body: "平滑衔接 9× 到 10×，高倍小窗开启时不再突然回退硬件倍率。大跨度点按按视场比例加减速。"),
            UpdateItem(title: "年与月", body: "从年度封面进入月历拼图，轻点日期定位照片，长按可筛选全年或当天。"),
            UpdateItem(title: "连续胶片条", body: "左右滑动缩略图可惯性浏览至首尾，停稳后载入清晰照片和实况。"),
            UpdateItem(title: "图库预热", body: "已有读取权限时后台整理图库，精选集与搜索共用分类。减少重复加载和滚动时的玻璃叠加。"),
        ]),
        UpdateEntry(version: "6.6.0", date: "2026-12-19", group: "old", items: [
            UpdateItem(title: "变焦手感", body: "点按先高亮、画面平滑变焦。转盘慢拖微调、快扫跟随，反向及时制动。"),
            UpdateItem(title: "专业模式", body: "兼容设备新增 0.5× 超广角，常规自动录像优先使用系统虚拟多摄。"),
            UpdateItem(title: "高级调色", body: "底部卡片直接预览当前取景，调好可立刻拍摄。增加逐项重置。"),
            UpdateItem(title: "界面", body: "右上角小窗显示帧率与可用时长，点按可查看详情。方案入口和新面板跟随玻璃设置。"),
            UpdateItem(title: "图库", body: "底部切换图库、精选集和搜索。1 至 24 列缩放、动态日期、缩略图跳转和下拉归位。"),
            UpdateItem(title: "编辑与实况", body: "覆盖后可在更多里还原系统原件。翻页松手即按目标页启动预览。"),
            UpdateItem(title: "个人方案与版本", body: "首页可生成方案二维码，版本页完整展示历史记录。"),
        ]),
        UpdateEntry(version: "6.5.0", date: "2026-12-18", group: "old", items: [
            UpdateItem(title: "高级调色", body: "吸管取色、局部色相替换、阴影中调高光分级、RGB 波形、撤销重做、版本对照与 .cube 导出。基础调色和已有预设保留。"),
            UpdateItem(title: "实况编辑", body: "拖动时间轴或逐帧选择封面，按清晰度和睁眼估计推荐画面。新增长曝光、音量和淡入淡出、安静段降噪、高帧素材慢放及成片规格检查。"),
            UpdateItem(title: "多帧与场景", body: "精细模式按内存使用亚像素配准叠帧。相机工具可分析明暗、运动、人脸和低反差，给出拍摄建议。"),
            UpdateItem(title: "专业模式", body: "增加中央放大、峰值颜色、LUT 和曝光监看、录音电平条、兼容镜头的 Apple Log 和 24/48 MP 请求。包围曝光和焦点序列可额外合成，新增星夜、星轨和间隔视频。"),
            UpdateItem(title: "相册", body: "支持年月日、地图、机型、RAW、个人方案筛选，本机相簿、系统收藏、相似画面与相同静态图查找、同步缩放对比和批量导出。"),
            UpdateItem(title: "个人方案", body: "样张对照和参数差异、只导入调色或界面、复制、介绍和历史版本、分享海报及手动云盘文件夹同步。"),
            UpdateItem(title: "全景", body: "预览只刷新受影响区域，紫色标记重叠差异。加入多视角背景判断、双屏查看和本机全景之间的导览链接。"),
            UpdateItem(title: "拍摄检查", body: "增加存储估算、成片帧率与分辨率检查、镜头能力和可分享的性能报告。符合条件的保存失败会自动重试一次。"),
            UpdateItem(title: "时光复拍", body: "按可用记录匹配参考焦距、恢复本机拍摄参数、查看照片地点，连续对齐后可自动拍一张，支持拼图与渐变视频。"),
        ]),
        UpdateEntry(version: "6.0.3", date: "2026-12-18", group: "old", items: [
            UpdateItem(title: "实况翻页", body: "翻页停稳后默认静音预览拍照帧前后各半秒，继续滑动即停。轻点橙黄色实况标记或按住照片，仍可完整播放。"),
            UpdateItem(title: "预览时长", body: "在「设置 → 拍摄工作室 → 快门与操作 → 实况翻页预览」选择居中 1 秒、居中 1.5 秒、系统短预览、完整播放或关闭。"),
            UpdateItem(title: "兼容性", body: "缺少拍照时间标记时取视频中点，无法及时读取片段时使用系统短预览。预览不会更改原片。"),
        ]),
        UpdateEntry(version: "6.0.2", date: "2026-12-18", group: "old", items: [
            UpdateItem(title: "调色盘", body: "保留基础调色板、底色、质感、颗粒和重置，在面板右上角增加「高级」。新增调色独立叠加，可以单独清空。"),
            UpdateItem(title: "实况", body: "轻点全屏照片左上角的橙黄色实况图标或文字重播，保留按住播放和翻页自动播放。可在拍摄工作室选择标记位置。"),
            UpdateItem(title: "玻璃", body: "在系统材质之外提供 5.0 经典折射选项，默认仍优先使用系统效果。"),
        ]),
        UpdateEntry(version: "6.0.1", date: "2026-12-18", group: "old", items: [
            UpdateItem(title: "玻璃", body: "删除旧的截图折射路径，预览显示当前可用材质。原生液态玻璃按钮使用系统按压效果。"),
            UpdateItem(title: "辅助功能", body: "改进降低透明度、减弱动态效果、退出极简取景和左手浮钮布局。"),
            UpdateItem(title: "实况与作品", body: "进度按所选快门前时长显示，方案作品相册单独标记。"),
        ]),
        UpdateEntry(version: "6.0.0", date: "2026-12-18", group: "old", items: [
            UpdateItem(title: "界面", body: "系统玻璃材质、快门样式、左右手、触觉与极简界面。"),
            UpdateItem(title: "方案", body: "参数二维码、作品记录、布局导出与旧照复拍。"),
            UpdateItem(title: "拍摄", body: "多帧融合、高分辨率长曝光、实况规格选择、回溯与性能读数。"),
            UpdateItem(title: "相册", body: "原尺寸照片编辑、HSL 与曲线、局部和胶片调色、实况逐帧和合并视频。"),
            UpdateItem(title: "全景", body: "首帧辅助对齐、拼接上限选择、图文导览点、离线网页与漫游视频。"),
        ]),
        UpdateEntry(version: "5.0.0", date: "2026-12-18", group: "old", items: [
            UpdateItem(title: "个人方案", body: "分类、取景封面、配方卡片、完整包、滑动切换、撤销与桌面和锁屏入口。"),
            UpdateItem(title: "相机", body: "搜索设置、浮动按钮、硬件快门、存储提醒、保存进度与中断恢复。"),
            UpdateItem(title: "专业模式", body: "兼容设备支持 ProRAW，新增焦点包围、柔水和光轨合成。"),
            UpdateItem(title: "全景", body: "红色缺口预览、断点续拍、补拍、GPano、小行星及地平线校正。"),
            UpdateItem(title: "相册", body: "分屏对比、配方提取和批量调色、实况选帧、裁剪和静音。"),
        ]),
        UpdateEntry(version: "4.4.0", date: "2026-12-18", group: "old", items: [
            UpdateItem(title: "首次使用", body: "三步选择拍摄规格、取景辅助和界面风格。可随时跳过，也可直接导入 JSON 恢复方案。覆盖升级不重复引导。"),
            UpdateItem(title: "个人方案", body: "在设置首页保存、切换、更新、重命名或删除多套方案，支持前后摄调色和专业预设。"),
            UpdateItem(title: "导入与导出", body: "用「文件」保存或读取 JSON，支持导入预览、同名另存和参数校验。自定义 LUT 与皮肤需另行导入。"),
        ]),
        UpdateEntry(version: "4.3.1", date: "2026-12-18", group: "old", items: [
            UpdateItem(title: "专业模式", body: "常驻重置，修正白平衡偏绿、曝光档位、手动对焦与测光、预设恢复和控制范围。"),
            UpdateItem(title: "360° 全景", body: "稳定圆圈提示，增加重叠区域配准、角度校正与自适应羽化，减少重影。"),
            UpdateItem(title: "界面", body: "优化更新说明滚动，移除自定义玻璃滑块和三个多余入口。"),
            UpdateItem(title: "相册", body: "扩充关于信息。模型下载显示进度条、MB、速率和预计剩余时间。"),
        ]),
        UpdateEntry(version: "4.3.0", date: "2026-12-17", group: "old", items: [
            UpdateItem(title: "全景", body: "新增黄色边框空间定格、无需陀螺仪的白框分格与橙框定格，可校正定位。"),
            UpdateItem(title: "拍摄", body: "电影影调、LUT 导入、智能锐化、运动防抖、长按快门智能选片。实况最高 1080p60，依设备和规格而定。"),
            UpdateItem(title: "原色还原", body: "调色盘从保留的原件改色。调色 JPEG 含可提取的未调色原图，分享前请留意。视频、HEIC 及实况动态原件保存在本机。"),
            UpdateItem(title: "相册", body: "滑动工具栏、六款新水印和实况水印。兼容 HEIC 可试用苹果摄影风格转换，系统识别情况以真机为准。"),
            UpdateItem(title: "外观", body: "玻璃透明度、折射强度和宽度、字体和控件大小、皮肤导入与角色互动。"),
        ]),
        UpdateEntry(version: "4.2.0", date: "2026-12-17", group: "old", items: [
            UpdateItem(title: "照片来源", body: "新照片写入拍摄机型与澄影标记。相册根据文件名、登记记录和文件头识别旧作，给匹配的项目加橙框。"),
            UpdateItem(title: "版本更新", body: "在设置中检查最新正式版、阅读更新说明并下载未签名 IPA。支持配置国内镜像，下载后校验并保存到文件。"),
            UpdateItem(title: "360° 全景", body: "列表支持多选分享、导出和删除。镜头栏可点选或长按滑动，拍齐最后一个目标后也可撤销。"),
            UpdateItem(title: "设置", body: "顶部标题精简为「设置」。"),
        ]),
        UpdateEntry(version: "4.1.0", date: "2026-12-17", group: "old", items: [
            UpdateItem(title: "专业模式", body: "相机交接完成后启动预览。顶部切换照片、视频和曝光模式，底部分组调节参数，保留原有变焦滑杆。"),
            UpdateItem(title: "长焦取景", body: "放大后，左上角显示裁切前的实时后摄画面，黄色框标出当前取景范围。"),
            UpdateItem(title: "夜景", body: "在主相机选择夜景，握稳手机。最多对齐合成 6 帧，并提亮暗部。"),
            UpdateItem(title: "相册编辑", body: "放大后从底部进入裁剪、调色盘、滤镜和空间重构。编辑结果另存副本。调色、滤镜和基础编辑也支持视频与实况照片。"),
            UpdateItem(title: "更多工具", body: "新增马赛克、水印、人物选区、魔法橡皮擦和扩图。降噪在编辑面板里。iOS 18 及以上可选下载 MI-GAN 修复模型。"),
        ]),
        UpdateEntry(version: "4.0.7", date: "2026-12-16", group: "old", items: [
            UpdateItem(title: "设置闪退修复", body: "打开“更多设置”时，标题和玻璃背景分开显示。顶栏保持无横线，返回按钮位于滚动列表上方。"),
            UpdateItem(title: "360° 全景方向提示", body: "抬头、低头和对准天顶、天底时都能看到目标圈。画面外用虚线圈和箭头提示方向，已拍目标显示绿勾。"),
            UpdateItem(title: "手动拍摄", body: "点右上角“自动”可切换到“手动”。两种模式都能点快门，偏离目标时会按当前方向补拍。拍满 3 张即可提前完成。"),
            UpdateItem(title: "全景切换镜头", body: "可在开拍前选择设备支持的超广角、主摄或长焦。开拍后换镜头会先询问是否重拍。长焦会增加上下目标，开拍前可查看总数。"),
        ]),
        UpdateEntry(version: "4.0.6", date: "2026-12-16", group: "old", items: [
            UpdateItem(title: "360° 全景补齐仰角缺口", body: "在水平一圈和天顶、天底之间各加一圈仰角 +45° 和俯角 −45° 的拍摄，上下不再有糊的带子。"),
            UpdateItem(title: "360° 全景支持广角和长焦", body: "拍摄张数随所选镜头的视角自动变化，长焦张数更多（相邻照片有约 40% 重叠）；长焦视角低于 30° 时也能正确读取视角，不再沿用上一个镜头的数值。"),
            UpdateItem(title: "拍摄提示更清楚", body: "水平圈提示左右转向，仰角 / 俯角 / 天顶 / 天底在画面中心显示目标，并写明手机朝向。"),
        ]),
        UpdateEntry(version: "4.0.5", date: "2026-12-16", group: "old", items: [
            UpdateItem(title: "360° 全景天顶 / 天底接缝修正", body: "上下照片的融合权重原来方向反了，接缝处用了上下照片最不可靠的部分，会在接缝上留下一道线；现在接缝处完全用水平结果，越靠近极点越信上下照片，过渡平滑。"),
            UpdateItem(title: "极冠范围修正", body: "上下照片的覆盖半径改为按短边方向计算，避免接缝外侧出现没有上下照片覆盖的硬边。"),
        ]),
        UpdateEntry(version: "4.0.4", date: "2026-12-16", group: "old", items: [
            UpdateItem(title: "360° 全景天顶 / 天底提示修正", body: "之前提示写「屏幕朝正上」，但后置镜头朝上时屏幕其实朝下，照着做会对着地面拍。现在提示改为「镜头朝正上（屏幕朝下）」「镜头朝正下（屏幕朝上）」。拍摄判定本身一直是按镜头朝向算的，没有改。"),
        ]),
        UpdateEntry(version: "4.0.3", date: "2026-12-16", group: "old", items: [
            UpdateItem(title: "慢动作 120fps 重做", body: "切到 1080p 120fps 格式（以前没有考虑分辨率，也没切会话预设，常常不生效）；开启期间只录像（长按快门），拍照会提示；关闭后恢复常规格式。"),
            UpdateItem(title: "LOG 曲线（拍照）", body: "拍的 JPEG 照片套用 LOG 色调曲线，暗部抬起、高光压下。取景画面和视频暂未套用。"),
            UpdateItem(title: "麦克风电平", body: "信息栏显示真实的麦克风音量（dB），不再是系统默认值。"),
            UpdateItem(title: "A 档改名为 EV", body: "iPhone 不能手动设光圈，A 档实际只调曝光补偿，标签改成 EV 以免误解。"),
        ]),
        UpdateEntry(version: "4.0.2", date: "2026-12-16", group: "old", items: [
            UpdateItem(title: "设置页标题液态玻璃罩真正生效", body: "滚动设置列表时，内容从标题栏下面滚过，标题罩和返回按钮里实时显示下方的文字（之前滚动区在标题栏下面，罩子里永远是空的，也只在滚停后才刷新）。"),
            UpdateItem(title: "顶栏横杠已确认去掉", body: "标题下方没有任何横线 / 黑条，不再挡住下方内容。"),
        ]),
        UpdateEntry(version: "4.0.1", date: "2026-12-16", group: "old", items: [
            UpdateItem(title: "对焦峰值改成真正的边缘检测", body: "以前的「峰值」其实是按过曝比例泛光，和对焦无关；现在在画面上找清晰边缘，对上焦的边缘会亮起青色小格子，没对上的发虚就不亮。"),
            UpdateItem(title: "包围曝光真正生效", body: "P / A 档下，一次快门连拍 −2 / 0 / +2 三张并分别存入相册；M / S 档或设备不支持时会提示并单张拍，不会崩。"),
            UpdateItem(title: "RAW 文件后缀修正", body: "RAW 连拍时系统同时给出 RAW 和 JPEG，以前两张都存成 .dng，JPEG 那张后缀是错的，现在按照片本身区分。"),
            UpdateItem(title: "说明更正", body: "4.0.0 说明里「对焦峰值」「包围曝光」的描述不准确，已在本版修正。"),
            UpdateItem(title: "仍未做（如实）", body: "LOG 曲线只是开关（画面处理未接入）；麦克风电平只显示系统默认增益；A 档实际只调曝光补偿（iPhone 无法手动设光圈）。"),
        ]),
        UpdateEntry(version: "4.0.0", date: "2026-12-16", group: "old", items: [
            UpdateItem(title: "实况连拍闪退（修，并入自 3.11.5）", body: "拍照和合成视频时就把同一个「实况标识」写进去，存相册时直接交给系统——不排队、不重压缩、不重封装；兜底路线最多同时加工 2 个。30/60 帧连拍十几张也不会把内存撑爆。"),
            UpdateItem(title: "专业模式上线", body: "多功能面板 → 专业模式。P/A/S/M 四档：P 全自动、A 光圈优先（EV 补偿）、S 快门优先、M 全手动。手动白平衡（色温 + 色调）、手动曝光（ISO / 快门 / EV）、手动对焦滑杆；设备不支持的项会灰掉并提示。进入专业模式时相机会话先交接给专业模式，退出后自动回到拍摄界面。"),
            UpdateItem(title: "专业模式取景辅助", body: "对焦峰值（边缘泛青高光）、斑马纹（过曝区域斜线，过曝越多越明显）、直方图（亮度 / RGB 可切）、三分网格线、俯仰仪（实时俯仰 + 水平角度）、过曝闪烁警告（大面积溢出时提示降曝光）。"),
            UpdateItem(title: "专业模式进阶", body: "照片格式 JPEG / HEIF / RAW（设备不支持 RAW 时自动退回 JPEG 并提示）；包围曝光开关；间隔拍摄（1–60 秒自动连拍）；预设保存 / 载入 / 恢复自动；信息栏实时显示当前 ISO、快门、白平衡。"),
            UpdateItem(title: "拍摄界面左右滑动切换视频 / 照片", body: "调色盘没开时，在取景框上左右滑动就能切换「视频 / 照片」（iPhone 相机同款）；录像中不能切，滑块会弹回。调色盘开着时左右滑动仍是切换调色盘预设，互不影响。"),
            UpdateItem(title: "设置页顶部「黑色横杠」已去掉", body: "标题下面那条贯穿全宽的灰线删掉了，不再压住标题和返回按钮。"),
            UpdateItem(title: "设置标题的液态玻璃罩", body: "每个设置页顶部中间的标题（更多设置 / 界面与外观 / 双摄设置…）外面加了一圈液态玻璃长条罩，实时显示下方的内容——滚动设置列表时，玻璃罩里能看到下面滚过的文字。返回按钮保持原来的液态玻璃样式。"),
            UpdateItem(title: "360° 全景细节修正", body: "「完成」按钮的可用判定简化（水平拍满 3 张即可）；撤销在天顶 / 天底阶段也能用（撤销后提示条会跟着显示当前阶段）；提示条会显示「天顶已拍」等状态。"),
        ]),
        UpdateEntry(version: "3.11.0", date: "2026-12-15", group: "old", items: [
            UpdateItem(title: "灵动岛设置改成开关", body: "更多设置 → 界面与外观 → 灵动岛，现在是一个开关（原来要选「无 / iPhone 17 Pro / iPhone 18 Pro」，已去掉机型选择）；打开就在拍摄界面顶部中间显示岛，关掉只显示左上角计时。以前选过任意机型的，升级后灵动岛保持打开。"),
            UpdateItem(title: "灵动岛会自动变长变短", body: "以前显示的内容超过岛的宽度就被截掉看不见了；现在岛按内容自动变宽变窄（最宽约为原来的两倍），特别长时再换成两行并稍微加高，进度文字始终完整显示。"),
            UpdateItem(title: "更多设置重新分类排版", body: "设置主页按「拍摄 / 实况 · 照片 / 界面与外观 / 变焦与镜头 / 360° 全景 / 双摄 / 设备与检测 / 关于与支持」分成八个章节，每章一个标题加一条分割线，同类设置都收到自己的章节里，找设置不用再从头划到尾。"),
            UpdateItem(title: "360° 全景补全成真正的 360°", body: "原来只拍水平一圈，天顶和天底是补色；现在水平拍完后引导把镜头对准正上方拍天顶、对准正下方拍天底，上下也能拼进全景，查看器里往上 / 往下看不再是糊的。天顶、天底没拍也能出图，只是那两块是补色。"),
            UpdateItem(title: "360° 全景可以选择镜头", body: "进入拍摄前可以选用超广角、主摄还是长焦来拍（设备没有的镜头置灰）：超广角拍得快（每 30° 一张），主摄画质均衡，长焦拍得最慢但远处细节最多；选定后提示条上会显示当前用的镜头。"),
            UpdateItem(title: "360° 全景拼接融合开关已开放", body: "更多设置 → 360° 全景 → 拼接融合可选「柔和羽化（推荐）/ 细节优先（两频段）」，原来这一项是灰的。"),
        ]),
        UpdateEntry(version: "3.10.0", date: "2026-12-10", group: "old", items: [
            UpdateItem(title: "设置里新增「波浪动画」", body: "设置 → 界面与外观 → 波浪动画。里面有：开屏波浪动画（开关）、开屏波浪动画选择（快速冷启动 / 截图折射）、其他波浪动画（开关）、其他波浪动画选择（快速冷启动 / 折射）。「其他波浪动画」管除开屏外应用内所有的波浪（设置页 ↔ 故障日记、设置页 ↔ 关于页，以及其他）；关掉就直接切换页面。两类可以分别选效果。"),
            UpdateItem(title: "实况超过 3 秒没有声音（已修）", body: "声音样本直接留着系统采集管线给的缓冲区，留得久了（5 秒、8 秒的实况要留住 5 秒以上）缓冲池被占满，后面的声音就送不进来；现在收到声音就复制成自己的内存，立刻把缓冲区还给系统。"),
            UpdateItem(title: "30 / 60 帧实况动态视频模糊（已修）", body: "实况视频的码率以前固定为「宽 × 高 × 8」，和帧率无关，60 帧时每帧只分到 15 帧的四分之一；现在码率跟着帧率走（每像素每帧约 0.45 比特，15 帧的画质不变）。"),
            UpdateItem(title: "视频 / 照片滑块", body: "苹果端已经是液态玻璃胶囊滑块（3.9.0），这一版没有变化。"),
        ]),
        UpdateEntry(version: "3.9.0", date: "2026-12-09", group: "old", items: [
            UpdateItem(title: "360° 全景查看器：视野范围放大很多。", body: "放大可以到 5°（原来最小 25°），缩小可以到 170°（原来最大 110°），能一眼看到更广的范围；默认视野仍是 75°。"),
            UpdateItem(title: "宽视野下的画面更清晰", body: "视野很宽时，画面边缘原来会被过度模糊（细节层级按画面中心算的）；现在改成每个像素按自己的位置计算，边缘也是清楚的。"),
            UpdateItem(title: "拖动更跟手", body: "手指拖动时画面会粘着手指走（原来视野一宽就越拖越慢）；视野超过 120° 后不再继续加快，免得转得太猛。默认视野下拖动比以前略快一点（约 17%）。"),
            UpdateItem(title: "放大太多会糊", body: "全景图本身只有 4096 到 6144 像素宽，放到很近时会看到颗粒，这是图片分辨率的限制，不是 bug。"),
            UpdateItem(title: "拍摄模式「视频 / 照片」改成液态玻璃滑块（iPhone 相机同款）", body: "没有底板，一枚液态玻璃胶囊盖在选中的字上；点一下切换，也可以左右拖动胶囊（拖动时微微拉长），松手吸附到最近的一项；选中的字是强调色。录像中不能切换，胶囊会弹回。"),
            UpdateItem(title: "全部保留", body: "快速冷启动（实时波浪）/ 截图折射、360° 全景拍摄与拼接、缩放展开、调色盘滑动、滤镜影调。"),
        ]),
        UpdateEntry(version: "3.8.1", date: "2026-12-08", group: "old", items: [
            UpdateItem(title: "「快速冷启动」改成和安卓一样的真波浪", body: "设置进故障日记 / 关于、返回、开屏，都是旧页面被波浪边缘（彩色光环 + 折射）推走，下面是实时的新页面，边播边能点；不再是圆形遮罩。"),
            UpdateItem(title: "返回设置不再黑屏", body: "要回到的设置页是离屏的，以前直接截离屏页面是空白图；现在先渲染一次再截。"),
            UpdateItem(title: "波浪动效删掉了「无」", body: "只剩「快速冷启动」和「截图折射」；以前选过「无」的自动改成「快速冷启动」。"),
        ]),
        UpdateEntry(version: "3.8.0", date: "2026-12-07", group: "old", items: [
            UpdateItem(title: "360° 全景可以拍了（水平一圈）", body: "在「360° 全景」页点「拍摄全景」进入拍摄。手机竖直握稳，对准起点点快门拍第一张，然后原地慢慢转一圈：屏幕上有 12 个圆圈（每 30° 一个），对准一个并稳住约半秒，会自动拍下；拍满 12 张自动拼接，也可以随时点「完成」。"),
            UpdateItem(title: "用陀螺仪引导、自动拍摄", body: "提示会告诉你「向右转 / 向左转 多少度」；转得太快不会拍；拍第一张时会锁定曝光和白平衡，后面每张一致。可以「撤销」上一张。"),
            UpdateItem(title: "拼接在手机上完成", body: "按每张照片的朝向和相机视角投影到全景图上，接缝处平滑融合，自动匹配曝光和白平衡，没拍到的地方用周围的颜色填上。拼好后自动保存并打开查看。"),
            UpdateItem(title: "修复：360° 全景查看器的颜色不对（偏紫、偏蓝）", body: "导入的全景在查看器里红色和蓝色对调了，现在改成程序自己按固定的红、绿、蓝顺序转好再交给显卡，颜色和原图一致；拍摄全景时照片转像素那一步也加了「上下方向」的自动检测，避免拼出来上下颠倒。"),
            UpdateItem(title: "全部保留", body: "多功能面板缩放展开、调色盘滑动、滤镜影调、开屏截图折射 / 快速冷启动 / 无、设置进故障日记和关于的波浪。"),
        ]),
        UpdateEntry(version: "3.7.2", date: "2026-12-07", group: "old", items: [
            UpdateItem(title: "开屏「截图折射」露出完整主界面", body: "折射扫过的地方露出的是完全打开相机后的整个拍摄界面（取景画面 + 顶栏 + 底栏 + 快门 + 变焦条等），不再只有取景框里的相机画面；等相机画面出来再截，最多等 5 秒，超时就回落到圆形遮罩。"),
            UpdateItem(title: "设置进「故障日记 / 关于」，波浪边播边露出新页面", body: "修好了波浪扫过的地方露不出新页面、播完还停在原页面、过一会儿才跳过去的问题；返回方向同样处理。"),
        ]),
        UpdateEntry(version: "3.7.1", date: "2026-12-06", group: "old", items: [
            UpdateItem(title: "与安卓同步版本", body: "本版苹果端没有代码改动，只是和安卓一起升到 3.7.1。"),
        ]),
        UpdateEntry(version: "3.7.0", date: "2026-12-06", group: "old", items: [
            UpdateItem(title: "开屏动画（快速冷启动 / 截图折射 / 无）完善", body: "选「无」直接开始拍摄；「截图折射」用相机最后一帧做截图，两侧都有折射；「快速冷启动」用圆形遮罩露出真实的相机界面。"),
            UpdateItem(title: "清理", body: "删掉了旧的实时版波浪函数，不再有两套并存。"),
        ]),
        UpdateEntry(version: "3.6.2", date: "2026-12-06", group: "old", items: [
            UpdateItem(title: "与安卓同步版本", body: "本版苹果端没有代码改动，只是和安卓一起升到 3.6.2。"),
        ]),
        UpdateEntry(version: "3.6.1", date: "2026-12-05", group: "old", items: [
            UpdateItem(title: "多功能面板缩回不再闪烁", body: "修好了缩回到按钮的最后一刻，面板整张闪回、出现一个大胶囊再消失的问题（录屏里约 0.13 秒）；现在缩到按钮上就融进去，干净利落。"),
            UpdateItem(title: "展开不再回弹", body: "去掉了展开时「冲过头再弹回」，先快后缓、丝滑到位；和调色盘的滑入滑出用同一套手感。"),
            UpdateItem(title: "中途点击不再乱跳", body: "展开没完就关，从当前位置往回缩，不会先跳回起点再动。"),
            UpdateItem(title: "点「调色盘」首尾相接", body: "面板缩回进行到一半多时，调色盘就开始从下方升起，中间不再空一下。"),
        ]),
        UpdateEntry(version: "3.6.0", date: "2026-12-05", group: "old", items: [
            UpdateItem(title: "360° 全景（第一小版）", body: "多功能面板里的「360° 全景」不再是灰色了。点进去是全景列表，可以导入 .sphere 文件和普通的 2:1 全景图，拖动画面环视、双指缩放查看，也能导出 .sphere 或 JPG、重命名、删除。"),
            UpdateItem(title: "和网页版澄影的 .sphere 文件互通", body: "网页版导出的 .sphere 可以直接导入，这里导出的也能在网页版里打开。"),
            UpdateItem(title: "数据只在本机，不联网", body: "导入、查看都在手机里完成，列表保存在应用自己的目录里；想长期保存请用「导出」备份成 .sphere 文件。"),
            UpdateItem(title: "这一版还没有拍摄和拼接", body: "「拍摄全景」按钮先显示说明，会在后面的版本开放。"),
            UpdateItem(title: "全部保留", body: "多功能面板缩放展开、调色盘滑入滑出、滤镜影调、波浪动效（快速冷启动 / 截图折射 / 无）、关于澄影动画。"),
        ]),
        UpdateEntry(version: "3.5.0", date: "2026-12-05", group: "old", items: [
            UpdateItem(title: "调色盘面板丝滑动画", body: "调色盘从屏幕下方慢慢向上滑出、收起时向下滑走，只用位移和透明度，没有弹跳、没有闪现；展开中途再点从当前位置反向。开了「减少动态效果」/ 系统关闭动画时直接切换。"),
            UpdateItem(title: "融合 3.3.1", body: "波浪动效改为「快速冷启动 / 截图折射 / 无」，关于澄影进入时带波浪动画，设置 ⇄ 故障日记不再黑屏。苹果的系统液态玻璃折射已按 3.3.1 删除。"),
            UpdateItem(title: "保留", body: "多功能面板缩放展开、滤镜影调。"),
        ]),
        UpdateEntry(version: "3.4.0", date: "2026-12-03", group: "old", items: [
            UpdateItem(title: "多功能面板新增「滤镜影调」（并入 3.2.0）", body: "点开后是一排滤镜卡片，选哪张取景框马上变化，拍照和录像也带着滤镜，前后摄共用并记住；录制中不能更换。"),
            UpdateItem(title: "多功能面板改成「缩放展开」", body: "点底部右边的多功能按钮，面板从按钮位置带一点弹性放大展开，关闭时缩回按钮。开了「减少动态效果」会退回原来的抽屉动画；动画中连点按钮不会叠第二个面板。"),
            UpdateItem(title: "变焦小框不再被取景框盖住", body: "调整了它和取景框的前后层次。"),
        ]),
        UpdateEntry(version: "3.3.1", date: "2026-12-04", group: "old", items: [
            UpdateItem(title: "液态玻璃已删除", body: "苹果的系统液态玻璃折射不要了，改成「截图折射」（截图抓取页面，做折射效果）。"),
            UpdateItem(title: "波浪动效三个选项", body: "快速冷启动（默认，实时播放，没有折射）、截图折射、无（没有任何动效，直接开始拍摄）。"),
            UpdateItem(title: "设置 ⇄ 故障日记", body: "改成和设置同步的动画，不再黑屏、不再卡住。"),
            UpdateItem(title: "关于澄影", body: "进入时也有开屏式的波浪动画（截图折射）。截图会缓存，内容没改就不重新截。"),
        ]),
        UpdateEntry(version: "3.3.0", date: "2026-12-03", group: "old", items: [
            UpdateItem(title: "液态玻璃折射（新）", body: "「波浪动效」里原来的「微模糊」在苹果上改名为「液态玻璃折射」。设置 ⇄ 故障报告、开屏动画，都会有一个液态玻璃的玻璃罩跟着波浪走，波浪打开后慢慢消失，下面是实时画面。"),
            UpdateItem(title: "无模糊", body: "和上一版一样，没有折射，实时播放第二个页面。"),
            UpdateItem(title: "兼容", body: "液态玻璃需要 iOS 26 及以上，并用 Xcode 26 编译；低版本自动退回「无模糊」。"),
        ]),
        UpdateEntry(version: "3.2.0", date: "2026-12-03", group: "old", items: [
            UpdateItem(title: "多功能面板新增「滤镜影调」", body: "点开后是一排滤镜卡片——原画面、徕卡自然纪实、徕卡黑白、Kodak Portra 400、Fujifilm Classic Chrome、蔡司清透、CineStill 800T 电影夜景。点哪张就用哪张，取景框马上变化，选中的卡片有绿色描边，再点「原画面」就关掉。"),
            UpdateItem(title: "拍照和录像都带滤镜", body: "预览、拍出来的照片、录下来的视频用的是同一套颜色运算，所见即所得。滤镜和调色盘（预设、色调、颜色、质感、颗粒）可以同时用，效果叠加在一起。"),
            UpdateItem(title: "前后摄像头共用同一个滤镜，并且会记住", body: "下次打开还是上次选的那个。录制中不能更换滤镜，会提示「录制中无法使用滤镜」。"),
            UpdateItem(title: "注意", body: "卡片上的缩略图是用一张固定的样张算出来的颜色效果，只用来参考；清晰度、颗粒、光晕这类效果只在真正的画面里才看得到。6 个滤镜均为模拟风格，并非官方滤镜或官方参数。"),
        ]),
        UpdateEntry(version: "3.1.0", date: "2026-12-03", group: "old", items: [
            UpdateItem(title: "设置 ⇄ 故障报告的波浪改成实时版", body: "进入故障报告时，页面直接放好，波浪扫过的地方露出真实的故障报告页；返回时波浪收回，露出设置页。两个方向都是边播边能点。"),
            UpdateItem(title: "中途返回更顺", body: "进入的波浪还没播完就按返回，会从当前位置直接倒放回设置，不再直接跳回拍摄界面。"),
            UpdateItem(title: "灵动岛位置", body: "拍实况时的灵动岛挪到取景框里面的上方，加了细边；帧率分辨率和录制计时胶囊让位，不再被挡住。"),
        ]),
        UpdateEntry(version: "3.0.0", date: "2026-12-02", group: "old", items: [
            UpdateItem(title: "启动画面（新）", body: "打开 App 时先显示图标和澄影文字，停约 1 秒，再用波浪平滑过渡到拍摄界面（不需要的话可以关掉）。"),
            UpdateItem(title: "启动动画开关", body: "设置 → 外观 → 启动动画，默认关闭；关闭时快速打开，和以前一样。"),
        ]),
        UpdateEntry(version: "2.10.0", date: "2026-12-01", group: "old", items: [
            UpdateItem(title: "切换波浪动效（新）", body: "设置 ⇄ 故障报告 切换时播放波浪：前进时波浪扫过旧页、新页从光源处露出来；返回时波浪收回光源，边收边回到设置页。前进约 3.6 秒，返回约 2.5 秒。"),
            UpdateItem(title: "故障报告返回", body: "点左上角返回走波浪；左滑返回在故障报告页关闭，避免绕过波浪。"),
            UpdateItem(title: "说明", body: "波浪需要 iOS 17 及以上，并且没有开启「减少动态效果」；低版本仍是原来的切换。"),
        ]),
        UpdateEntry(version: "2.9.0", date: "2026-11-28", group: "old", items: [
            UpdateItem(title: "故障报错日志：搜索", body: "页面顶部有搜索框和「搜索」按钮，输入时间、标签、内容或级别（错误 / 警告 / 信息）都能找到；多个词用空格隔开，需要同时命中。「清除」恢复全部。"),
            UpdateItem(title: "故障报错日志：高亮与分组", body: "搜索结果里命中的文字用黄色底标出；列表按天分组，每天显示条数。"),
            UpdateItem(title: "故障报错日志：概览与标签", body: "顶部显示共几条、错误 / 警告 / 信息各几条、当前显示几条；标签按出现次数排列，点一下只看这个标签。"),
            UpdateItem(title: "故障报错日志：操作", body: "新增「复制当前结果」（复制你现在筛选出来的内容）；导出全部、清空保留。"),
        ]),
        UpdateEntry(version: "2.8.0", date: "2026-11-28", group: "old", items: [
            UpdateItem(title: "灵动岛（新）", body: "设置 → 外观 → 灵动岛样式 选「iPhone 17 Pro」或「iPhone 18 Pro」后，屏幕顶部中间出现黑色胶囊，拍实况时显示进度（录制几秒、收尾中、合成保存中）。选「无」就不显示，只用左上角的计时。"),
            UpdateItem(title: "实况更快", body: "实况写文件不再等待轮询（之前每一帧最多等 4 秒）；多张实况各自收尾、各自保存，前一张慢不再挡住后一张。每张实况会记一条耗时日志（取齐画面、写文件、从快门到存入相册用了多久）。"),
            UpdateItem(title: "设置删减", body: "删除「倍率镜头切换」和「登录账号」。"),
        ]),
        UpdateEntry(version: "2.7.4", date: "2026-11-26", group: "old", items: [
            UpdateItem(title: "检查更新", body: "点一下打开 iOS 版的 GitHub 库（Tiontec/lucida-camera-iOS），去那里下载新版本。"),
            UpdateItem(title: "更新日记补全", body: "1.0.0 到 2.7.0 每个版本的更新内容都补进了版本更新页，按版本从新到旧排列。"),
        ]),
        UpdateEntry(version: "2.7.3", date: "2026-11-26", group: "old", items: [
            UpdateItem(title: "双摄小窗默认在左边", body: "打开双摄时，小窗直接出现在左边（之前先出现在右边）。两端统一。"),
            UpdateItem(title: "设置删减", body: "去掉「录像时录制声音」开关（录像一律录声音）和「直录模式」（不需要这个功能）。两端统一。"),
        ]),
        UpdateEntry(version: "2.7.2", date: "2026-11-26", group: "old", items: [
            UpdateItem(title: "版本号同步", body: "iOS 本版没有功能改动，只同步版本号。"),
        ]),
        UpdateEntry(version: "2.7.1", date: "2026-11-26", group: "old", items: [
            UpdateItem(title: "变焦倍率扩充生效", body: "在设置里改了「变焦倍率扩充」，变焦条和转盘马上跟着变（之前要切一次双摄才生效），单摄也能滑到 100×。"),
            UpdateItem(title: "片门全开分开", body: "单摄的片门全开在「取景与拍摄」里单独一个开关；双摄的片门全开在「双摄设置」里。两者互不影响。"),
        ]),
        UpdateEntry(version: "2.7.0", date: "2026-11-26", group: "old", items: [
            UpdateItem(title: "相册导入改正", body: "之前「导入」是把本次拍的照片导进澄影相册，方向反了。现在点「导入」会弹出：\n· 从系统相册选择：照片和视频，可多选，复制进澄影的存储（照片库里的澄影记录），回到相册后出现在列表里并带橙框\n· 从文件选择：从「文件」App 里选照片或视频，同样复制进来\n· 不需要额外的读取权限，系统选择器自己授权；导入的视频可以直接播放"),
            UpdateItem(title: "「导入」按钮默认显示", body: "之前 iOS 相册的导入按钮是隐藏的"),
            UpdateItem(title: "", body: "其余与 2.6.0 一致（变焦放大取景框、100 刻度、大肥鱼皮肤、相册橙框）"),
        ]),
        UpdateEntry(version: "2.6.0", date: "2026-11-26", group: "old", items: [
            UpdateItem(title: "变焦放大取景框", body: "按 设置 → 变焦放大取景框 选的档位（10 / 20 / 25 / 30 / 50 / 80 / 100，默认 10），变焦超过该倍数时相机左上角出现小框，用黄色方框标出当前画面在整幅里的位置（变焦从画面中心放大，黄框在小框中心），拖动变焦时实时刷新"),
            UpdateItem(title: "", body: "新增文件 DualZoomMini.swift，DualCamViewController 在变焦回调里刷新小框"),
            UpdateItem(title: "", body: "其余与 2.5.0 一致（100 刻度、大肥鱼皮肤、相册橙框）"),
        ]),
        UpdateEntry(version: "2.5.0", date: "2026-11-26", group: "old", items: [
            UpdateItem(title: "变焦条补 100 刻度", body: "之前刻度按步长递推，30 之后跳过 100，现在补上主刻度（…30、50、80、100）"),
            UpdateItem(title: "底部变焦胶囊到 50 / 80 / 100", body: "设置上限够大时胶囊会显示这三档，之前只到 30"),
            UpdateItem(title: "新皮肤「大肥鱼」（MVP）", body: "设置 → 外观 → 皮肤 可选「原中版」/「大肥鱼」。大肥鱼强调色变蓝（#7FB6FF）、相机背景变深蓝、左下角有吉祥物。吉祥物位置和大小是近似值；顶部按钮、弹窗的蓝色玻璃样式本版还没做"),
            UpdateItem(title: "相册橙框", body: "澄影拍的照片和视频格子加 #FF8A3D 细框，系统相册里其它的照片视频不加框"),
        ]),
        UpdateEntry(version: "2.4.0", date: "2026-11-26", group: "old", items: [
            UpdateItem(title: "相册显示系统相册的全部照片和视频", body: "不再只显示澄影拍的，新的在前，最多 2000 条；删除会同时删掉系统相册里的那一份（系统会弹确认框）"),
            UpdateItem(title: "设置页刷新率", body: "工程里 CADisableMinimumFrameDurationOnPhone 本来就是开的，iOS 端不需要额外改动。如果 Pro 机型上设置页仍然是 60Hz，请反馈，再针对具体页面查"),
            UpdateItem(title: "", body: "其余与 2.2.1 一致（实况连拍修复、100× 变焦、新图标与开屏）"),
        ]),
        UpdateEntry(version: "2.2.1", date: "2026-11-26", group: "old", items: [
            UpdateItem(title: "实况连拍修复", body: "（5 秒只录 3 秒、连拍后几张失败、拍照拖慢实况）：\n· 收尾等待从 1.5 秒延长到 4 秒，并记录每张取到几帧多少秒，录短了写警告\n· 有实况在等时看门狗不重建编码器、不清样本库；看门狗阈值放宽到 5 秒\n· 照片合成改用独立的图像上下文，不再和取景、实况抢\n· Live Photo 元数据写入实际录到的时长，不再是请求时长"),
            UpdateItem(title: "变焦扩充到 100×", body: "硬件变焦到顶后，剩下的倍数用软件裁剪放大（digitalCrop），取景、录像、拍照、实况都走同一个函数；前置仍是 10×。超出硬件的部分是数码放大，画质会下降"),
            UpdateItem(title: "新图标与开屏", body: "黑角从四角泛洪识别后用归一化高斯卷积平滑延续；AppIcon 用不透明方形，开屏用圆角透明版 + 「澄影」字样，背景交给深色的 LaunchBG。生成脚本 tools/make_icons.py 可复现"),
            UpdateItem(title: "真机待确认", body: "连拍 5 张以上的耗时和成功率，有问题去 设置 → 故障报错日志 搜「实况」"),
        ]),
        UpdateEntry(version: "2.2.0", date: "2026-11-24", group: "old", items: [
            UpdateItem(title: "液态玻璃拉伸动画与按压光效", body: "原生玻璃下也启用「光团跟手 + 拉伸回弹」动效（圆按钮和底部药丸），同时关掉系统 isInteractive 避免两套叠加"),
            UpdateItem(title: "内存快满提示", body: "快门前检查系统可用内存，低于 250 MB 提示「内存快满 慢点拍哦」，只提示、不挡拍摄"),
            UpdateItem(title: "编译错误修复", body: "· 面板 editing 与 UIKit 冲突 → 改名 editingPanel\n· SettingsStore.swift 里重复定义的 countVibrate 已删除\n· DualCamViewController 补 import os"),
            UpdateItem(title: "灵动岛样式", body: "无 / 17 Pro / 18 Pro，设置里已可选（相机界面排版尚未接）"),
            UpdateItem(title: "界面风格搬家", body: "从设置主页移到「界面与外观」第一组；删除「液态玻璃界面」开关；新增「默认面板」（关闭玻璃与模糊，默认值）。三选一即时生效，旧用户按原开关推导，外观不变"),
            UpdateItem(title: "前置画面镜像默认开", body: "（只改默认值，已设置过的不受影响）"),
            UpdateItem(title: "变焦放大取景框", body: "七档：10 / 20 / 25 / 30 / 50 / 80 / 100"),
            UpdateItem(title: "实况保存方式", body: "照片 + 视频 / 只存实况，旧值自动迁移"),
            UpdateItem(title: "灰色项说明统一", body: "写明「等什么功能开放」；更新记录分「新版本记录」（默认展开）与「旧版记录 11.x」（默认折叠）"),
        ]),
        UpdateEntry(version: "2.0.0", date: "2026-11-20", group: "old", items: [
            UpdateItem(title: "设置整页", body: "设置变成三层页面（主页 → 集合二级页 → 单选页），所有条目来自一份注册表（tools/gen_settings.py 同时生成 iOS/安卓）；已把 1.8/1.9 接好线的 8 项（实况帧率/时长/保存方式/计时、变焦速度、超广角、长焦倍数、变焦倍率扩充）改成可用；前置镜像默认关"),
            UpdateItem(title: "面板「编辑」排序", body: "用 A 自己的 1.7.0 版（B 也做了份，未采用）"),
            UpdateItem(title: "界面风格（新设置）", body: "设置主页最上面「界面风格」= 毛玻璃 / 液态玻璃（默认液态玻璃）\n· 毛玻璃 = 系统模糊 + 高光描边\n· 液态玻璃 = iOS 26+ 用系统 UIGlassEffect，低版本用自绘折射（约 15 帧/秒取景缩成小图，小玻璃控件裁出背后区域用 CIGlassLozenge 折射 + 虚化提亮）"),
        ]),
        UpdateEntry(version: "1.9.0", date: "2026-11-20", group: "old", items: [
            UpdateItem(title: "变焦速度", body: "设置里选 10× / 15× / 20× / 25× / 30×——转盘滑一屏对应 1× 到多少倍，档位越低越跟手（默认 30×）"),
            UpdateItem(title: "超广角", body: "关闭 / 0.6× / 0.5×；关闭后转盘最小 1×、不再切超广角；0.6× 时最小倍数 0.6"),
            UpdateItem(title: "长焦镜头倍数", body: "自动 / 2× / 2.5× / 3× / 4× / 5×；「自动」按镜头视场角算，手动选择变焦到该倍数时换长焦"),
            UpdateItem(title: "变焦倍率上限", body: "转盘刻度现在真能显示到 50× / 80× / 100×（以前封顶 30×）"),
            UpdateItem(title: "", body: "注册表 zoomSpeed / uwScale / teleScale 已改为 live"),
        ]),
        UpdateEntry(version: "1.8.0", date: "2026-11-20", group: "old", items: [
            UpdateItem(title: "单摄实况设置接线", body: "只开一颗摄像头时，实况用「单摄」自己的四项设置——帧率（15/30/60）、时长（3/5/6/8 秒）、保存方式（只存实况 / 实况+静态照片）、计时显示；双摄仍用「双摄设置」那套，互不影响。iOS 实况帧率靠「隔帧取」实现；60 帧在 30 帧取景下等同 30"),
            UpdateItem(title: "变焦倍率上限", body: "设置里可选 30× / 50× / 80× / 100×（实际不超过手机自己最大值；改完重启相机生效）"),
            UpdateItem(title: "", body: "注册表 5 项（sLiveFps / sLiveDur / sLiveStill / sLiveTimer / zoomRange）已改为 live"),
        ]),
        UpdateEntry(version: "1.7.0", date: "2026-11-20", group: "old", items: [
            UpdateItem(title: "液态按压效果", body: "所有圆形按钮和顶部规格胶囊——按下时一团光跟着手指走，按住拖动会朝手指方向拉伸（最多约 35%）并轻微跟随，松手弹簧回弹（iOS 26 系统玻璃由系统处理，不叠加）"),
            UpdateItem(title: "多功能面板「编辑」排序", body: "右上角齿轮换成「编辑」⇄「完成」；点编辑 → 面板展开、图标抖动；长按拖动排序，其它图标让位；点「完成」保存顺序（panelOrder），重进保持；编辑中点图标不触发功能"),
            UpdateItem(title: "", body: "变焦：iOS 单摄走系统虚拟多摄像头（1.6.0 已做）"),
            UpdateItem(title: "仍未做", body: "真正的液态玻璃折射、glassStyle 设置行、单摄实况设置接线、皮肤、调色细节"),
        ]),
        UpdateEntry(version: "1.6.0", date: "2026-11-20", group: "old", items: [
            UpdateItem(title: "实况连拍卡死（重点修复）", body: "拍照合成 + 写文件挪到独立拍照队列，不再占着取景/实况的数据队列；连拍最多同时处理 2 张，再快会提示「上一张还在处理」而不是无限堆；实况行录满后显示「收尾中…」而不是停在 5.0/5.0"),
            UpdateItem(title: "变焦", body: "点「1×」一定回主摄（以前弹簧停在 0.998 被当成 <1）；加长焦镜头（iPhone 14 Pro = 3×，由视场角算出）；单摄后置改用系统虚拟多摄像头，镜头 0.5×/1×/3× 无缝切换不再转圈；双摄仍换镜头重配会有短暂转圈"),
            UpdateItem(title: "前置镜像按钮", body: "默认关（白色），点一下变黄并镜像；设置同步（键改 mirror2）"),
            UpdateItem(title: "录像点快门", body: "录像刚启动几百毫秒里点停止，现在算停止（静默取消），不再被当成「开始」"),
            UpdateItem(title: "倒计时震动", body: "设置里新增「倒计时震动」开关（默认开）；允许相机录音时仍震动"),
        ]),
        UpdateEntry(version: "1.5.0", date: "2026-11-19", group: "old", items: [
            UpdateItem(title: "倒计时拍摄", body: "多功能面板「倒计时」点一下循环 关 → 3 秒 → 5 秒 → 10 秒；开着时顶部规格药丸末尾显示「⏱3s」\n· 点快门后画面中央大字倒数（每秒轻震一下），数到 0 自动拍（拍照 / 实况 / 开始录像都适用）\n· 倒数中再点一下快门 = 取消；正在录像时点快门是「停止」，不走倒计时；切到后台自动取消"),
            UpdateItem(title: "取景网格线", body: "（三分线）：设置里「取景网格线」开关（安卓早有，本版补齐）"),
            UpdateItem(title: "水平仪", body: "设置里「水平仪」开关。竖拿手机：中间一条线始终和地平线平行，歪在 0.8° 以内变黄；手机平放朝下拍：变成圆圈 + 小圆点，点进圈里并在约 1.5° 内变黄。歪超过 25° 只显示两端短线"),
            UpdateItem(title: "", body: "存储：timerSec / gridLines / level（UserDefaults 风格键）"),
            UpdateItem(title: "", body: "多功能面板「倒计时」已从灰色改为可用"),
        ]),
        UpdateEntry(version: "1.4.0", date: "2026-11-19", group: "old", items: [
            UpdateItem(title: "闪光灯（拍照补光）", body: "多功能面板「闪光灯」点一下切换 关 → 自动 → 开；开着时顶部规格药丸末尾显示「⚡自动 / ⚡开」\n· 后置（包括双摄）：先开手电筒补光，等 0.45 秒让曝光适应，再拍，拍完熄灭\n· 前置单摄：屏幕补光（整屏变白 + 亮度拉满，0.35 秒）\n· 「自动」：自动曝光已把感光度拉得很高 / 快门很慢（= 暗处）才闪\n· 拍实况时闪光灯不起作用（提示一次），要补光用底栏的手电筒按钮（常亮手电筒，录像也用它）"),
        ]),
        UpdateEntry(version: "1.3.0", date: "2026-11-19", group: "old", items: [
            UpdateItem(title: "新增画幅：16:9（铺满，默认）/ 4:3 / 1:1", body: "，竖屏取景。入口：顶部规格药丸 → 面板最后一行「画幅」"),
            UpdateItem(title: "", body: "取景框、拍照、录像、实况的成品尺寸都跟着画幅走；切换不重启摄像头（安卓）/ 重新配置一次（苹果，会转一下圈）"),
            UpdateItem(title: "", body: "「片门全开」开着时画幅固定 4:3（3:4 竖），此时改画幅会提示；录像 / 实况拍摄中不能改"),
        ]),
        UpdateEntry(version: "1.2.0", date: "2026-11-19", group: "old", items: [
            UpdateItem(title: "实况编码器卡死自动重建", body: "（看门狗），结束实况不再阻塞队列"),
            UpdateItem(title: "实况带声音", body: "跟随「录像时录制声音」设置，AAC 编码"),
            UpdateItem(title: "小窗滑动帧率 30/60/120", body: "拖动时按所选帧率用 CADisplayLink 重画取景"),
            UpdateItem(title: "前置小窗卡顿", body: "前置摄像头单独一条处理队列，后置合成慢时前置帧不再被当成迟到帧丢掉"),
            UpdateItem(title: "AppLog / SettingsRegistry / SettingsData / SettingsStore", body: "日志收集器、设置注册表底层已合并"),
        ]),
        UpdateEntry(version: "1.1.0", date: "2026-11-18", group: "old", items: [
            UpdateItem(title: "新增「单摄」", body: "用一颗摄像头出画面（后置 / 前置），拍照、录像、实况、调色盘、变焦、点按对焦 / 曝光都能用；不要求设备支持双摄"),
            UpdateItem(title: "新增「双摄」开关", body: "（点快门旁的多功能按键 → 功能面板第一行），默认关闭；开启时若设备不能同时开前后摄像头，自动退回单摄并提示「双摄不可使用」，原因写在功能面板里"),
            UpdateItem(title: "", body: "单摄时：底栏翻转按钮 = 切换前 / 后摄像头；布局、小窗形状按钮隐藏；前置没有手电筒；调色盘不再分后置 / 前置 / 同时"),
            UpdateItem(title: "", body: "上次开着双摄、这次启动开不了：自动退回单摄并提示"),
        ]),
        UpdateEntry(version: "1.0.0", date: "2026-11-18", group: "old", items: [
            UpdateItem(title: "", body: "从 11.6.0 提取原生双摄系统，工程里没有任何网页 / WebView / 桥接代码"),
            UpdateItem(title: "", body: "打开 App 直接进入相机；左上角「返回」已去掉（没有上一级）"),
            UpdateItem(title: "", body: "新增：底部快门和翻转按钮之间的「多功能按键」→ 功能面板（更多设置 / 调色盘预设顺序 / 关于）"),
            UpdateItem(title: "", body: "相机打不开（没有权限 / 设备不支持双摄）时弹窗说明原因，不再退出"),
            UpdateItem(title: "", body: "设置存储改为原生文件（不再依赖网页 localStorage）"),
        ]),
        UpdateEntry(version: "11.6.0", date: "2026年11月18日", group: "old", items: [
            UpdateItem(title: "设置页开始原生化（B1b-1）", body: "「超广角倍数 / 长焦镜头倍数 / 变焦放大取景框 / 倍率镜头切换 / 灵动岛样式 / 实况保存方式 / 变焦速度」七个选项页改成原生页面（苹果 / 安卓一致），选一项立即生效，设置行上显示的当前值同步更新；网页里对应的页面和代码已删除。"),
            UpdateItem(title: "实况连拍不再闪退", body: "连拍十几张时，每张 4K 照片同时重新编码、同时写入相册，内存撑爆。现在存相册排成一队逐张处理，4K 调色的中间缓存每张拍完就清。"),
            UpdateItem(title: "实况失败提示带诊断", body: "如果某张实况没录成（只存了静态图），提示里会附上编码器状态，方便定位调色盘加实况只存静态图的问题。"),
        ]),
        UpdateEntry(version: "11.5.1", date: "2026年11月18日", group: "old", items: [
            UpdateItem(title: "预设首尾断开", body: "11.5.0 误做成了首尾循环，现在改回来——「标准」是左头、最后一个是右头，到头了不再循环（双摄原生和主页面都一样）。"),
            UpdateItem(title: "帧率 / 画质面板连点不再卡住", body: "快速连续点开 / 收起时，动画会被正确打断并以最后一次点击为准，不会再出现打不开的情况。"),
            UpdateItem(title: "实况连拍不再限制张数", body: "去掉「同时最多 4 张」。底层改成只用一路硬件编码，把取景画面持续压成很小的码流，每张实况只是其中一段时间窗口，到时间后直通写成视频，不再重新编码——连按多少次，编码路数都只有一路，内存只和最早那张还没收完的时长有关，不会再卡住或闪退。取景框左上角连拍很多张时只显示最新 6 行进度。"),
            UpdateItem(title: "调色盘打开时，录像时间下移", body: "调色盘的参数栏（色调 / 颜色 / 调色盘）不再和录像时间叠在一起；关闭调色盘后录像时间回到原位。"),
            UpdateItem(title: "前置小窗更顺", body: "后置 60 帧而前置只有 30 帧时，取景改成「前置每来一帧就画一次」，不再隔帧机械刷新（两个 30 的节拍对不齐会一顿一顿）。"),
        ]),
        UpdateEntry(version: "11.5.0", date: "2026年11月17日", group: "old", items: [
            UpdateItem(title: "双摄调色盘和主页面一致", body: "每个预设（底色）都有自己颜色的色盘，强度滑条也是对应底色的彩色，读数、5 个页码圆点（边上的点缩小表示后面还有）都和主页面同款。"),
            UpdateItem(title: "预设首尾可循环滑动", body: "在「标准」往右滑回到最后一个预设，在最后一个往左滑回「标准」（双摄和主页面都是）。"),
            UpdateItem(title: "帧率 / 画质面板收起动画", body: "收起时向「帧率画质调节」药丸缩回去，不再盖住药丸，也不再留下残影。"),
            UpdateItem(title: "双摄相册接上系统相册", body: "相册里显示澄影双摄拍的全部照片、实况和视频（重开 App 仍在）；实况可以直接查看（翻到时自动播一次，按住 / 点一下再播）；可以在大图里删除，也可以点「选择」多选删除；删除会同时删掉系统相册里的那一份，在系统相册里删掉的也会自动从这里消失。"),
            UpdateItem(title: "实况可以连拍", body: "上一张实况还没拍完 / 合成完时可以继续按快门，每一张各自排队，取景框左上角每张一行进度（录制 x / y 秒 → 合成保存中 → 已存入），全部完成后提示才一起收起。"),
            UpdateItem(title: "HTML 转原生长期计划 · B1a", body: "「关于」「版本更新」「赞赏」三个页面和启动时的「更新了什么」弹窗改成纯原生页面（内容和以前完全一致，赞赏码可保存）；网页里对应的页面代码已删除。"),
            UpdateItem(title: "调色后录像 / 实况不再卡", body: "以前取景、录像、实况各自把每一帧「合成 + 调色」算一遍，调色一开就三份计算；现在每帧只算一次，成品同时给取景、录像和实况使用；调色用的查找表在拖动调色盘时改到后台线程重算，不再卡住画面。"),
        ]),
        UpdateEntry(version: "11.4.0", date: "2026年11月16日", group: "old", items: [
            UpdateItem(title: "HTML 转原生长期计划 · A2「原生存储」", body: "所有设置（变焦速度、比例、规格、实况、玻璃强度等 lucida.* 项）的权威存档改放在原生；网页里的存储变成它的镜像，启动时先由原生恢复，之后每次改动同步回原生。升级或系统清理网页缓存不再丢设置；第一次启动会自动把现有设置迁移过去。"),
            UpdateItem(title: "调色盘预设顺序主页面和双摄统一", body: "双摄里调的顺序和主页面是同一份存档，两边互相同步（「标准」固定第一）；以前 iOS 双摄单独存的顺序会自动沿用一次。"),
            UpdateItem(title: "", body: "用户可见的功能没有其他变化。"),
        ]),
        UpdateEntry(version: "11.3.0", date: "2026年11月16日", group: "old", items: [
            UpdateItem(title: "HTML 转原生长期计划 · A1「共享数据」", body: "调色预设（13 个）、质感（标准 / 柔肤 / 光晕 / 胶片）系数、颗粒系数、调色强度系数、版本号和更新记录合并成一份数据文件，网页、iOS、安卓三端都从它生成，以后改一处三端一起变（版本号再也不会一边新一边旧）。"),
            UpdateItem(title: "", body: "用户可见的功能没有任何变化；已对拍：网页新旧 28080 组参数完全一致，安卓与网页 22464 组最大误差 4e-8。"),
        ]),
        UpdateEntry(version: "11.2.1", date: "2026年11月16日", group: "old", items: [
            UpdateItem(title: "开关改成紧凑尺寸", body: "比之前窄了一圈；按住、点击或左右拖动时旋钮会变成液态玻璃水滴，拖到哪一边松手就开 / 关，松手后水滴落回纯白色旋钮（未开液态玻璃时只是白色旋钮）。"),
            UpdateItem(title: "调色盘算法对齐主页面", body: "色偏、色调、对比、褪色、带肤色保护的自然饱和度全部按主页面的着色器逐像素照抄（做成 3D 色彩查找表）；横轴 = 颜色浓淡（右：智能饱和度，左：变灰），纵轴 = 影调（上：提亮压阴影、反差变柔和；下：压暗、加深阴影、反差更强）；底部滑条 = 强度。"),
            UpdateItem(title: "质感 / 颗粒对齐主页面", body: "质感改成「标准 / 柔肤 / 光晕 / 胶片」四种风格 + 强度（各风格各记各的强度），颗粒一条强度；前置、后置各一套。"),
            UpdateItem(title: "更多设置 → 调色盘预设顺序", body: "拖动调整 13 个预设的顺序（「标准」固定第一位），调色盘里左右滑动按这个顺序切换，可一键恢复默认。"),
            UpdateItem(title: "更多设置 → 满帧画面运行录制", body: "开 = 手机发烫也不降帧，取景和录制都按所选帧率；关 = 发烫时自动降到 30 帧、60 帧取景隔帧刷新，保证录完的视频流畅。"),
            UpdateItem(title: "提示统一放在取景框左上角", body: "开液态玻璃时是玻璃面板，关闭时是普通深色面板；实况计时在它上面。"),
            UpdateItem(title: "液态玻璃补全", body: "顶部「4K · 60 · JPEG · 片门」胶囊换成液态玻璃长条水滴（文字保持清晰）；规格面板展开 / 收回像史莱姆一样 Q 弹（仅开启液态玻璃时）。"),
            UpdateItem(title: "修复", body: "分段选择器属性名与系统控件冲突导致的编译错误；版本号在各处同步。"),
        ]),
        UpdateEntry(version: "11.2.0", date: "2026年11月15日", group: "old", items: [
            UpdateItem(title: "调色板全新改版（原生双摄）", body: "像苹果系统一样的悬浮深色圆角面板——左上返回、中间小二维色盘（拖圆点调色调 / 颜色，下面的滑条调强度）、右侧复位、快门，底部「调色板 / 质感 / 颗粒」三个页签；页签上方新增「后置 / 前置 / 同时」选择，前后摄像头的调色、质感、颗粒可以分开调，也可以一起调；左右滑动切换预设，上方显示预设名称和页码圆点；每一条滑条后面都有一个复位按钮。"),
            UpdateItem(title: "调色板图标", body: "和主界面一样的圆角方块点阵，开启时黄色、关闭时白色，中间那个点会跟着色盘上的位置一起移动。"),
            UpdateItem(title: "取景框左上角实况计时", body: "拍实况时显示已经拍到第几秒、是否合成完成（设置里可开关）。"),
            UpdateItem(title: "相册", body: "最新的照片排在左上角第一个；缩略图更大，每屏 6 张（2 列）；支持和苹果相册一样的双指捏合 / 张开缩放缩略图大小。"),
            UpdateItem(title: "小窗手势", body: "双击小窗放大 / 缩小，单击仍然是主画面和小窗互换；主画面（前置或后置都一样）点一下对焦并测光，对焦后上下拖动调曝光（上拉变亮、下拉变暗），长按锁定对焦和曝光。"),
            UpdateItem(title: "液态玻璃（iOS 26）", body: "开启「液态玻璃」后，规格面板、调色板底部面板、设置里的分段选择 / 开关 / 滑条和所有按钮都换成苹果的玻璃质感，开关和滑条的样子也和系统一致；变焦条两端被切掉 / 鼓出来的问题（0.5× 和 30 被截断）已修复，开不开玻璃都一样。iOS 26 以下自动退回毛玻璃。\n4K60 前置掉帧：系统压力 / 温度升高时自动降到 30 帧并提示，并把 60 帧下的取景渲染减半，减轻长时间拍摄后前置卡住的问题。"),
        ]),
        UpdateEntry(version: "11.1.8", date: "2026年11月14日", group: "old", items: [
            UpdateItem(title: "登录验证码不再被键盘顶走", body: "输入验证码时整个页面不再往上顶——页面固定不动，顶部的验证码数字条一直看得见；键盘太高时只有输入框那一行往上抬到刚好露在键盘上方，被它盖住的行淡出。登录页和「更多设置 → 登录」弹窗都一样；苹果 / 安卓原生壳也配合锁住了系统自己的顶起（原生壳把键盘高度告诉网页）。"),
            UpdateItem(title: "双摄（前后摄像头同时拍摄）", body: "苹果 / 安卓原生 App 里，「更多功能 → 双摄」直接进入原生双摄相机——原生代码同时打开前后摄像头，拍照、录像（带声音）都是原生合成的画中画 / 上下分屏，拍完同时存进系统相册和澄影相册。更多设置里新增「原生双摄相机」入口和「相机里的双摄按钮用原生双摄」开关。这台设备不支持时自动改用网页双摄。"),
            UpdateItem(title: "网页双摄也能录像", body: "设备一次只能开一颗摄像头时用「分时双摄」——拍照先拍后置、瞬间切前置抓一帧再合成画中画；录像小窗是定格的前置画面，长按小窗可刷新。有小窗要合成时录像不再走「直录」，所以录像里一定带小窗。"),
            UpdateItem(title: "16:9 取景框上沿下移", body: "很高的取景比例不再顶到屏幕最上面盖住时间 / 灵动岛，最高只到系统状态栏下沿，方便构图；下沿仍不会超过悬浮的变焦条。"),
            UpdateItem(title: "自动适配屏幕比例", body: "打开相机时自动检测屏幕比例（Pro Max 这类很高的屏也一样），锁定页面缩放，防止系统把整页「缩小以适应」导致界面变小；取景画面只做等比铺满、不再拉伸压扁，取景框比例随屏幕重新计算。"),
            UpdateItem(title: "4K 录像防闪退（苹果 / 安卓原生壳）", body: "整段录像先攒在网页内存里，4K 画布录制又很吃内存，系统把网页进程回收时应用就闪退。现在：4K 在需要画布合成时（放大 / 前置镜像 / 调色）改为 2560 长边录制，真 4K 请走直录；录像体积到内存安全上限（4K 约 500MB、1080 约 1.1GB）自动停止并保存；安卓壳网页进程被回收时不再退出应用，会自动重建网页并恢复；安卓壳申请了大内存堆。"),
            UpdateItem(title: "原生双摄", body: "加入变焦滑动转盘（和主页面一样：左右拖动、带惯性、点读数回 1×、点刻度直接跳；转盘控制当前主画面的那颗摄像头，各记各的倍数）；苹果原生双摄新增「片门全开」开关（前后摄都用 4:3 的最大可同时工作规格，成品 3:4，拍照 / 录像都生效；这台设备不支持时自动退回）；安卓原生双摄修复「只能录 1 秒」（录音编码器输出没有及时取走导致整条录像管线卡死）；安卓壳修复带刘海屏机型上整体下移、底部被挡。"),
        ]),
        UpdateEntry(version: "11.1.3", date: "2026年11月8日", group: "old", items: [
            UpdateItem(title: "实况时长可选", body: "更多设置 → 实况时长，3 / 5 / 6 / 8 秒（默认 3 秒）。快门前固定记录 1.5 秒，其余时间在快门后继续记录；存进系统相册的静帧点也跟着对到按下快门的那一刻。手机版、手表版、iOS 原生版都有。"),
            UpdateItem(title: "实况提示进灵动岛", body: "原来的「实况 x / 3.0 秒」弹窗去掉了，拍的时候灵动岛里显示「实况 1.5/3.0s」，合成时显示「实况 合成中…」，完成后短暂显示「实况 已保存」；只有设置里选了「无灵动岛」才用弹窗显示。三个版本一致。"),
            UpdateItem(title: "实况更清晰、不再闪退", body: "改成流式合成——快门后每来一帧就逐帧套色、立刻送进硬件编码器，内存只和快门前那 1.5 秒有关，和总时长无关；以前套调色盘时每一帧新建一块画布、全部同时存活，内存翻倍，iPhone 上就会闪退。画面长边由 720 提到最高 1080（60 帧自动略降）。没有 WebCodecs 的老设备退回整段留内存的方式，但分辨率按总帧数自动降、调色也改成逐帧复用一块画布。"),
            UpdateItem(title: "手表版实况优化", body: "默认 15 帧；取样一帧要花的时间超过间隔的 75% 时自动隔帧取样，保住取景流畅（编码时按时间补帧，总时长不变）；画面长边上限 640；加上可选的 5 / 6 / 8 秒时长。"),
            UpdateItem(title: "全景取景又清晰又流畅", body: "取景改用系统视频层（GPU 合成、设备原生分辨率），不再每帧把整张 4K / 片门全开的画面 drawImage 进一块被压成 1.25 倍像素的画布——那正是「又糊又卡、只有几帧」的原因；画布只画提示圈和进度。取景自动用 1920 档（全景成片最宽 4096～8192 像素，用不到 4K 取景），结束后恢复你原来的规格；拍之前收掉三颗镜头同时预热，结束后再重建。"),
            UpdateItem(title: "切分辨率 / 帧率不再黑屏", body: "等新镜头流「画面尺寸稳定、并来了几帧」才切换（最多等 4 秒），以前只等 0.9 秒，4K / 原比例格式在 iPhone 上出第一帧常要 1～2 秒，所以四周露出黑底；切换完成后还会重新排版取景框。"),
            UpdateItem(title: "60 帧落到实处", body: "取景流给到的帧率低于目标（例如 720p 原比例格式只给 30）时重新协商，必要时改用能给到 60 帧的更高一档；录像开始前收掉镜头预热池（同时开着三颗镜头会抢带宽，把实际帧率拉到 30），画布录制显式带上目标帧率。实际能不能到 60 帧取决于机型和系统，录完会显示实录平均帧率。"),
            UpdateItem(title: "录像时可对焦（原生 App）", body: "iPhone 的网页取景没有对焦接口，所以点一下画面会提示「此浏览器不支持手动对焦」；原生壳里新增原生对焦，点按对焦、长按锁定 AE/AF，录像中也能用。原生拍完照后会把摄像头的变焦倍数还原，避免拍过 ProRAW 之后取景被二次放大发糊。"),
            UpdateItem(title: "关于页重写", body: "换成新的镜头图标，全部文案重写，版本号跟随当前版本；去掉了「视频调色暂未支持」这类过时说法。App 图标改用你给的图，等比缩放进 1024 方形，不裁切。"),
        ]),
        UpdateEntry(version: "11.1.2", date: "2026年11月8日", group: "old", items: [
            UpdateItem(title: "全景画质", body: "单张截帧的分辨率上限从 2048 提到 2880（「片门全开」时到 3600），降采样门槛从拍够 50/100 张延后到 150/300 张，绝大多数全景不会再被压小，直接用取景分辨率截帧；JPEG 质量从 90% 提到 93%。"),
            UpdateItem(title: "原生液态玻璃整体去掉", body: "按反馈删除了 iOS 原生壳里「用系统 UIGlassEffect 画玻璃」这条通路（需要 Xcode 26 才能编译，而且这次还出现过关闭面板也被画成玻璃块的问题），现在原生 App 和网页一样，只用网页自带的玻璃样式。更多设置里的「原生液态玻璃」开关也一并去掉。"),
        ]),
        UpdateEntry(version: "11.1.1", date: "2026年11月7日", group: "old", items: [
            UpdateItem(title: "修复原生液态玻璃叠层把关闭的面板也显示出来", body: "设置面板、宽高比面板、功能面板、弹窗等平时是用透明度 0 隐藏的（不是 display:none），原生玻璃叠层之前没有检查这一点，把这些「关着」的面板也当成要显示的玻璃块糊在画面上，导致看起来有好几块毛玻璃叠在一起挡住取景。现在只有真正展开的面板才会叠玻璃。"),
        ]),
        UpdateEntry(version: "11.1.0", date: "2026年11月7日", group: "old", items: [
            UpdateItem(title: "苹果原生 App", body: "照片 / 实况 / 视频可以直接保存进系统相册（更多设置 → 苹果原生，默认先存澄影相册）；实况用系统接口写成真正的实况照片；相册导入走系统选择器，实况连视频一起导入，编辑后仍可存成实况；规格面板新增照片格式 JPEG / HEIF / ProRAW；打开时检测摄像头并马上预热。"),
            UpdateItem(title: "360° 全景连续拍摄", body: "点快门后立刻就能再拍下一张，不用等上一张保存完；按住快门每 0.2 秒左右连拍一张。JPEG 压缩改到后台排队，覆盖地图和缩略图条只增量更新，张数多了也不会越拍越慢。自动模式冷却从 0.7 秒缩短到 0.12 秒。"),
        ]),
        UpdateEntry(version: "11.0.9", date: "2026年11月6日", group: "old", items: [
            UpdateItem(title: "开屏图标最优先显示", body: "开屏页挪到最前面，图标直接写在页面里，一打开第一帧就能看到；去掉了图标淡入，也去掉了图标下面那行英文。"),
            UpdateItem(title: "每一次打开都重置界面大小和字体大小", body: "更多设置 → 界面与外观 里新增开关（默认打开）。万一把界面调到最大点不到设置，关掉网站再打开就恢复 100%。"),
            UpdateItem(title: "去掉会员限制", body: "全部功能不限次数，账号显示「永久超级会员」。"),
            UpdateItem(title: "登录更简洁", body: "点「获取验证码」直接在屏幕上方弹出数字（点一下就自动填入），不再显示任何说明文字；登录页去掉英文行，App 图标放大且不再和两个角色重叠，从更多设置进入时右上角的关闭按钮也不再压住图标。"),
            UpdateItem(title: "账号页", body: "更多设置最上面显示手机号，点进去可以改昵称、换头像；下面是「永久超级会员」卡片。"),
            UpdateItem(title: "白色面板", body: "快门栏里的多功能 / 翻转按钮改成浅色配套（原来是深色圆里的深色图标看不见），顶部实况按钮图标改成白色，滑块在白底上更清楚。"),
            UpdateItem(title: "水印", body: "去掉单独的三个「澄影」水印样式，澄影改成品牌 Logo 选项（用真正的相机线稿图标）。"),
            UpdateItem(title: "相册底部导航", body: "按住拖动的液态滑块高度和导航栏一致，不再上下凸出。"),
            UpdateItem(title: "变焦条", body: "选了 50× / 80× / 100× 扩充后，变焦条最后几格会换成对应倍率。"),
            UpdateItem(title: "去掉", body: "「专门适配机型」、关于页里的「神秘人」；赞赏改成点一下直接弹出「如果澄影帮到了你」。"),
            UpdateItem(title: "360° 全景拍摄更流畅", body: "拍摄时暂停主界面的预览渲染，取景帧率请求 60 帧；拍摄界面每帧少做很多事（画布分辨率封顶 1.5 倍、文字不变不重写、小地图隔帧绘制）；「片门全开」改为默认关闭（它会让取景帧率掉到 30 帧以下，需要时可在拍摄前勾选）。"),
        ]),
        UpdateEntry(version: "11.0.8", date: "2026年11月6日", group: "old", items: [
            UpdateItem(title: "滑动条改成液态玻璃", body: "所有滑条（变焦 / 曝光 / 专业模式 / 相册编辑 / 水印 / 设置）的滑块平时是白色胶囊，按住时放大成透明玻璃，下面的进度条透出来，边缘有彩色折射光和高光。"),
            UpdateItem(title: "去掉赞赏排行榜", body: "（更多设置和赞赏页里的名单、累计金额都删了），保留「赞赏」入口。"),
            UpdateItem(title: "澄影专属水印", body: "相册 → 水印里新增「澄影 · 玻璃 / 白边 / 角标」三款，用澄影相机线稿图标（矢量绘制，任意尺寸都清晰）。"),
        ]),
        UpdateEntry(version: "11.0.7", date: "2026年11月5日", group: "old", items: [
            UpdateItem(title: "登录页", body: "玻璃板向下延长了 520px，往下拉再弹回来时下面不会再出现白边。"),
            UpdateItem(title: "变焦倍率扩充", body: "更多设置里新增「变焦倍率扩充」，可选 30×（原样）/ 50× / 80× / 100×，转盘刻度同步变化（取代原来的 100× 开关）。"),
            UpdateItem(title: "更多设置分类", body: "按内容分成 账号 / 界面与外观 / 拍照与实况 / 录像 / 变焦与镜头 / 全景 / 设备与检测 / 支持，每类有醒目的分类标题。"),
            UpdateItem(title: "去掉更多设置里往下滑动时的光效。", body: ""),
        ]),
        UpdateEntry(version: "11.0.6", date: "2026年11月5日", group: "old", items: [
            UpdateItem(title: "找到并修复「按钮要点好几次 / 点不了」的真正原因", body: "登录页隐藏后，里面的玻璃板和角色虽然透明，却还盖在相机界面下半屏吃掉点击。现在隐藏后立刻不再接收点击，1 秒后整个登录页从页面里移除（同时释放显存）。"),
            UpdateItem(title: "调色引擎被系统中断后会自动恢复", body: "（之前一旦中断，本次运行就不能再调色）。"),
            UpdateItem(title: "登录页", body: "登录过 / 点过「先试用」的设备，下次直接打开相机，不再弹登录页；弹出动画放慢为 1.3 秒的苹果式慢缓动，图标移动也更柔和；屏幕太小或太扁（手表、小屏）时，整个登录舞台按 390×780 比例等比缩小居中，不再挤成竖排。"),
            UpdateItem(title: "更多设置", body: "移到右上角功能面板最上面第一项。"),
            UpdateItem(title: "多功能卡片横杠双击", body: "卡片伸缩期间忽略点击，不会再误触倒计时 / 闪光灯。"),
        ]),
        UpdateEntry(version: "11.0.5", date: "2026年11月5日", group: "old", items: [
            UpdateItem(title: "性能优化", body: "登录玻璃的模糊半径降低、光斑动画隔离绘制并在切到后台时暂停；界面大小滑条拖动时合并重排（每帧最多一次），拖动更跟手。"),
        ]),
        UpdateEntry(version: "11.0.4", date: "2026年11月5日", group: "old", items: [
            UpdateItem(title: "登录页", body: "弹出键盘时界面不再被挤压，保持原来的比例，只是整体上移让输入框露在键盘上方；按住或点击玻璃时，会从按下的位置和底边透出一团光，松手后慢慢散去。"),
        ]),
        UpdateEntry(version: "11.0.3", date: "2026年11月5日", group: "old", items: [
            UpdateItem(title: "登录页", body: "去掉玻璃板里面那层偏黑的内框（折射层），整块玻璃通透一致，并减少一层渲染负担。"),
        ]),
        UpdateEntry(version: "11.0.2", date: "2026年11月5日", group: "old", items: [
            UpdateItem(title: "登录页", body: "液态玻璃板左右和底部伸出屏幕外，边缘不再有白边；往上拉时底边钉住只向上拉长，下面不会露出黑底；背后的光斑背景改为更明显的流动动画（四团光）。"),
        ]),
        UpdateEntry(version: "11.0.1", date: "2026年11月5日", group: "old", items: [
            UpdateItem(title: "修复界面大小 / 字体大小后按钮点不了", body: "不再使用 CSS zoom（iPhone Safari 上会让被缩放的面板、弹窗点击失灵），改用 scale 缩放；大小为 100% 时完全不启用。全屏弹窗（更新提示的「知道了」、更多功能卡片等）现在始终铺满屏幕。设置页同样会缩放（最小 30%）。"),
            UpdateItem(title: "登录页", body: "液态玻璃板铺满底部和左右边缘；澄影图标放大；英文小字在上移时渐隐，图标与标题不再重叠；大肥鱼换成抠图后的绿幕视频角色（15 帧/秒循环动画），克劳德保留。"),
            UpdateItem(title: "优化", body: "登录页光效改为不带滤镜的位移动画，降低卡顿。"),
        ]),
        UpdateEntry(version: "11.0.0", date: "2026年11月4日", group: "old", items: [
            UpdateItem(title: "界面外观", body: "更多设置里新增「界面外观」，外观 / 皮肤、开屏图标、变焦转盘样式、黑白面板、液态玻璃、灵动岛等都收在里面；新增「界面大小」和「字体大小」滑条（1%–200%，点数字可直接输入）。界面大小只缩放拍摄界面的栏和面板，设置页本身不缩放；设置页字号最多缩到 75%–140%，避免调到看不见。"),
            UpdateItem(title: "100× 变焦", body: "更多设置 → 变焦 → 打开「100× 变焦」，转盘 / 双指 / 滚轮最高变焦 100×（数码放大）。"),
            UpdateItem(title: "液态玻璃", body: "透明滑条拉到最透明时，玻璃只保留极轻的模糊（不再是 22px 的重毛玻璃），越往右越接近毛玻璃。"),
            UpdateItem(title: "倍率镜头切换 ② 改为「数码接力」", body: "在 0.5× 点 5× 及以上的长焦倍数时，不经过主摄，先用超广角数码放大到目标倍数、停稳 1 秒再淡入长焦；在长焦点 0.5× 时，先把超广角淡入到当前倍数，再数码缩回 0.5×。每次都用预热好的镜头交换画面（三颗同时预热），这台手机只能开一颗镜头时改为「定格 → 换镜头 → 淡入」。长焦从 max(长焦倍数, 5×) 起使用。iPhone 原生 IPA 版将用三颗镜头同时预热 + 类似系统相机的非线性变焦曲线。"),
            UpdateItem(title: "会员 / 试用限制（本机演示版）", body: "试用、未开通、一次性买断 的功能受限：相册里对「用调色盘拍的照片」再用调色盘（拍摄时调色盘不限；不用调色盘拍的、导入的照片可用）、全景拍摄 3 次 + 查看 3 次（导入查看也算）、电影档 LUT 只能导入 2 个、水印只能导出 5 次（预览不算）、皮肤包只能导入 1 个。计数存在本机，刷新 / 重启 / 删除 LUT 或皮肤都不会重置；清除浏览器数据才会重置。"),
            UpdateItem(title: "实况 + 水印", body: "给实况照片加水印（含药丸 / 玻璃胶囊样式）时，里面的视频会逐帧盖上同一个水印，导出的实况带水印。"),
            UpdateItem(title: "白色主题", body: "快门环、防抖面板滑块 / 开关 / 说明文字、滤镜面板、分段按钮等在白色主题下对比度重新调整。"),
        ]),
        UpdateEntry(version: "10.0.0", date: "2026年11月3日", group: "old", items: [
            UpdateItem(title: "电影档", body: "专业模式第一行新增「电影档」（预览网格和水平指示之间），更多功能卡片里也有「电影模式」。点开后镜头条上移，下方是电影档预设条：关 + 13 个内置风格（馆长CINE1 复古暖 / CINE2 中性冷青 / CINE3 电影暗青 / CINE4 电影感墨绿 / Cinematic 电影感 / 动漫风 / 银盐黑白 / 琥珀黄昏 / 赛博霓虹 / 柔雾胶片 / 蓝调时刻 / 夏日清透 / 黑色电影），末尾「导入」可导入 .cube LUT、512×512 LUT 图或 zip 包；长按导入的 LUT 可删除；可调强度。拍照、实况、录像都会带上，可和调色盘、滤镜影调叠加。内置风格均为模拟，不是官方 LUT。"),
            UpdateItem(title: "更多功能卡片", body: "默认约占屏幕 1/3 高度，内部可上下滚动；拖顶部横杠可放大/缩小（跟手，停在任意高度），拖回最小高度以下松手收起，双击横杠展开 / 还原。"),
            UpdateItem(title: "视频 + 调色盘 / 电影档", body: "录像现在可以带调色（走画布录制），同时多录一份未调色原片；在相册里编辑 → 调色盘，选「无」即可还原原色（从原片重新渲染）。"),
            UpdateItem(title: "实况 + 调色盘还原原色", body: "实况拍摄时每帧先保存未调色画面，成片套色后编码，同时留一份未调色实况；相册里还原调色盘时，实况视频也一起回到原色（以前是烤死在视频里）。"),
            UpdateItem(title: "重新导入也能还原", body: "调过色的照片从相册「保存」出来的 JPG 里会随行带一份未调色原图（JPEG 自定义段）；再导入澄影相册会自动找回，可以还原原色。注意：被系统相册 / 其它软件重新压缩或洗掉自定义数据后会失效；视频和实况重新导入暂不能还原。"),
            UpdateItem(title: "性能", body: "实况取样阶段不再每帧套色（改为成片时统一套色），减轻取样负担。"),
        ]),
        UpdateEntry(version: "9.0.0", date: "2026年11月2日", group: "old", items: [
            UpdateItem(title: "皮肤包 2.0", body: "新增素材库、多个Q版人物/萌宠（可换姿势轮播）、贴纸、动作（呼吸/蹦跳/摇摆/漂浮/闪烁…）、按界面分配显示（拍摄/专业/相册/设置）、全页面壁纸、自定义图片粒子；旧版皮肤包仍可导入。"),
            UpdateItem(title: "通用 AI 提示词", body: "更新为「全界面适配」版，包含人物、萌宠、贴纸、动图、动作的写法和各界面安全区；新增 Q版人物、萌宠陪伴两个风格。"),
            UpdateItem(title: "修复", body: "皮肤包下更多设置各页面底色不跟随皮肤；「外观/皮肤」一行显示当前皮肤包名称。"),
            UpdateItem(title: "实况更顺滑", body: "实况取样改为跟随摄像头每一帧（不再因刷新节奏不齐而重复/漏帧），帧选取就近匹配，画布不再每帧重建；编辑后重渲染减少多余等待。"),
        ]),
        UpdateEntry(version: "8.2.0", date: "2026年11月1日", group: "old", items: [
            UpdateItem(title: "专业模式顶栏", body: "左上是分辨率/帧率，右上是「更多」，和普通相机界面一致（之前位置和点击功能是反的）；声音电平移到顶栏下方。大肥鱼、皮肤包和原中版都检查过。"),
            UpdateItem(title: "水印更流畅", body: "液态玻璃只模糊徽章周围一小块，不再模糊整张照片；拖滑条时用半分辨率预览，松手后自动补一次清晰的。"),
            UpdateItem(title: "实况 30 / 60 帧", body: "实况默认改为 30 帧（原来 15 帧），更多设置新增「实况帧率」可选 15 / 30 / 60；编辑后重新生成的实况视频也按这个帧率。已拍好的 15 帧实况无法补帧。"),
        ]),
        UpdateEntry(version: "8.1.0", date: "2026年11月1日", group: "old", items: [
            UpdateItem(title: "开屏图标", body: "开屏换成新图标（图二·黄圈镜头）；「澄影」和英文行与图标中心对齐；更多设置新增「开屏图标」，可在图二（黄圈）/ 图三（素色）之间切换。"),
            UpdateItem(title: "大肥鱼皮肤", body: "补齐 360° 全景页面、全景拍摄设置弹窗、免费额度弹窗等未适配的界面（皮肤包同样适配）；开屏的大肥鱼现在整张脸露在变焦条上方，不再被遮挡。"),
            UpdateItem(title: "更多设置", body: "修复变焦转盘样式 / 霍金内核等行的间距与对齐。"),
            UpdateItem(title: "360° 全景", body: "拼接融合恢复为第一版的「柔和羽化」（接缝自然、没有硬切割线）；更多设置里可选「细节优先（两频段）」。"),
        ]),
        UpdateEntry(version: "8.0.1", date: "2026年10月31日", group: "old", items: [
            UpdateItem(title: "360° 全景·片门全开（默认开）", body: "用整个传感器 4:3 最大分辨率取景拍摄，画质更好；浏览器不开放时自动用当前取景。拍完或放弃后恢复原来的取景分辨率。"),
        ]),
        UpdateEntry(version: "8.0.0", date: "2026年10月31日", group: "old", items: [
            UpdateItem(title: "调色盘", body: "标准质感可调；柔肤 / 光晕 / 胶片的数值不再互相同步，照片能看到对应变化；去掉中间的小球图标。"),
            UpdateItem(title: "水印", body: "液态玻璃加了不透明度和折射角度滑块；样式行下面新增 Logo 样式（苹果、徕卡、蔡司等多个品牌）。"),
            UpdateItem(title: "相册编辑器", body: "去掉「撤销」；「返回上一级」「返回下一级」改为图标，每次修改算一级；保留「重置」。"),
            UpdateItem(title: "皮肤", body: "专业模式完整适配皮肤（含鱼皮）；AI 提示词改为「全面适配」，每个界面都会跟着换；多功能卡片的皮肤键点一下快速切换，卡片保持展开；导入文件在 iOS 上不再灰色。"),
            UpdateItem(title: "变焦转盘样式（更多设置）", body: "传统半圆转盘 / 横条滑块，二选一。"),
            UpdateItem(title: "运动防抖", body: "新增陀螺仪反向补偿——陀螺仪与画面光流在线对齐（自动标定方向和比例），光流失效（暗光 / 纯色）时直接用陀螺仪补偿；机身基本静止时自动休眠不做图像分析。不降帧率、不降分辨率。"),
            UpdateItem(title: "霍金内核（更多设置）", body: "纯视觉绘制：绿色 ESP / 红色追踪两种风格，开机日志加载条、目标框、虚线追踪线、雷达、帧率信息；拍照时一起绘入照片。只是视觉效果，不做人脸 / 身份识别。"),
            UpdateItem(title: "AI 扩图 / AI 删除 / 空间重构", body: "去掉 DeepSeek；新增国内可用的硅基流动、火山方舟 Seedream，保留 OpenAI、Gemini、自定义 / 中转站；只需填 Key；界面里有免费额度和中转站链接清单。空间重构新增「云端出图」生成此机位新图。"),
            UpdateItem(title: "360° 全景", body: "镜头选项新增「自动·最广镜头」：优先切超广角，切不了自动回退主摄。"),
        ]),
        UpdateEntry(version: "7.0.0", date: "2026年10月31日", group: "old", items: [
            UpdateItem(title: "专业模式", body: "多功能卡片 → 专业模式。视频 / 照片切换、左上声音电平、规格、存储剩余提示、13/24/48/77 焦段、两页工具（稳定器、曝光参考直方图、预览网格、水平指示、存储提示 / 前置、手动对焦、白平衡、曝光、曝光补偿、设置）。设备不开放的手动参数会如实提示，白平衡 / 曝光补偿有数码兜底。"),
            UpdateItem(title: "连拍 / 按住录像", body: "长按快门 = 一秒内连拍 8 张（每张有环形脉冲、计数、轻震动和闪光）并自动选最清晰的一张；长按后向右滑 = 立刻开始录像，其余按钮淡出，只留快门和锁头，滑到锁头松手 = 锁定录像，点快门停止；没滑到锁头松手 = 停止录像。"),
            UpdateItem(title: "相册更多功能", body: "马赛克（高斯模糊、原版马赛克等样式，强度可调）、水印（徕卡 / 蔡司 / 苹果风等版式，实时预览）、AI 扩图（本机算法 / AI 接口，可继续扩图、撤销、返回上一级）、AI 删除（本机样块修复 / AI 接口，黄色荧光笔涂抹，撤销全部、返回上一级 / 下一级）。"),
            UpdateItem(title: "相册", body: "新增导入（导入的照片进「澄影」相册并可完整编辑）、导航栏水滴滑块、导航栏调色盘与相机同款（调色板 / 质感 / 颗粒，已同步）。"),
            UpdateItem(title: "实况 / 视频跟随编辑", body: "实况照片被「编辑 / 调色盘 / 滤镜」修改后，里面的视频会按同一组参数逐帧重做；普通视频也能用调色盘 / 滤镜 / 编辑，按真实时长重新渲染（≤120 秒）并存成新版本，原视频保留。AI 扩图 / 擦除 / 马赛克 / 水印这类像素级修改暂不同步到视频。"),
            UpdateItem(title: "皮肤包", body: "外观 / 皮肤里可导入 .lskin 皮肤包（纯 JSON，只含颜色、圆角、背景图、角色图、粒子，不含代码），并提供 7 种风格的 AI 提示词，复制给任意 AI 即可生成可导入的皮肤包。"),
            UpdateItem(title: "其它", body: "故障报错日志（更多设置，可复制 / 导出 / 关闭）；全部开关改为液态玻璃（可点可拖）；登场动画改名并可每次启动弹出；更多设置返回时回到原滚动位置；底部去掉第二排按钮、相册按钮居中；版本页版本号与安装包一致。"),
        ]),
        UpdateEntry(version: "6.0.0", date: "2026年10月29日", group: "old", items: [
            UpdateItem(title: "相册改版", body: "左下角相册先进入「一横两张」的网格（新的在前，上下滑动；懒加载缩略图），点一张放大查看；左右滑切换、双指缩放、双击放大、下拉返回。拍的照片、视频、实况会缓存在本机（关掉再打开还在；存储被禁用时只在本次打开期间有效，会提示）。"),
            UpdateItem(title: "放大页", body: "右上〈保存〉、左上实况按钮（点击或长按播放）、底部 7 键液态玻璃导航栏：编辑 / 调色盘 / 滤镜影调 / 空间重构 / 关于 / 更多功能 / 删除。折射效果只在 Chromium 内核上；iPhone 上是毛玻璃 + 高光边，不假装是真折射。"),
            UpdateItem(title: "非破坏编辑", body: "裁剪（可拖、比例、拉直）、旋转、翻转、曝光、亮度、对比度、高光、阴影、饱和度、自然饱和度、色温、色调、锐度；撤销 / 重做 / 重置 / 按住对比；「完成」生成新版本，原图和旧版本永远保留，渲染失败不会丢任何版本。"),
            UpdateItem(title: "调色盘 / 滤镜影调", body: "用拍摄时保存的「未调色原图」重新套用，可改成别的底色 / 滤镜或自定义；没有未调色原图的（全景、外部导入等）会如实提示只能叠加。实况的视频部分不会跟着重新调色（仍是拍摄时的视频）。"),
            UpdateItem(title: "关于", body: "只显示真实读到的 EXIF（相机、镜头、焦距、光圈、快门、ISO、GPS 等），缺失显示「未知 / 不可用」；澄影自己记录的信息单独标注「不是 EXIF」。"),
            UpdateItem(title: "版本与历史", body: "每个编辑界面（含空间重构）都有「撤销」和「返回上一级」，没历史时灰掉；版本列表可切换、导出，记录操作类型、参数、模型、提示词、机位和时间。删除直接生效，4 秒内可撤销。"),
            UpdateItem(title: "空间重构三种独立模式", body: "A 模型服务中转（SpatialReconstructionProvider：上传、任务、状态、取消、超时、重试；需你自己部署的 GPU 服务，见 spatial_server/PROVIDER_API.md）；B 外部网页工具（弹层 / 新标签 / 导出导入 / 双方支持时 postMessage，不绕过任何限制）；C AI 空间重构（填 DeepSeek API Key 即可做看图理解；深度、视角生成、超分各自独立配置，DeepSeek 不能生成新视角）。机位增加视场角；拖动用本地预览，松手后点「生成此机位高清图」才请求模型。"),
        ]),
        UpdateEntry(version: "5.1.0", date: "2026年10月28日", group: "old", items: [
            UpdateItem(title: "实况视频改用标准 MP4", body: "安卓上拍的实况在系统播放器里显示 0:00、播不到一秒，是因为浏览器录出的是「分片 MP4」没有总时长。现在用 WebCodecs 编码并自己封装，固定 15 帧/秒、总长 3 秒，时长写在文件头；浏览器不支持时自动退回旧方式。"),
            UpdateItem(title: "实况拍摄提示", body: "灵动岛下方多了一条独立的「实况 1.5 / 3.0 秒」提示，实况按钮外圈也有进度环；灵动岛不显示文字的安卓机也能看到时间。"),
            UpdateItem(title: "大肥鱼转盘", body: "变焦转盘配成夜蓝发光风格（光边弧线、发光刻度和数字、水滴指针、小星光）。"),
            UpdateItem(title: "角色互动", body: "点右下角坐在变焦条上的小人，随机出现蹦跳 / 摇头晃脑 / 翻转 / 害羞冒爱心 / 吐泡泡 / 游一圈 / 星光闪闪，并带震动（皮肤页可关）；连点 6 下有彩蛋。iPhone 网页不开放震动，只有动画。"),
        ]),
        UpdateEntry(version: "5.0.0", date: "2026年10月28日", group: "old", items: [
            UpdateItem(title: "外观 / 皮肤", body: "更多设置 → 外观新增「外观 / 皮肤」。「原中版」是现在的外观；新增「大肥鱼」夜蓝泡泡皮肤（蓝色玻璃卡片、取景框四角括号、鲸鱼 / 泡泡 / 星光 / 蝴蝶结 / 波浪装饰、选中项蓝色，角色探头陪伴）。功能库里也有「皮肤」按钮，一键切换。两个皮肤互相独立，所有相机功能照常使用。"),
            UpdateItem(title: "大肥鱼首次登场", body: "第一次切到大肥鱼时，大头像从变焦条上方探出来打招呼，随后收成左上角小头像和右下角坐在变焦条上的小头像；可在皮肤页「重播登场动画」或关闭「显示角色」。"),
            UpdateItem(title: "实况保存方式", body: "更多设置新增「实况保存方式」：① 照片 + 视频（苹果 / 安卓通用）；② 只存实况（预留原生 App 接口 lucidaLive，需原生壳才会真正写入系统实况照片）。安卓上保存改用原生下载链接，修复「不支持保存」。"),
            UpdateItem(title: "实况调色", body: "用调色盘 / 滤镜拍的实况，视频和照片都会带上同样的调色，相册徽标显示「已调色（风格名）」。"),
            UpdateItem(title: "修复", body: "部分安卓拍完实况点预览左上角「×」不能返回相机；白色面板在夜间 / 系统深色下多处文字看不清（防抖面板、版本更新、赞赏、选项说明等）。"),
        ]),
        UpdateEntry(version: "4.1.0", date: "2026年10月28日", group: "old", items: [
            UpdateItem(title: "空间重构新增「本地重构」", body: "不联网、不用服务器，在手机上直接算。用经验算法（天空检测、地平面透视、雾霾线索、主体显著性、引导滤波）估一张深度图，再摆成三维高斯，用同一个渲染器实时调视角；深度突变处自动垫一层背景。可以点「看深度图」检查，也可以「用深度图…」导入你自己的深度图。\n说明：这不是 AI，深度只是按构图规律估的，复杂场景会不准，画面里会标明。"),
            UpdateItem(title: "实况相册", body: "左上角的「实况」徽标可以直接点一下播放（再点停止），长按照片也保留；照片改为背景图显示并拦截长按菜单，减少部分机型长按跳出下载界面。"),
        ]),
        UpdateEntry(version: "4.0.0", date: "2026年10月27日", group: "old", items: [
            UpdateItem(title: "实况", body: "右上角调色盘左边新增「实况」按钮（可和调色盘同时用）。拍照时同时记录快门前后各 1.5 秒，合成 3 秒短视频，灵动岛上显示时间；相册里长按照片播放。\n说明：网页本身不能把它直接写成系统「实况照片」，需要原生壳接收（已留好接口）；纯网页只能保存为照片 + 短视频两个文件。"),
            UpdateItem(title: "变焦切镜头更柔和", body: "「边变焦边切镜头」改为三颗镜头（超广角 / 主摄 / 长焦）同时开着，跨倍数时画面淡入淡出、不黑屏，长焦倍数（如 3×）起会切到长焦；手机不允许同时开多颗镜头时，自动改为「定格 → 换镜头 → 淡入」。"),
            UpdateItem(title: "视频 / 照片滑块方向", body: "玻璃块现在跟着手指走；在「视频」向左滑也能切到「照片」。"),
            UpdateItem(title: "面板外观", body: "更多设置 → 外观新增「黑色面板 UI」「白色面板 UI」（纯色、无液态玻璃，更省性能，适合老设备），以及「液态玻璃透明度」滑条（带实时预览）。所有玻璃界面统一走接口层 LG，方便以后换成苹果原生液态玻璃。"),
            UpdateItem(title: "空间重构", body: "功能面板第八个功能。选一张照片，上传到你自己部署的 GPU 服务器做单张照片三维重建（SHARP 同款 3D 高斯），在手机上实时调虚拟相机视角，应用后保存。没部署模型、连不上服务器时会明确提示，不会假装成功。服务端原型见 spatial_server/。"),
        ]),
        UpdateEntry(version: "3.6.0", date: "2026年10月26日", group: "old", items: [
            UpdateItem(title: "360° 全景拍摄张数无上限", body: "不再限制 29 张。新增「加密 / 很密 / 超密」拍摄密度，并实时显示按当前视角大约需要多少张；视角小的老机型、长焦可以拍几十上百张，拍完还能继续补拍。"),
            UpdateItem(title: "拼接更稳、更少错位和重影", body: "全新拼接引擎——加入翻滚角对齐、每张照片逐通道（曝光 / 白平衡）校正、两频段融合消除接缝和重影；照片很多时自动降低对齐分辨率，耗时随张数线性增长。"),
            UpdateItem(title: "可选「自动校准相机视角」", body: "实验功能、默认关闭，视角预设值不准时可以试试，较慢。"),
            UpdateItem(title: "文件命名", body: "以后发布的文件按版本号命名（如 lucida-camera_3.6.0.html）。"),
        ]),
        UpdateEntry(version: "3.5.0", date: "2026年10月26日", group: "old", items: [
            UpdateItem(title: "前后双摄同拍（画中画）", body: "多功能面板新增「前后双摄」。开启后右上角出现前置摄像头的小取景框，主画面是后置。拍照、录像都会把小窗合成进成品。"),
            UpdateItem(title: "小窗可随时拖动", body: "录制过程中也能拖，录出来的视频里小窗位置同步跟着变；轻点小窗放大 / 缩小。"),
            UpdateItem(title: "说明", body: "是否能同时开前后摄像头取决于手机和浏览器。iPhone 的 Safari 不允许网页同时用前后摄像头，遇到时会明确提示并恢复为后置相机。"),
        ]),
        UpdateEntry(version: "3.4.0", date: "2026年10月25日", group: "old", items: [
            UpdateItem(title: "新增 360° 球形全景", body: "多功能面板里多了「360° 全景」。可以引导拍摄（陀螺仪对准圆圈自动拍、没有陀螺仪时手动拍）、导入多张照片拼接，或直接导入标准 2:1 全景图。"),
            UpdateItem(title: "360° 查看器", body: "拖动环视、双指缩放、陀螺仪、沉浸模式，上下可看到正上方 / 正下方。"),
            UpdateItem(title: ".sphere 文件", body: "可导出 / 分享 / 重新导入，里面是真实的全景图和信息（可选带原始照片，能重新拼接），用「文件」App 也能存取。"),
            UpdateItem(title: "隐私", body: "全部在手机本地完成，不上传。列表只是浏览器缓存，请导出 .sphere 备份。"),
        ]),
        UpdateEntry(version: "3.3.4", date: "2026年10月25日", group: "old", items: [
            UpdateItem(title: "旧手机 / 旧内核兼容", body: "部分较老的安卓浏览器、打包外壳（以及 iOS 14 以前的网页套壳）不认新版样式写法，导致弹窗只占半屏、没有黑色遮罩、取景画面和按钮错位。现在自动改用老写法，界面按原样显示。"),
        ]),
        UpdateEntry(version: "3.3.3", date: "2026年10月24日", group: "old", items: [
            UpdateItem(title: "安卓适配", body: "修复部分安卓浏览器 / 打包外壳（旧版 WebView）里界面塌成一团、取景画面消失、按钮挤到顶部的问题——这些环境不认新的屏幕高度单位，现在会自动改用实际可视高度。"),
        ]),
        UpdateEntry(version: "3.3.2", date: "2026年10月23日", group: "old", items: [
            UpdateItem(title: "原相机拍 HEIC 适配 16:9 照片", body: "16:9 的原图现在可以补上苹果「风格」调色板；照片里没有缩略图时，会借用画面中间一块代替。"),
            UpdateItem(title: "1:1 照片", body: "同样按 16:9 的方式适配（实验性，还没有用 1:1 原图实测）。"),
            UpdateItem(title: "调色风格首尾断开", body: "滑到最后一个或「标准」就到头了，不再循环。"),
        ]),
        UpdateEntry(version: "3.3.1", date: "2026年10月23日", group: "old", items: [
            UpdateItem(title: "① 边变焦边切镜头改为澄影 24 的变焦方式", body: "到长焦倍数（如 3×）就切长焦，到 1× 以内切超广角，保证能用上长焦；只在换到/换出长焦时加定格画面遮住黑屏。② ③ 的长焦从 10× 起，变焦停住后切换。"),
            UpdateItem(title: "切镜头不黑屏", body: "换镜头前先定住最后一帧，新镜头出画面后淡入，变焦途中不会去开摄像头，所以变焦本身保持流畅。开着调色盘时定格画面也带着调色，不会闪色。"),
            UpdateItem(title: "镜头校验放宽", body: "修复 iPhone 上因镜头编号写法不同，被误判成「没固定到长焦」而放弃长焦的问题。"),
            UpdateItem(title: "摄像头检测", body: "修正「主摄」数量；新增「预热记录」，方便看这台手机能不能同时开多颗镜头；「重新检测」会重新测试一次。"),
        ]),
        UpdateEntry(version: "3.2.0", date: "2026年10月21日", group: "old", items: [
            UpdateItem(title: "镜头预热（丝滑切换）", body: "超广角、主摄、长焦空闲时同时打开待命，变焦到倍数时瞬间换画面，不再有「重新打开摄像头」的黑屏和卡顿。手机不支持同时开多颗镜头时自动回到普通切换；可在「更多设置 → 变焦」里关闭。"),
            UpdateItem(title: "长焦镜头", body: "预热就绪后，变焦到长焦倍数会真正切到长焦镜头；第一次会用主摄和长焦的实时画面自动校准倍数，也可以在「长焦镜头倍数」手动选。"),
            UpdateItem(title: "摄像头检测", body: "新增「镜头预热」状态和当前使用的镜头。"),
        ]),
        UpdateEntry(version: "3.1.2", date: "2026年10月21日", group: "old", items: [
            UpdateItem(title: "", body: "恢复原来的变焦方式。"),
        ]),
        UpdateEntry(version: "3.1.1", date: "2026年10月21日", group: "old", items: [
            UpdateItem(title: "", body: "加回「原相机拍 HEIC」。"),
        ]),
    ]

    static let aboutTitle = "澄影"
    static let aboutVerPrefix = "LUCIDA · 版本 "
    static let aboutSections: [AboutSection] = [
        AboutSection(heading: "非线性丝滑变焦", paragraph: "从 1× 推到 2×，与从 10× 推到 11×，画面变化的幅度很不一样。澄影把转盘与取景画面的运动分开计算。手指先带动刻度，镜头按视角变化的比例加速和减速。中途反向，画面就从眼前这一帧跟着你回头。"),
        AboutSection(heading: "360° 全景", paragraph: "抬头拍天顶，低头补脚下。澄影把球面拆成一圈圈取景目标，按镜头视场安排间距。可以跟随圆圈定位，也能用白框手动对齐。拍完拼成可拖动的球面，导出 .sphere 后还能在另一端继续查看。"),
        AboutSection(heading: "双摄片门全开", paragraph: "记录眼前的风景，也留下镜头背后的反应。澄影为前后两颗摄像头分别选择 4:3 取景规格，再把两幅画面组合起来。可用分辨率和帧率取决于设备同时驱动两颗镜头的能力。"),
        AboutSection(heading: "拍摄与调色", paragraph: "澄影使用原生相机界面。拍照、录像或录制实况时，可以在取景框中切换摄影风格，打开调色盘调整明暗、颜色和强度。相册中还可以编辑、加水印和另存副本。"),
        AboutSection(heading: "照片与隐私", paragraph: "苹果摄影风格转换在本机完成，只另存新副本。开启拍摄位置并授权后，分享原图可能一并分享位置。使用联网功能前，请确认所选服务与要发送的内容。"),
    ]
    static let devName = "雾峥奕"
    static let devSub = "澄影开发者 · GitHub @Tiontec"

    static let donateHeroTitle = "赞赏支持"
    static let donateHeroSub = "感谢每一位支持者"
    static let donateFoot = "· 澄影 LUCIDA ·"
    static let donateEn = "WITH LOVE · FOR LUCIDA"
    static let donateModalTitle = "如果澄影帮到了你"
    static let donateLead = "不需要很多，一点点支持，\n就足够让我知道这份用心有人看见。"
    static let donateQuote = "“雾峥奕，谢谢大家啦”"
    static let donateScan = "微信扫一扫 · 或长按识别二维码"
    static let donateChips: [String] = ["🧋 一杯奶茶", "🌟 一份动力", "💌 一句谢谢"]
    static let donateSave = "保存赞赏码"
}
