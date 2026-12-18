import SwiftUI
import LemonGuangya

/// 文件类型图标：圆角着色方块 + SF Symbol（Files / VidHub 风格）。
struct FileIconView: View {
    let kind: FileKind

    init(file: GuangyaFile) {
        kind = file.kind
    }

    init(kind: FileKind) {
        self.kind = kind
    }

    var body: some View {
        let style = Self.style(for: kind)
        Image(systemName: style.symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(style.color)
            .frame(width: 36, height: 36)
            .background(style.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    static func style(for kind: FileKind) -> (symbol: String, color: Color) {
        switch kind {
        case .folder: return ("folder.fill", .yellow)
        case .video: return ("film", .blue)
        case .audio: return ("music.note", .purple)
        case .image: return ("photo", .green)
        case .document: return ("doc.text", .orange)
        case .archive: return ("archivebox", .brown)
        case .torrent: return ("link", .cyan)
        case .other: return ("doc", .gray)
        }
    }
}
