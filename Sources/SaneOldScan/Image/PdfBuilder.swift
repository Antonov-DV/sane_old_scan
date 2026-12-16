import CoreGraphics
import Foundation

/// Запись многостраничного PDF. Размер каждой страницы — фактический
/// размер кадра (px / dpi), изображение занимает страницу целиком,
/// так что отсканированная область не растягивается на A4.
enum PdfBuilder {
    struct Page {
        let image: CGImage
        let dpi: Int
    }

    static func write(pages: [Page], to url: URL) throws {
        guard !pages.isEmpty else { throw SaneError.emptyPdf }

        let auxiliaryInfo: [CFString: Any] = [
            kCGPDFContextCreator: "SaneOldScan",
            kCGPDFContextTitle: url.deletingPathExtension().lastPathComponent
        ]

        // В новых SDK mediaBox импортируется как UnsafePointer<CGRect>;
        // CoreGraphics копирует прямоугольник при вызове, поэтому указатель
        // достаточно держать валидным на время вызовов create/beginPage.
        var initialBox = CGRect(origin: .zero, size: CGSize(width: 595.28, height: 841.89))
        guard let context = withUnsafePointer(to: initialBox, { initialBoxPointer in
            CGContext(url as CFURL,
                      mediaBox: initialBoxPointer,
                      auxiliaryInfo as CFDictionary)
        }) else {
            throw SaneError.encodeFailed(url.lastPathComponent)
        }

        for page in pages {
            let width = CGFloat(page.image.width)
            let height = CGFloat(page.image.height)
            guard width > 0, height > 0 else { continue }
            let dpi = page.dpi > 0 ? Double(page.dpi) : 300.0
            // Размер страницы в пунктах (72 dpi) из физических размеров кадра.
            let pageWidthPt = width * CGFloat(72.0 / dpi)
            let pageHeightPt = height * CGFloat(72.0 / dpi)
            var mediaBox = CGRect(origin: .zero,
                                  size: CGSize(width: pageWidthPt, height: pageHeightPt))
            try withUnsafePointer(to: mediaBox) { mediaBoxPointer in
                context.beginPage(mediaBox: mediaBoxPointer)
                context.draw(page.image, in: CGRect(origin: .zero,
                                                    size: CGSize(width: pageWidthPt,
                                                                 height: pageHeightPt)))
                // Без endPage() словарь страницы не попадёт в файл — PDF будет битым.
                context.endPage()
            }
        }
        context.closePDF()
    }
}
