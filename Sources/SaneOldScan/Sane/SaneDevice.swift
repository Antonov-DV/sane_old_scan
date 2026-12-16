import Foundation
import CoreGraphics
import CSane

// Значения битовых масок SANE (макросы из sane.h в Swift не импортируются).
private let SANE_INFO_INEXACT: SANE_Int = 1 << 0

/// Открытое SANE-устройство.
///
/// Методы сериализуются очередью сессии, поэтому безопасно вызывать
/// их из любого потока. Долгие операции (`scan`) блокируют очередь —
/// отмена выполняется асинхронно (`requestCancelFromMain`): sane_cancel
/// разрешено звать из другого потока, плюс флаг `isCancelled` служит
/// для быстрого выхода из цикла чтения.
final class SaneDevice {
    let info: SaneDeviceInfo

    /// Жёсткий предел памяти под кадр (~1 ГБ на сырые данные скана),
    /// чтобы не пытаться выхватить 16 ГБ под кадр 4800 dpi.
    static let maxScanBytes = 1_000_000_000

    private let handle: UnsafeMutableRawPointer
    private let queue: DispatchQueue
    private let closed = AtomicFlag()
    /// Защита от параллельных sane_cancel (отмена из UI + defer в scan):
    /// у genesys внутри нет ни мьютексов, ни атомиков.
    private let cancelLock = NSLock()

    init(info: SaneDeviceInfo, handle: UnsafeMutableRawPointer, queue: DispatchQueue) {
        self.info = info
        self.handle = handle
        self.queue = queue
    }

    deinit {
        // Страховка на случай, если устройство забыли закрыть явно:
        // sane_close освобождает handle бэкенда, повторный вызов запрещён.
        guard !closed.isSet else { return }
        closed.set()
        let deviceHandle = handle
        queue.async {
            sane_close(deviceHandle)
        }
    }

    /// Явное закрытие устройства (обязательно перед выходом/переоткрытием).
    /// Повторный вызов — no-op, дальнейшие вызовы scan/readScanOptions
    /// после close() вернут ошибку.
    func close() {
        let deviceHandle = handle
        queue.sync {
            cancelLock.lock()
            defer { cancelLock.unlock() }
            guard !closed.isSet else { return }
            closed.set()
            sane_close(deviceHandle)
        }
    }

    /// Немедленная отмена сканирования из любого потока (стандарт SANE,
    /// п. 4.3.11 разрешает асинхронный sane_cancel): очередь в этот момент
    /// занята циклом чтения, поэтому внутрь queue.sync идти нельзя.
    /// Флаг closed проверяется под тем же замком, что и в close().
    private func requestCancelSync() {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        guard !closed.isSet else { return }
        sane_cancel(handle)
    }

