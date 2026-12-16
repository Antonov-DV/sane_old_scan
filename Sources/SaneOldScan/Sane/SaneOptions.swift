import CoreGraphics

/// Цветовой режим сканирования. Бэкенды SANE называют режимы по-разному
/// ("Color"/"CColor", "Gray"/"Grey"/"Mono", "Lineart"/"Binary"/"Dither"),
/// поэтому режим сопоставляется с именами устройства по ключевым словам.
enum SaneOldScanMode: String, CaseIterable, Identifiable, Hashable {
    case color
    case gray
    case lineart

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .color: return L10n.t("Color")
        case .gray: return L10n.t("Grayscale")
        case .lineart: return L10n.t("Black & white")
        }
    }

    /// Ключевые слова в имени режима бэкенда (case-insensitive).
    /// Сопоставление идёт от специфичных режимов к общим, иначе
    /// "Color Lineart" (umax) классифицировался бы как color.
    var keywords: [String] {
        switch self {
        case .color: return ["color"]
        case .gray: return ["gray", "grey", "mono"]
        case .lineart: return ["lineart", "binary", "halftone", "dither", "blackandwhite", "bw", "b&w", "b/w"]
        }
    }

    /// Режим, соответствующий имени бэкенда; nil — незнакомое имя.
    static func fromBackendName(_ name: String) -> SaneOldScanMode? {
        // Без пробелов: "Line art" → "lineart".
        let lower = name.lowercased().replacingOccurrences(of: " ", with: "")
        for mode in [SaneOldScanMode.lineart, .gray, .color] {
            if mode.keywords.contains(where: { lower.contains($0) }) {
                return mode
            }
        }
        return nil
    }

    /// Имя режима бэкенда для этого режима: сначала точное совпадение с
    /// каноническим именем, затем самое короткое из подходящих ("Color"
    /// вместо "Color Lineart").
    static func matchingBackendName(for mode: SaneOldScanMode, in names: [String]) -> String? {
        let candidates = names.filter { fromBackendName($0) == mode }
        if let exact = candidates.first(where: { $0.lowercased() == mode.rawValue }) {
            return exact
        }
        return candidates.min(by: { $0.count < $1.count })
    }
}

/// Область сканирования в миллиметрах от левого верхнего угла стекла.
struct CropRectMM {
    let x0: Double
    let y0: Double
    let x1: Double
    let y1: Double
}

/// Возможности устройства, прочитанные из дескрипторов опций SANE.
struct DeviceScanOptions {
    /// Доступные разрешения (dpi), по возрастанию.
    let resolutions: [Int]
    /// Названия режимов в терминологии бэкенда ("Color", "Gray", "Lineart"...).
    let modeNames: [String]
    /// Максимальная область сканирования (мм); если опций геометрии нет —
    /// A4 по умолчанию.
    let maxWidthMM: Double
    let maxHeightMM: Double
}

/// Результат сканирования.
struct ScanResult {
    let image: CGImage
    let dpi: Int
}
