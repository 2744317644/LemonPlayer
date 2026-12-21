import SwiftUI
import UIKit

/// 从海报里取色（详情页头部的背景用）。
enum PosterColors {
    /// 海报的「环境色」：把海报缩小后取平均色，再把饱和度和明暗限制在适合做背景的范围里。
    /// 它是一块干净纯色，不是模糊的海报。
    static func ambientColor(of image: UIImage) -> Color? {
        guard let cgImage = image.cgImage else { return nil }
        let width = 8
        let height = 12
        let bytesPerRow = width * 4
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bytesPerRow * height, alignment: MemoryLayout<UInt8>.alignment)
        defer { buffer.deallocate() }

        guard let context = CGContext(
            data: buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let pixels = buffer.assumingMemoryBound(to: UInt8.self)
        var red = 0.0
        var green = 0.0
        var blue = 0.0
        let count = Double(width * height)
        for index in 0..<Int(count) {
            red += Double(pixels[index * 4])
            green += Double(pixels[index * 4 + 1])
            blue += Double(pixels[index * 4 + 2])
        }
        let average = UIColor(
            red: red / count / 255,
            green: green / count / 255,
            blue: blue / count / 255,
            alpha: 1
        )

        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        // 太灰的颜色做背景没有存在感，太暗或太亮的又会让页面发闷：都拉回到中间一段
        return Color(
            UIColor(
                hue: hue,
                saturation: min(max(saturation, 0.45), 0.8),
                brightness: min(max(brightness, 0.45), 0.8),
                alpha: 1
            )
        )
    }
}