    /// Асинхронная отмена: sane_cancel у genesys выполняет реальную
    /// USB-работу (остановка мотора, парковка каретки — до секунды),
    /// поэтому не должен блокировать main-поток.
    func requestCancelFromMain() {
        guard !closed.isSet else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self, !self.closed.isSet else { return }
            self.requestCancelSync()
        }
    }

    /// Синхронная отмена для завершения приложения (async-запрос при выходе
    /// мог бы не выполниться). Блокирует поток до остановки мотора.
    func terminateCancel() {
        requestCancelSync()
    }

    /// Сбрасывает кэш калибровки бэкенда (кнопочная опция clear-calibration):
    /// следующий скан откалибруется заново с текущими настройками
    /// (например, с включённым/выключенным профилем полосы).
    func clearCalibration() {
        queue.sync {
            guard !closed.isSet else { return }
            guard let index = findOption(named: "clear-calibration") else { return }
            var dummy: SANE_Word = 1
            var info: SANE_Int = 0
            _ = sane_control_option(handle, SANE_Int(index), SANE_ACTION_SET_VALUE, &dummy, &info)
        }
    }

    // MARK: - Возможности устройства

    /// Читает список разрешений, режимов и максимальную область из
    /// дескрипторов опций.
    func readScanOptions() throws -> DeviceScanOptions {
        try queue.sync {
            guard !closed.isSet else { throw SaneError.noDeviceHandle }
            var resolutions: [Int] = []
            var modeNames: [String] = []

            if let index = findOption(named: "resolution"), let descriptor = descriptor(index) {
                if descriptor.constraint_type == SANE_CONSTRAINT_WORD_LIST,
                   let words = descriptor.constraint.word_list {
                    let count = Int(words[0])
                    let isFixed = descriptor.type == SANE_TYPE_FIXED
                    if count > 0 {
                        resolutions = (1...count).map { i -> Int in
                            let raw = words[i]
                            return isFixed
                                ? Int((Double(raw) / 65536.0).rounded())
                                : Int(raw)
                        }.sorted()
                    }
                } else if descriptor.constraint_type == SANE_CONSTRAINT_RANGE,
                          let range = descriptor.constraint.range {
                    // Ряд бэкендов (epson2, avision…) отдают диапазон вместо
                    // списка — показываем стандартную сетку dpi внутри него.
                    let isFixed = descriptor.type == SANE_TYPE_FIXED
                    let minDpi = Self.fixedOrRaw(range.pointee.min, isFixed: isFixed)
                    let maxDpi = Self.fixedOrRaw(range.pointee.max, isFixed: isFixed)
                    let standard = [75, 100, 150, 200, 300, 600, 1200, 2400, 4800]
                    resolutions = standard.filter { Double($0) >= minDpi && Double($0) <= maxDpi }
                }
            }
            if resolutions.isEmpty {
                // Страховка на случай экзотического дескриптора.
                resolutions = [150, 200, 300, 600]
            }

            if let index = findOption(named: "mode"), let descriptor = descriptor(index) {
                if descriptor.constraint_type == SANE_CONSTRAINT_STRING_LIST,
                   let list = descriptor.constraint.string_list {
                    var i = 0
                    while let item = list[i] {
                        modeNames.append(String(cString: item))
                        i += 1
                    }
                }
            }

            return DeviceScanOptions(
                resolutions: resolutions,
                modeNames: modeNames,
                maxWidthMM: optionRangeMaxMM(named: "br-x") ?? 216.07,
                maxHeightMM: optionRangeMaxMM(named: "br-y") ?? 299.0)
        }
    }

    // MARK: - Сканирование

    /// Выполняет одно сканирование и возвращает собранный CGImage.
    ///
    /// - Parameters:
    ///   - resolution: разрешение в dpi
    ///   - mode: цветовой режим
    ///   - preview: быстрый предпросмотр (флаг preview бэкенда)
    ///   - crop: область сканирования в мм; nil — весь лист
    ///   - onProgress: прогресс [0..1], вызывается из фонового потока
    ///   - isCancelled: проверка отмены, вызывается между порциями данных
    func scan(resolution: Int,
              mode: SaneOldScanMode,
              preview: Bool,
              crop: CropRectMM?,
              onProgress: @escaping (Double) -> Void,
              isCancelled: @escaping () -> Bool) throws -> ScanResult {
        try queue.sync {
            guard !closed.isSet else { throw SaneError.noDeviceHandle }
            try setModeOption(mode)
            // Глубина — строго 8 бит (упрощает сборку изображения).
            if let depthIndex = findOption(named: "depth") {
                _ = try? setIntOption(depthIndex, value: 8)
            }
            try setResolutionOption(resolution)
            // Геометрия выставляется всегда: опции переживают сканы,
            // и область прошлого скана «протекла» бы в следующий.
            try setGeometryOption(crop)
            if preview, let previewIndex = findOption(named: "preview") {
                _ = try? setIntOption(previewIndex, value: 1)
            }
            defer {
                if preview, let previewIndex = findOption(named: "preview") {
                    _ = try? setIntOption(previewIndex, value: 0)
                }
            }

            // sane_cancel обязателен после sane_start и безопасен после
            // неудачного старта: снимает «занятость» устройства, возвращает
            // каретку и лампу в исходное состояние.
            defer {
                cancelLock.lock()
                sane_cancel(handle)
                cancelLock.unlock()
            }

            let startStatus = sane_start(handle)
            guard startStatus == SANE_STATUS_GOOD else {
                throw SaneError.status(startStatus, operation: L10n.t("Starting the scan"))
            }

            var parameters = SANE_Parameters()
            let parametersStatus = sane_get_parameters(handle, &parameters)
            guard parametersStatus == SANE_STATUS_GOOD else {
                throw SaneError.status(parametersStatus, operation: L10n.t("Getting parameters"))
            }
            // 8 бит — основной путь; 1 бит — lineart у большинства бэкендов
            // (bit Depth=8 они игнорируют). Всё остальное — ошибка.
            let isLineart1Bit = parameters.depth == 1 && parameters.format == SANE_FRAME_GRAY
            guard parameters.depth == 8 || isLineart1Bit else {
                throw SaneError.unexpectedDepth(parameters.depth)
            }
            guard parameters.last_frame != 0 else {
                throw SaneError.unsupportedFrame(parameters.format)
            }

            let bytesPerLine = Int(parameters.bytes_per_line)
            let width = Int(parameters.pixels_per_line)
            let declaredHeight = Int(parameters.lines)
            // Высота -1 = «неизвестна» (auto-length у ADF): растём до EOF.
            let knownHeight = declaredHeight > 0
            guard width > 0, bytesPerLine > 0, knownHeight || bytesPerLine >= (width + 7) / 8 else {
                throw SaneError.imageBuildFailed
            }
            let expected = knownHeight ? bytesPerLine * declaredHeight : 0
            if knownHeight, expected > Self.maxScanBytes {
                throw SaneError.imageTooLarge(gigabytes: Double(expected) / 1_000_000_000.0)
            }

            var capacity = knownHeight ? expected : bytesPerLine * 64
            guard capacity > 0, capacity <= Self.maxScanBytes else {
                throw SaneError.imageTooLarge(gigabytes: Double(capacity) / 1_000_000_000.0)
            }
            var buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 64)
            defer { buffer.deallocate() }

            let chunkSize = 256 * 1024
            let chunk = UnsafeMutableRawPointer.allocate(byteCount: chunkSize, alignment: 64)
            defer { chunk.deallocate() }

            var received = 0
            var zeroLengthReads = 0
            var finished = false
            while !finished {
                if isCancelled() {
                    throw SaneError.cancelled
                }
                var length: SANE_Int = 0
                let readStatus = sane_read(
                    handle,
                    chunk.assumingMemoryBound(to: SANE_Byte.self),
                    SANE_Int(chunkSize),
                    &length)
                switch readStatus {
                case SANE_STATUS_GOOD:
                    let count = Int(length)
                    if count < 0 {
                        throw SaneError.status(SANE_STATUS_IO_ERROR, operation: L10n.t("Reading data"))
                    }
                    if count == 0 {
                        zeroLengthReads += 1
                        if zeroLengthReads > 200 {
                            throw SaneError.status(SANE_STATUS_IO_ERROR, operation: L10n.t("Reading data"))
                        }
                        usleep(10_000)
                        continue
                    }
                    zeroLengthReads = 0
                    if received + count > capacity {
                        // Рост буфера — только для неизвестной высоты; при
                        // известной данные больше ожидания означают сбой.
                        guard !knownHeight else {
                            throw SaneError.imageBuildFailed
                        }
                        var newCapacity = max(capacity * 2, received + count)
                        while received + count > newCapacity {
                            newCapacity *= 2
                        }
                        guard newCapacity <= Self.maxScanBytes else {
                            throw SaneError.imageTooLarge(
                                gigabytes: Double(newCapacity) / 1_000_000_000.0)
                        }
                        let grown = UnsafeMutableRawPointer.allocate(byteCount: newCapacity, alignment: 64)
                        grown.copyMemory(from: buffer, byteCount: received)
                        buffer.deallocate()
                        buffer = grown
                        capacity = newCapacity
                    }
                    memcpy(buffer + received, chunk, count)
                    received += count
                    // Высота неизвестна — прогресс оцениваем по «типичной» странице.
                    let fraction = knownHeight
                        ? Double(received) / Double(expected)
                        : Double(received) / Double(bytesPerLine * 3000)
                    onProgress(min(fraction, 0.99))
                case SANE_STATUS_EOF:
                    finished = true
                case SANE_STATUS_CANCELLED:
                    throw SaneError.cancelled
                default:
                    // Прерванное отменой чтение бэкенд может отдать как
                    // ошибку ввода-вывода — сообщаем честную причину.
                    if isCancelled() {
                        throw SaneError.cancelled
                    }
                    throw SaneError.status(readStatus, operation: L10n.t("Reading data"))
                }
            }
            if isCancelled() {
                throw SaneError.cancelled
            }
            onProgress(1.0)

            let completeRows = received / bytesPerLine
            guard completeRows > 0 else {
                throw SaneError.imageBuildFailed
            }

            let image = try Self.assembleImage(
                buffer: buffer,
                bytesReceived: received,
                width: width,
                height: completeRows,
                bytesPerLine: bytesPerLine,
                depth: Int(parameters.depth),
                format: parameters.format)
            return ScanResult(image: image, dpi: actualResolution(fallback: resolution))
        }
    }

    // MARK: - Сборка изображения

    /// Переписывает данные сканера в bitmap-контекст (RGBA / Gray)
    /// и возвращает CGImage. Отдельный контекст нужен, потому что
    /// CGContext не поддерживает 24-битный RGB без альфы.
    private static func assembleImage(buffer: UnsafeMutableRawPointer,
                                      bytesReceived: Int,
                                      width: Int,
                                      height: Int,
                                      bytesPerLine: Int,
                                      depth: Int,
                                      format: SANE_Frame) throws -> CGImage {
        // 1-битный lineart: биты разворачиваются в 0/255
        // (0 — чёрный, 1 — белый, стандарт SANE §3.2.1).
        if depth == 1 {
            let bytesPerPixelRow = (width + 7) / 8
            guard format == SANE_FRAME_GRAY, bytesPerLine >= bytesPerPixelRow,
                  bytesReceived >= height * bytesPerLine else {
                throw SaneError.imageBuildFailed
            }
            let colorSpace = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)
                ?? CGColorSpaceCreateDeviceGray()
            guard let canvas = CGContext(data: nil,
                                         width: width,
                                         height: height,
                                         bitsPerComponent: 8,
                                         bytesPerRow: width,
                                         space: colorSpace,
                                         bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let destination = canvas.data else {
                throw SaneError.imageBuildFailed
            }
            let destinationBytes = destination.assumingMemoryBound(to: UInt8.self)
            for row in 0..<height {
                let sourceRow = buffer.advanced(by: row * bytesPerLine)
                    .assumingMemoryBound(to: UInt8.self)
                let targetRow = destination.advanced(by: row * width)
                    .assumingMemoryBound(to: UInt8.self)
                for x in 0..<width {
                    let bit = (Int(sourceRow[x / 8]) >> (7 - (x % 8))) & 1
                    targetRow[x] = bit == 1 ? 255 : 0
                }
            }
            guard let image = canvas.makeImage() else {
                throw SaneError.imageBuildFailed
            }
            return image
        }

        let colorSpace: CGColorSpace
        let destinationBytesPerPixel: Int
        let bitmapInfo: UInt32

        switch format {
        case SANE_FRAME_RGB:
            guard bytesPerLine >= width * 3, bytesReceived >= height * bytesPerLine else {
                throw SaneError.imageBuildFailed
            }
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            destinationBytesPerPixel = 4
            // 32-битный big-endian + непрозрачная альфа в конце: в памяти R,G,B,255.
            bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        case SANE_FRAME_GRAY:
            guard bytesPerLine >= width, bytesReceived >= height * bytesPerLine else {
                throw SaneError.imageBuildFailed
            }
            colorSpace = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) ?? CGColorSpaceCreateDeviceGray()
            destinationBytesPerPixel = 1
            bitmapInfo = CGImageAlphaInfo.none.rawValue
        default:
            throw SaneError.unsupportedFrame(format)
        }

        let destinationBytesPerRow = width * destinationBytesPerPixel
        guard let canvas = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: destinationBytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo) else {
            throw SaneError.imageBuildFailed
        }
        guard let destination = canvas.data else {
            throw SaneError.imageBuildFailed
        }

        for row in 0..<height {
            let sourceRow = buffer.advanced(by: row * bytesPerLine)
                .assumingMemoryBound(to: UInt8.self)
            let destinationRow = destination.advanced(by: row * destinationBytesPerRow)
                .assumingMemoryBound(to: UInt8.self)
            if format == SANE_FRAME_RGB {
                for pixel in 0..<width {
                    let source = sourceRow.advanced(by: pixel * 3)
                    let target = destinationRow.advanced(by: pixel * 4)
                    target[0] = source[0]   // R
                    target[1] = source[1]   // G
                    target[2] = source[2]   // B
                    target[3] = 255         // A
                }
            } else {
                memcpy(destinationRow, sourceRow, width)
            }
        }

        guard let image = canvas.makeImage() else {
            throw SaneError.imageBuildFailed
        }
        return image
    }

    // MARK: - Опции устройства

    private func optionCount() -> Int {
        var count: SANE_Word = 0
        let status = sane_control_option(handle, 0, SANE_ACTION_GET_VALUE, &count, nil)
        guard status == SANE_STATUS_GOOD else { return 0 }
        return Int(count)
    }

    private func descriptor(_ index: Int) -> SANE_Option_Descriptor? {
        guard let pointer = sane_get_option_descriptor(handle, SANE_Int(index)) else { return nil }
        return pointer.pointee
    }

    private func findOption(named name: String) -> Int? {
        let count = optionCount()
        guard count > 1 else { return nil }
        for index in 1..<count {
            guard let optionDescriptor = descriptor(index), let optionName = optionDescriptor.name else {
                continue
            }
            if String(cString: optionName) == name {
                return index
            }
        }
        return nil
    }

    /// Возвращает true, если значение было установлено неточно (округлено бэкендом).
    @discardableResult
    private func setIntOption(_ index: Int, value: SANE_Word) throws -> Bool {
        var valueCopy = value
        var info: SANE_Int = 0
        let status = sane_control_option(handle, SANE_Int(index), SANE_ACTION_SET_VALUE, &valueCopy, &info)
        guard status == SANE_STATUS_GOOD else {
            throw SaneError.status(status, operation: L10n.t("Setting option #%d").replacingOccurrences(of: "%d", with: String(index)))
        }
        return info & SANE_INFO_INEXACT != 0
    }

    private func setModeOption(_ mode: SaneOldScanMode) throws {
        // Опция/режим необязательны: у устройства без «mode» сканируем
        // дефолтным режимом бэкенда.
        guard let index = findOption(named: "mode"), let optionDescriptor = descriptor(index),
              optionDescriptor.constraint_type == SANE_CONSTRAINT_STRING_LIST,
              let list = optionDescriptor.constraint.string_list else {
            return
        }
        var names: [String] = []
        var i = 0
        while let item = list[i] {
            names.append(String(cString: item))
            i += 1
        }
        guard let value = SaneOldScanMode.matchingBackendName(for: mode, in: names) else {
            // У устройства нет такого режима — используем его дефолт.
            return
        }
        try setStringOption(index, value: value)
    }

    private func setResolutionOption(_ dpi: Int) throws {
        // Без опции resolution сканируем дефолтным разрешением бэкенда.
        guard let index = findOption(named: "resolution"), let optionDescriptor = descriptor(index) else {
            return
        }
        if optionDescriptor.type == SANE_TYPE_FIXED {
            try setIntOption(index, value: SANE_Int((Double(dpi) * 65536.0).rounded()))
        } else {
            try setIntOption(index, value: SANE_Int(dpi))
        }
    }

    // MARK: - Геометрия области сканирования

    private static func fixedOrRaw(_ value: SANE_Word, isFixed: Bool) -> Double {
        isFixed ? Double(value) / 65536.0 : Double(value)
    }

    /// Максимум range-констрейнта опции в мм (для br-x/br-y это границы стекла).
    private func optionRangeMaxMM(named name: String) -> Double? {
        guard let index = findOption(named: name), let optionDescriptor = descriptor(index),
              optionDescriptor.constraint_type == SANE_CONSTRAINT_RANGE,
              let range = optionDescriptor.constraint.range else {
            return nil
        }
        let isFixed = optionDescriptor.type == SANE_TYPE_FIXED
        return Self.fixedOrRaw(range.pointee.max, isFixed: isFixed)
    }

    /// Устанавливает область сканирования; nil — полный лист. Устройства
    /// без геометрических опций (часть ADF-моделей) сканируют полный лист
    /// по умолчанию — опции просто пропускаются.
    private func setGeometryOption(_ crop: CropRectMM?) throws {
        guard let maxX = optionRangeMaxMM(named: "br-x"),
              let maxY = optionRangeMaxMM(named: "br-y"),
              findOption(named: "tl-x") != nil,
              findOption(named: "tl-y") != nil else {
            return
        }
        // Сначала полный диапазон: при переносе области промежуточное
        // состояние tl > br бэкенд мог бы трактовать как нулевую ширину.
        try setMMOption(named: "tl-x", mm: 0)
        try setMMOption(named: "tl-y", mm: 0)
        try setMMOption(named: "br-x", mm: maxX)
        try setMMOption(named: "br-y", mm: maxY)
        guard let crop else { return }
        let x0 = min(crop.x0, crop.x1)
        let x1 = max(crop.x0, crop.x1)
        let y0 = min(crop.y0, crop.y1)
        let y1 = max(crop.y0, crop.y1)
        try setMMOption(named: "tl-x", mm: max(x0, 0))
        try setMMOption(named: "tl-y", mm: max(y0, 0))
        try setMMOption(named: "br-x", mm: min(x1, maxX))
        try setMMOption(named: "br-y", mm: min(y1, maxY))
    }

    private func setMMOption(named name: String, mm: Double) throws {
        guard let index = findOption(named: name), let optionDescriptor = descriptor(index) else {
            throw SaneError.optionNotFound(name)
        }
        if optionDescriptor.type == SANE_TYPE_FIXED {
            try setIntOption(index, value: SANE_Int((mm * 65536.0).rounded()))
        } else {
            try setIntOption(index, value: SANE_Int(mm.rounded()))
        }
    }

    private func actualResolution(fallback: Int) -> Int {
        // Внимание: вызывается до отложенного sane_cancel, поэтому genesys
        // отвечает DEVICE_BUSY на любые control_option (отказ случится уже
        // в optionCount) — в этом случае возвращаем запрошенное разрешение
        // (для word-list оно точное, без INEXACT).
        guard let index = findOption(named: "resolution"), let optionDescriptor = descriptor(index) else {
            return fallback
        }
        var value: SANE_Word = 0
        let status = sane_control_option(handle, SANE_Int(index), SANE_ACTION_GET_VALUE, &value, nil)
        guard status == SANE_STATUS_GOOD else { return fallback }
        if optionDescriptor.type == SANE_TYPE_FIXED {
            return Int((Double(value) / 65536.0).rounded())
        }
        return Int(value)
    }

    private func setStringOption(_ index: Int, value: String) throws {
        guard let optionDescriptor = descriptor(index) else {
            throw SaneError.optionNotFound("#\(index)")
        }
        let size = max(Int(optionDescriptor.size), 64)
        let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: size)
        defer { buffer.deallocate() }
        memset(buffer, 0, size)
        strncpy(buffer, value, size - 1)
        var info: SANE_Int = 0
        let status = sane_control_option(handle, SANE_Int(index), SANE_ACTION_SET_VALUE, buffer, &info)
        guard status == SANE_STATUS_GOOD else {
            throw SaneError.status(status, operation: L10n.t("Setting option #%d").replacingOccurrences(of: "%d", with: String(index)))
        }
    }
}
