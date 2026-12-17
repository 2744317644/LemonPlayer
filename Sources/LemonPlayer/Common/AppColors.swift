import SwiftUI

/// 强调色。柠檬黄用于深色底上的填充（进度条、选中标记）；
/// 白底上的文字和小图标要用深一档的琥珀色，纯黄在白底上对比度不够。
enum AppColors {
    /// 进度条、播放页的选中标记等填充
    static let accent = Color.yellow
    /// 浅色背景上的文字 / 小图标（#B8860B）
    static let accentText = Color(red: 0.72, green: 0.53, blue: 0.04)
}
