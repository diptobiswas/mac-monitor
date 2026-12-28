import Foundation
import SwiftUI
import WidgetKit

// Offscreen artwork checks on macOS. Uses only synthetic data and the shared SwiftUI renderer.
@main struct MediumProof {
    @MainActor static func main() throws {
        let folder = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let high = Reading(date: .now.addingTimeInterval(-3592), chip: "M5 Pro", cores: Array(repeating:100,count: 20),
                           usedRAM: 127 << 30, totalRAM: 128 << 30, swap: 14 << 30,
                           diskFree: 4_000_000_000, diskTotal: 1_000_000_000_000, battery: 9, plugged:false,
                           charging:false, thermal:"Critical", uptime: 8958061)
        let missing = Reading(date: .now.addingTimeInterval(-90000),chip:"Mac",cores:[],usedRAM:nil,totalRAM:0,
                             swap:nil,diskFree:nil,diskTotal:nil,battery:nil,plugged:false,charging:false,
                             thermal:"Unknown",uptime:0)
        let styles = MediumStyle.allCases.filter { $0 != .original }
        precondition(styles.count == 10 && Set(styles.map(\.name)).count == 10)
        precondition(Reading.example.peak?.number == 14 && Reading.example.diskUsedPercent == 38)
        precondition(high.highlight.value == "Critical" && missing.diskUsedPercent == nil)
        precondition(high.diskUsedPercent == 99 && missing.highlight.title == "Processor")
        func condition(power: Int = 70, plugged: Bool = false, disk: UInt64 = 90, ram: UInt64 = 6,
                       cpu: Int = 25, thermal: String = "Normal") -> Reading {
            Reading(date: .now, chip: "Test", cores: [cpu, cpu], usedRAM: ram << 30, totalRAM: 16 << 30,
                    swap: 2 << 30, diskFree: disk * 1_000_000_000, diskTotal: 100_000_000_000, battery: power,
                    plugged: plugged, charging: plugged, thermal: thermal, uptime: 3600)
        }
        precondition(condition(power: 15, disk: 5).highlight.title == "On battery")
        precondition(condition(power: 15, plugged: true, disk: 5).highlight.title == "Disk space left")
        precondition(condition(disk: 0).diskUsedPercent == 100)
        precondition(condition(ram: 15, cpu: 95).highlight.title == "RAM in use")
        precondition(condition(cpu: 90).highlight.value == "90%")
        precondition(condition().highlight.value == "75%" && condition().highlight.title == "CPU idle")
        precondition(Reading.example.highlight.title == "Busiest core")
        for (file,sample) in [("Designs",Reading.example),("Stress",high),("Missing",missing)] {
            let w: CGFloat = file == "Designs" ? 354 : 321
            let h: CGFloat = file == "Designs" ? 166 : 148
            let grid = Grid(horizontalSpacing: 20, verticalSpacing: 19) {
                ForEach(0..<5,id: \.self) { row in
                    GridRow {
                        ForEach(0..<2,id: \.self) { col in
                            let style = styles[row*2+col]
                            VStack(alignment: .leading,spacing:7) {
                                MediumFace(style: style, sample: sample, offline: file == "Missing") { RefreshSymbol() }
                                    .padding(15).frame(width: w,height: h)
                                    .background { WidgetSurface(style: style) }
                                    .clipShape(.rect(cornerRadius: 28))
                                    .overlay { RoundedRectangle(cornerRadius:28).stroke(.white.opacity(0.15),lineWidth:0.5) }
                                HStack {
                                    Text(style.name).font(.system(size:15,weight:.semibold))
                                    Text(style.focus).font(.system(size:13)).foregroundStyle(.secondary)
                                }.padding(.leading,9)
                            }
                        }
                    }
                }
            }
            let view = VStack(alignment: .leading,spacing:20) {
                HStack(spacing: 8) {
                    Text("Mac Monitor").font(.system(size:24,weight:.bold))
                    Spacer()
                    Text("Medium  /  Sample readings").font(.system(size:14,weight:.medium)).foregroundStyle(.secondary)
                }
                grid
            }
            .frame(width:2*w+20)
            .padding(26).background(Color(rgb:0x101013))
            .environment(\.colorScheme,.dark)
            let renderer = ImageRenderer(content:view)
            renderer.scale = 2
            guard let image = renderer.cgImage,
                  let data = NSBitmapImageRep(cgImage:image).representation(using:.png, properties:[:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to:folder.appending(path:file+".png"))
            print(file,image.width,image.height)
        }
    }
}
