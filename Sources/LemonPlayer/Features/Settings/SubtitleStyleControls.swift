import SwiftUI
import LemonPersistence
import LemonSubtitle

/// 字幕样式编辑控件（设置页与播放页共用）：字号、文字颜色、描边、背景、底部边距都能改，改动实时生效。
struct SubtitleStyleControls: View {
    @Binding var style: SubtitleStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            slider(
                title: "字号",
                value: Binding(
                    get: { style.fontSize },
                    set: { style.fontSize = $0 }
                ),
                range: 14...40,
                display: "\(Int(style.fontSize))"
            )

            slider(
                title: "底部边距",
                value: Binding(
                    get: { style.bottomInset },
                    set: { style.bottomInset = $0 }
                ),
                range: 0...240,
                display: "\(Int(style.bottomInset))"
            )

            slider(
                title: "描边宽度",
                value: Binding(
                    get: { style.outlineWidth },
                    set: { style.outlineWidth = $0 }
                ),
                range: 0...6,
                display: String(format: "%.1f", style.outlineWidth)
            )

            slider(
                title: "背景不透明度",
                value: Binding(
                    get: { style.backgroundOpacity },
                    set: { style.backgroundOpacity = $0 }
                ),
                range: 0...1,
                display: "\(Int(style.backgroundOpacity * 100))%"
            )

            ColorPicker(
                "文字颜色",
                selection: Binding(
                    get: { Color(hex: style.textColorHex) },
                    set: { style.textColorHex = $0.hexString }
                ),
                supportsOpacity: false
            )
            ColorPicker(
                "描边颜色",
                selection: Binding(
                    get: { Color(hex: style.outlineColorHex) },
                    set: { style.outlineColorHex = $0.hexString }
                ),
                supportsOpacity: false
            )

            Text("对 SRT / VTT 字幕生效；ASS 特效字幕由播放内核按字幕文件自带的样式渲染。")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Button("恢复默认") {
                style = .default
            }
        }
    }

    private func slider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        display: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(display)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            Slider(value: value, in: range)
                .tint(.yellow)
        }
    }
}

/// 设置页里的「字幕样式」：读写全局样式。
struct SubtitleStyleSettingsView: View {
    @State private var style: SubtitleStyle = .default
    @State private var store = SubtitleStyleStore()

    var body: some View {
        Form {
            Section {
                SubtitleStyleControls(style: $style)
            } footer: {
                Text("全局生效，播放中的字幕会立即按新样式显示。")
            }
        }
        .navigationTitle("字幕样式")
        .task {
            style = await store.load()
        }
        .onChange(of: style) { _, newStyle in
            Task { await store.save(newStyle) }
        }
    }
}
