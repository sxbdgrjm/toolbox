import AppKit
import SwiftUI

enum ConversionKind: String, CaseIterable {
    case length = "长度", mass = "质量", temperature = "温度", time = "时间", data = "存储"

    // 各量纲以米、千克、摄氏度、秒、字节为基准。
    var units: [(symbol: String, scale: Double, offset: Double)] {
        switch self {
        case .length: return [("m",1,0), ("cm",0.01,0), ("mm",0.001,0), ("km",1000,0),
                              ("in",0.0254,0), ("ft",0.3048,0), ("mi",1609.344,0)]
        case .mass: return [("kg",1,0), ("g",0.001,0), ("lb",0.45359237,0), ("oz",0.028349523125,0)]
        case .temperature: return [("°C",1,0), ("°F",5.0/9,-32.0*5/9), ("K",1,-273.15)]
        case .time: return [("s",1,0), ("min",60,0), ("h",3600,0), ("ms",0.001,0), ("d",86400,0)]
        case .data: return [("B",1,0), ("KiB",1024,0), ("MiB",1048576,0), ("GiB",1073741824,0),
                            ("kB",1000,0), ("MB",1000000,0), ("GB",1000000000,0)]
        }
    }

    func convert(_ number: Double, from: Int, to: Int) -> Double? {
        let list = units
        guard list.indices.contains(from), list.indices.contains(to), number.isFinite else { return nil }
        let src = list[from], dest = list[to]
        let base = number * src.scale + src.offset
        let result = (base - dest.offset) / dest.scale
        return result.isFinite ? result : nil
    }
}

struct UnitConverterView: View {
    let theme: ThemeTokens
    @State private var kind: ConversionKind = .length
    @State private var input = "1"
    @State private var from = 0
    @State private var to = 1

    private var output: String? {
        guard let number = Double(input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let value = kind.convert(number, from: from, to: to) else { return nil }
        return Calc.format(value)
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("", selection: Binding(get: { kind }, set: { newKind in
                from = 0
                to = 1
                kind = newKind
            })) {
                ForEach(ConversionKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            HStack {
                TextField("输入数值", text: $input).textFieldStyle(.plain)
                unitPicker($from)
            }.padding(12).cardSurface(theme, radius: 12)
            Button {
                (from, to) = (to, from)
            } label: {
                Image(systemName: "arrow.up.arrow.down.circle.fill").font(.title2)
            }.buttonStyle(.plain).foregroundStyle(theme.accent).help("交换单位")
            HStack {
                Button {
                    guard let output else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(output, forType: .string)
                } label: {
                    Text(verbatim: output ?? "—").lineLimit(1).minimumScaleFactor(0.6)
                }.buttonStyle(.plain).help("点击复制结果")
                Spacer()
                unitPicker($to)
            }.padding(12).cardSurface(theme, radius: 12)
        }
        .font(.system(size: 18, weight: .medium, design: .monospaced))
        .foregroundStyle(theme.primaryText).padding(.top, 6)
    }

    private func unitPicker(_ selection: Binding<Int>) -> some View {
        Picker("", selection: selection) {
            ForEach(kind.units.indices, id: \.self) { index in
                Text(verbatim: kind.units[index].symbol).tag(index)
            }
        }.labelsHidden().frame(width: 92)
    }
}
