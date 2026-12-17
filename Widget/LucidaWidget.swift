import SwiftUI
import WidgetKit

private struct LaunchEntry:TimelineEntry { let date:Date }
private struct Source:TimelineProvider {
    func placeholder(in context:Context)->LaunchEntry { LaunchEntry(date:Date()) }
    func getSnapshot(in context:Context,completion:@escaping (LaunchEntry)->Void) { completion(placeholder(in:context)) }
    func getTimeline(in context:Context,completion:@escaping (Timeline<LaunchEntry>)->Void) {
        completion(Timeline(entries:[placeholder(in:context)],policy:.never))
    }
}
private struct LaunchView:View {
    @Environment(\.widgetFamily) private var family
    let slot:Int
    var body:some View {
        Group {
            if family == .accessoryCircular {
                Image(systemName:"camera.fill").overlay(Text("\(slot)").font(.caption2.bold()).offset(x:15,y:-12))
            } else {
                VStack(alignment:.leading,spacing:9) {
                    Image(systemName:"camera.aperture").font(.largeTitle).foregroundStyle(.yellow)
                    Text("澄影").font(.headline)
                    Text("方案 0\(slot)  ↗").font(.caption.bold())
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            }
        }.widgetURL(URL(string:"lucidacamera://slot/\(slot)"))
    }
}
private func slotConfiguration(_ slot:Int)->some WidgetConfiguration {
        StaticConfiguration(kind:"com.lucida.rebuild.ios.quick\(slot)",provider:Source()) { _ in
            if #available(iOS 17.0, *) {
                LaunchView(slot:slot).containerBackground(for:.widget) { Color(white:0.08) }
            } else { LaunchView(slot:slot).padding(6) }
        }.configurationDisplayName("澄影 · 方案 \(slot)")
            .description("在澄影的个人方案中绑定快捷入口 \(slot)。")
            .supportedFamilies([.systemSmall,.accessoryCircular])
}
private struct FirstSlot:Widget {
    var body:some WidgetConfiguration { slotConfiguration(1) }
}
private struct SecondSlot:Widget {
    var body:some WidgetConfiguration { slotConfiguration(2) }
}
private struct ThirdSlot:Widget {
    var body:some WidgetConfiguration { slotConfiguration(3) }
}
@main
struct CameraSlots:WidgetBundle {
    var body:some Widget {
        FirstSlot()
        SecondSlot()
        ThirdSlot()
    }
}
