import CoreGraphics
import Foundation
import ImageIO

/// Запись отсканированных изображений в растровые форматы.
enum ImageEncoder {
    static func write(_ image: CGImage, format: ImageFormat, dpi: Int, to url: URL) throws {
        switch format {
        case .png:
            try writeRaster(image, dpi: dpi, to: url, type: "public.png", extraProperties: nil)
        case .jpeg:
            try writeRaster(image,
                            dpi: dpi,
                            to: url,
                            type: "public.jpeg",
                            extraProperties: [kCGImageDestinationLossyCompressionQuality: 0.92])
        case .pdf:
            // PDF собирается отдельно через PdfBuilder.
            throw SaneError.encodeFailed("PDF")
        }
    }

    private static func writeRaster(_ image: CGImage,
                                    dpi: Int,
                                    to url: URL,
                                    type: String,
                                    extraProperties: [CFString: Any]?) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else {
            throw SaneError.encodeFailed(url.lastPathComponent)
        }
        // DPI-метаданные: без них PNG/JPEG считаются 72 dpi и при печати
        // лист «разъезжается» на несколько страниц.
        var properties = extraProperties ?? [:]
        properties[kCGImagePropertyDPIWidth] = dpi
        properties[kCGImagePropertyDPIHeight] = dpi

        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            // Не оставлять после себя частичный файл.
            try? FileManager.default.removeItem(at: url)
            throw SaneError.encodeFailed(url.lastPathComponent)
        }
    }
}
