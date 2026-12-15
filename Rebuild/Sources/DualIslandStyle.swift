import UIKit

// 灵动岛开关（设置 →「灵动岛」，iOS 专用，安卓不显示）
//   off = 关：不画岛，录制时只显示计时胶囊
//   on  = 开：顶部中间显示黑色胶囊，拍实况时显示进度
// 岛的宽度不是固定的：内容有多长就撑多宽（在 72 ~ 268pt 之间自适应），
// 每次更新文字时按文字实际宽度重算，超过标准宽度的内容也能完整显示。

enum DualIslandStyle { case off, on }

/// 岛的最小宽度（pt）：内容很短时至少保持这个宽度，看起来还是一个「岛」
let dualIslandMinWidth: CGFloat = 72
/// 岛的标准宽度（pt）：内容不超过它时用标准宽度，超过时向右撑（见 DualCamViewController.updateIsland）
let dualIslandStandardWidth: CGFloat = 126
/// 岛的最大宽度（pt）：再长的内容也不超过它（超过的交给两行显示）
let dualIslandMaxWidth: CGFloat = 268

/// 当前灵动岛是否打开（读设置键 island："1" = 开；"0" 或其它 = 关。
/// 旧版本存过 "17" / "18" 的按开处理，升级后灵动岛照常显示）
var dualIslandOn: Bool {
    switch SettingsStore.get("island") {
    case "0": return false
    default: return true
    }
}

/// 是否要画岛本身。关了只显示录制计时胶囊
var dualIslandShowsShape: Bool { dualIslandOn }
