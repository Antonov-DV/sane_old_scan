import CoreGraphics
import Foundation

/// Автобаланс белого: выравнивает каналы по медиане ярких пикселей кадра.
/// Бэкенд LiDE 100 калибруется по внутренней белой полосе, которая со
/// временем желтеет, поэтому сканы получают лёгкий сине-фиолетовый сдвиг
/// (синий канал усилен на ~10/255). Постобработка делает бумагу
/// нейтрально-белой, сохраняя общую яркость.
enum AutoWhiteBalance {
    /// Порог «яркого» пикселя (фон бумаги): все каналы выше этого значения.
    private static let brightThreshold: UInt8 = 170
    /// Допустимый цветовой разброс нейтрального пикселя: исключает цветной
    /// контент (подписи, стикеры) из статистики.
    private static let neutralSpread: Int = 40
    /// Доля ярких пикселей в кадре, ниже которой баланс не применяется.
    private static let minBrightFraction = 0.005
    /// Допустимые пределы усиления/ослабления канала.
    private static let minGain = 0.85
    private static let maxGain = 1.35

    static func apply(to image: CGImage) -> CGImage? {
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32 else {
            return nil // обрабатываем только обычные 8-бит RGB(A) кадры
        }
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        // Буфером владеет CoreGraphics (data: nil) — никакой ручной lifetimes.
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)
                                          ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue |
                                          CGBitmapInfo.byteOrder32Big.rawValue),
              let rawBuffer = context.data else {
            return nil
        }
        let buffer = rawBuffer.assumingMemoryBound(to: UInt8.self)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Гистограммы нейтральных ярких пикселей по каналам
        // (прореживание до ~1M точек).
        var histograms = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3)
        let threshold = Int(brightThreshold)
        let step = max(1, (width * height) / 1_000_000)
        var brightSamples = 0
        var sampled = 0
        var index = 0
        let limit = bytesPerRow * height
        while index < limit {
            let r = Int(buffer[index])
            let g = Int(buffer[index + 1])
            let b = Int(buffer[index + 2])
            sampled += 1
            if min(r, g, b) > threshold, max(r, g, b) - min(r, g, b) <= neutralSpread {
                histograms[0][r] += 1
                histograms[1][g] += 1
                histograms[2][b] += 1
                brightSamples += 1
            }
            index += step * 4
        }
        guard sampled > 0, brightSamples > max(1000, Int(Double(sampled) * minBrightFraction)) else {
            return nil // почти нет белого фона — не трогаем
        }

        // Медиана каждого канала по ярким пикселям.
        let medians: [Int] = (0..<3).map { channel -> Int in
            let target = (brightSamples + 1) / 2
            var seen = 0
            for value in (threshold + 1)...255 {
                seen += histograms[channel][value]
                if seen >= target {
                    return value
                }
            }
            return 255
        }

        let brightest = max(medians[0], medians[1], medians[2])
        let gains = medians.map { median -> Double in
            min(maxGain, max(minGain, Double(brightest) / Double(median)))
        }
        // Баланс уже нейтральный — экономим проход по пикселям.
        if gains.allSatisfy({ abs($0 - 1.0) < 0.01 }) {
            return nil
        }

        var lut = [[UInt8]](repeating: [UInt8](repeating: 0, count: 256), count: 3)
        for channel in 0..<3 {
            for value in 0...255 {
                let scaled = Int(Double(value) * gains[channel])
                lut[channel][value] = UInt8(min(scaled, 255))
            }
        }

        var i = 0
        while i < limit {
            buffer[i] = lut[0][Int(buffer[i])]
            buffer[i + 1] = lut[1][Int(buffer[i + 1])]
            buffer[i + 2] = lut[2][Int(buffer[i + 2])]
            i += 4
        }

        return context.makeImage()
    }
}
