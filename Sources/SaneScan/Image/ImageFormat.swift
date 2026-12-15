import Foundation

/// Выходной формат файла.
enum ImageFormat: String, CaseIterable, Identifiable {
    case png
    case jpeg
    case pdf

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .pdf: return "PDF (многостр.)"
        }
    }

    var fileExtension: String { rawValue }
}
