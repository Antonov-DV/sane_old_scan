import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// Ошибка для показа в диалоге.
struct ErrorBox: Identifiable {
    let id = UUID()
    let text: String
}

/// Ключи настроек + однократный перенос значений со старых ключей LideScan.
private enum Defaults {
    static let resolution = "saneoldscan.resolution"
    static let mode = "saneoldscan.mode"
    static let format = "saneoldscan.format"
    static let folder = "saneoldscan.folder"
    static let awb = "saneoldscan.awb"
    static let stripProfile = "saneoldscan.stripProfile"
    static let device = "saneoldscan.device"
}

/// Главное состояние приложения. Все изменения @Published-свойств
/// выполняются в главном потоке (через runOnMain); работа с SANE и
/// кодирование изображений — в фоновых потоках.
final class ScanViewModel: ObservableObject {
    /// Жёсткий предел памяти под кадр: совпадает с лимитом SaneDevice.
    private static let maxScanBytes = SaneDevice.maxScanBytes

    // MARK: - Состояние для UI

    @Published var scannerReady = false
    @Published var isSearching = false
    @Published var scannerTitle = L10n.t("Searching for scanner…")
    /// Все найденные SANE-устройства (для выбора, если их несколько).
    @Published var devices: [SaneDeviceInfo] = []
    /// Имя устройства, открытого сейчас (и выбор прошлой сессии).
    @Published var selectedDeviceName: String? {
        didSet { UserDefaults.standard.set(selectedDeviceName, forKey: Defaults.device) }
    }
    /// Патч профиля полосы поддерживает только LiDE 100 — тумблер
    /// показывается только для него.
    @Published var isStripProfileSupported = false
    @Published var resolutions: [Int] = []
    @Published var resolution: Int = 300 {
        didSet { UserDefaults.standard.set(resolution, forKey: Defaults.resolution) }
    }
    @Published var modes: [SaneOldScanMode] = []
    @Published var mode: SaneOldScanMode = .color {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Defaults.mode) }
    }
    @Published var format: ImageFormat = .png {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: Defaults.format) }
    }
    @Published var saveFolder: URL {
        didSet { UserDefaults.standard.set(saveFolder.path, forKey: Defaults.folder) }
    }
    /// Автобаланс белого (компенсация цветового сдвига от состаренной
    /// калибровочной полосы).
    @Published var autoWhiteBalance = true {
        didSet { UserDefaults.standard.set(autoWhiteBalance, forKey: Defaults.awb) }
    }
    /// Попиксельная коррекция по профилю состаренной полосы (патч бэкенда).
    @Published var autoStripProfile = true {
        didSet { UserDefaults.standard.set(autoStripProfile, forKey: Defaults.stripProfile) }
    }
    /// Выделенная на превью область (нормализованная 0…1, от левого
    /// верхнего угла изображения); nil — весь лист.
    @Published var selectionRect: CGRect?
    @Published var selectionSizeText: String?
    /// Рамка в процессе перетаскивания (для отрисовки до завершения жеста).
    @Published var dragRect: CGRect?
    @Published var isBusy = false
    /// Идёт именно фаза сканера (для показа кнопки «Отмена»):
    /// при кодировании/записи PDF отмена сканера уже невозможна.
    @Published var isScanning = false
    @Published var progress: Double = 0
    @Published var statusText = L10n.t("Searching for scanner…")
    @Published var previewImage: NSImage?
    @Published var pendingPdfPages = 0
    @Published var lastSavedURL: URL?
    @Published var errorBox: ErrorBox?

    // MARK: - Внутреннее состояние

    private let session = SaneSession.shared
    private var device: SaneDevice?
    private let cancelFlag = AtomicFlag()
    private var pdfPages: [PdfBuilder.Page] = []
    private var bootstrapped = false
    /// Максимальная область стекла (мм) — из опций устройства.
    private var maxScanWidthMM = 216.07
    private var maxScanHeightMM = 299.0

    init() {
        Self.migrateOldDefaults()
        let defaults = UserDefaults.standard
        if let folderPath = defaults.string(forKey: Defaults.folder) {
            saveFolder = URL(fileURLWithPath: folderPath)
        } else {
            saveFolder = Self.defaultSaveFolder()
        }
        if let formatRaw = defaults.string(forKey: Defaults.format),
           let savedFormat = ImageFormat(rawValue: formatRaw) {
            format = savedFormat
        }
        if let savedResolution = defaults.object(forKey: Defaults.resolution) as? Int {
            resolution = savedResolution
        }
        if let modeRaw = defaults.string(forKey: Defaults.mode),
           let savedMode = SaneOldScanMode(rawValue: modeRaw) {
            mode = savedMode
        }
        if defaults.object(forKey: Defaults.awb) != nil {
            autoWhiteBalance = defaults.bool(forKey: Defaults.awb)
        }
        if defaults.object(forKey: Defaults.stripProfile) != nil {
            autoStripProfile = defaults.bool(forKey: Defaults.stripProfile)
        }
        selectedDeviceName = defaults.string(forKey: Defaults.device)
        applyStripProfileEnv()

        // Корректное завершение: закрыть устройство и SANE.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main) { [weak self] _ in
                self?.prepareForTermination()
            }
    }

    static func defaultSaveFolder() -> URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        return pictures.appendingPathComponent("Scans")
    }

    /// Настройки прошлых эпох (LideScan → SaneScan → SaneOldScan)
    /// переезжают на новые ключи один раз. Старые домены читаем явно
    /// через suiteName — новый бандл их сам по себе не видит.
    private static func migrateOldDefaults() {
        let defaults = UserDefaults.standard
        let suffixes = ["resolution", "mode", "format", "folder", "awb", "stripProfile"]
        let oldDomains = [
            ("ru.local.lidescan", "lide."),
            ("ru.local.sanescan", "sanescan."),
        ]
        for (domain, prefix) in oldDomains {
            guard let old = UserDefaults(suiteName: domain) else { continue }
            for suffix in suffixes {
                let newKey = "saneoldscan." + suffix
                guard defaults.object(forKey: newKey) == nil,
                      var value = old.object(forKey: prefix + suffix) else { continue }
                // Старые rawValue режимов были с большой буквы ("Color").
                if suffix == "mode", let text = value as? String {
                    value = text.lowercased()
                }
                defaults.set(value, forKey: newKey)
            }
        }
    }

    // MARK: - Коррекции

    private func applyStripProfileEnv() {
        let path = autoStripProfile
            ? NSHomeDirectory() + "/.sane/canon-lide-100-strip-profile.txt"
            : "/nonexistent"
        setenv("LIDE100_STRIP_PROFILE", path, 1)
    }

    /// Переключение коррекции полосы: обновить env и сбросить кэш
    /// калибровки, чтобы следующий скан пересчитался с новыми настройками.
    /// Вызов синхронный и только из main: кнопка clear-calibration не
    /// делает USB-работы, а isBusy/isSearching защищают очередь.
    func setStripProfile(enabled: Bool) {
        guard autoStripProfile != enabled else { return }
        autoStripProfile = enabled
        applyStripProfileEnv()
        guard !isBusy, !isSearching else { return }
        device?.clearCalibration()
    }

    // MARK: - Выделение области

    func setSelection(_ rect: CGRect?) {
        // Порог единый с cropMM: рамка на превью всегда соответствует
        // тому, что реально будет отсканировано.
        if let rect, cropMM(from: rect) != nil {
            selectionRect = rect
            let w = Int((rect.width * maxScanWidthMM).rounded())
            let h = Int((rect.height * maxScanHeightMM).rounded())
            selectionSizeText = String(format: L10n.t("Area: %d×%d mm"), w, h)
        } else {
            selectionRect = nil
            selectionSizeText = nil
        }
    }

    /// CropRectMM из нормализованного выделения; слишком малое выделение
    /// (< 2% страницы) трактуется как случайный клик.
    private func cropMM(from selection: CGRect) -> CropRectMM? {
        guard selection.width > 0.02, selection.height > 0.02 else { return nil }
        let x0 = max(0, min(selection.minX, 1)) * maxScanWidthMM
        let y0 = max(0, min(selection.minY, 1)) * maxScanHeightMM
        let x1 = max(0, min(selection.maxX, 1)) * maxScanWidthMM
        let y1 = max(0, min(selection.maxY, 1)) * maxScanHeightMM
        guard x1 - x0 >= 5, y1 - y0 >= 5 else { return nil }
        return CropRectMM(x0: x0, y0: y0, x1: x1, y1: y1)
    }

    // MARK: - Обнаружение устройства

    /// Вызывается один раз при появлении окна.
    func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        findAndOpenDevice()
    }

    func refreshScanner() {
        findAndOpenDevice()
    }

    /// Переключение на устройство из списка (виден при 2+ сканерах).
    func selectDevice(_ name: String) {
        guard name != selectedDeviceName, !isBusy, !isSearching else { return }
        selectedDeviceName = name
        findAndOpenDevice()
    }

    private func findAndOpenDevice() {
        // Вызов только из main; защита от параллельных поисков и скана.
        guard !isBusy, !isSearching else { return }
        let preferredName = selectedDeviceName
        let oldDevice = device
        device = nil
        runOnMain {
            self.isSearching = true
            self.scannerReady = false
            self.scannerTitle = L10n.t("Searching for scanner…")
            self.statusText = L10n.t("Searching for scanner…")
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                try self.session.initialize()
                // ВАЖНО: старый handle закрываем ДО listDevices. Ряд бэкендов
                // (genesys и другие) при каждом поиске удаляет исчезнувшие
                // устройства из общего списка, не проверяя открытые handle.
                oldDevice?.close()
                let devices = try self.session.listDevices()
                // Список для пикера — сразу после поиска: даже если открытие
                // выбранного устройства упадёт, пользователь сможет выбрать
                // другое.
                runOnMain { self.devices = devices }
                let info = devices.first(where: { $0.name == preferredName }) ?? devices.first
                guard let info else {
                    self.setScannerUnavailable()
                    return
                }
                let device = try self.session.openDevice(info)
                do {
                    let options = try device.readScanOptions()
                    self.applyDevice(device, info: info, options: options, allDevices: devices)
                } catch {
                    device.close()
                    throw error
                }
            } catch {
                self.presentError(error)
            }
        }
    }

    private func applyDevice(_ device: SaneDevice, info: SaneDeviceInfo, options: DeviceScanOptions, allDevices: [SaneDeviceInfo]) {
        runOnMain {
            let isSwitch = self.selectedDeviceName != info.name
            self.device = device
            self.devices = allDevices
            self.selectedDeviceName = info.name
            if isSwitch {
                // Новое устройство — старые превью и выделение не имеют смысла.
                self.previewImage = nil
                self.dragRect = nil
                self.setSelection(nil)
            }

            let availableResolutions = options.resolutions
            self.resolutions = availableResolutions
            if !availableResolutions.contains(self.resolution) {
                self.resolution = availableResolutions.contains(300)
                    ? 300
                    : (availableResolutions.first ?? 300)
            }

            let availableModes = options.modeNames.compactMap { SaneOldScanMode.fromBackendName($0) }
            var seen = Set<SaneOldScanMode>()
            let uniqueModes = availableModes.filter { seen.insert($0).inserted }
            self.modes = uniqueModes.isEmpty ? [.color] : uniqueModes
            if !self.modes.contains(self.mode), let first = self.modes.first {
                self.mode = first
            }

            // Попиксельный профиль полосы патчит только genesys-бэкенд для
            // LiDE 100 — на других сканерах тумблер не показываем.
            self.isStripProfileSupported = info.model.lowercased().contains("lide 100")

            self.isSearching = false
            self.scannerReady = true
            self.scannerTitle = "\(info.displayName) — \(L10n.t("Ready to scan"))"
            self.statusText = L10n.t("Scanner found")
            self.maxScanWidthMM = options.maxWidthMM
            self.maxScanHeightMM = options.maxHeightMM
        }
    }

    private func setScannerUnavailable() {
        runOnMain {
            self.isSearching = false
            self.scannerReady = false
            self.devices = []
            self.scannerTitle = L10n.t("Scanner not found")
            self.statusText = L10n.t("Connect a scanner via USB and press Refresh")
        }
    }

    private func presentError(_ error: Error) {
        runOnMain {
            self.isSearching = false
            self.isBusy = false
            self.scannerReady = false
            self.scannerTitle = L10n.t("Scanner unavailable")
            self.statusText = L10n.t("Error")
            self.errorBox = ErrorBox(text: error.localizedDescription)
        }
    }

    // MARK: - Сканирование

    func preview() {
        guard scannerReady, !isBusy, !isSearching else { return }
        startJob(preview: true, crop: nil)
    }

    /// Скан всего листа.
    func scan() {
        guard scannerReady, !isBusy, !isSearching else { return }
        startJob(preview: false, crop: nil)
    }

    /// Скан области, выделенной на превью.
    func scanArea() {
        guard scannerReady, !isBusy, !isSearching else { return }
        guard let selection = selectionRect, let crop = cropMM(from: selection) else { return }
        startJob(preview: false, crop: crop)
    }

    /// Оценка размера кадра по максимальной области сканера.
    private func estimatedScanBytes(dpi: Int, mode: SaneOldScanMode) -> Int {
        let widthInches = maxScanWidthMM / 25.4
        let heightInches = maxScanHeightMM / 25.4
        let widthPixels = Int((widthInches * Double(dpi)).rounded())
        let heightPixels = Int((heightInches * Double(dpi)).rounded())
        let bytesPerPixel = mode == .color ? 3 : 1
        return widthPixels * heightPixels * bytesPerPixel
    }

    private func startJob(preview: Bool, crop explicitCrop: CropRectMM?) {
        guard let device else { return }
        let resolutionValue = preview ? (resolutions.min() ?? resolution) : resolution
        let modeValue = mode
        let formatValue = format
        let saveFolderValue = saveFolder
        // Превью — всегда полный лист, независимо от выделения.
        let cropValue = preview ? nil : explicitCrop
        // Лимит памяти считается по фактической области: малые области
        // позволяют высокое разрешение.
        let areaFraction: Double
        if let crop = cropValue {
            let fullArea = maxScanWidthMM * maxScanHeightMM
            areaFraction = max((crop.x1 - crop.x0) * (crop.y1 - crop.y0) / fullArea, 0.001)
        } else {
            areaFraction = 1.0
        }
        let bytesEstimate = Int(Double(estimatedScanBytes(dpi: resolutionValue, mode: modeValue)) * areaFraction)
        guard bytesEstimate <= Self.maxScanBytes else {
            errorBox = ErrorBox(text: L10n.t("Resolution %d dpi would require more than 1 GB of memory per frame. Choose a lower resolution or a smaller area.")
                .replacingOccurrences(of: "%d", with: String(resolutionValue)))
            return
        }
        isBusy = true
        isScanning = true
        progress = 0
        statusText = cropValue != nil ? L10n.t("Scanning area…") : (preview ? L10n.t("Preview…") : L10n.t("Scanning…"))
        cancelFlag.reset()
        let previewFlag = preview
        let awbEnabled = autoWhiteBalance
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                var result = try device.scan(
                    resolution: resolutionValue,
                    mode: modeValue,
                    preview: previewFlag,
                    crop: cropValue,
                    onProgress: { [weak self] value in self?.updateProgress(value) },
                    isCancelled: { [weak self] in self?.cancelFlag.isSet ?? false })
                if awbEnabled, modeValue == .color {
                    result = Self.applyWhiteBalance(result)
                }
                self.handleScanResult(
                    result,
                    preview: previewFlag,
                    format: formatValue,
                    saveFolder: saveFolderValue)
            } catch {
                self.handleJobError(error)
            }
        }
    }

    /// Автобаланс белого выполняется в фоновом потоке до возврата в UI.
    private static func applyWhiteBalance(_ result: ScanResult) -> ScanResult {
        if let balanced = AutoWhiteBalance.apply(to: result.image) {
            return ScanResult(image: balanced, dpi: result.dpi)
        }
        return result
    }

    func cancelScan() {
        guard isBusy, isScanning else { return }
        cancelFlag.set()
        statusText = L10n.t("Cancellation…")
        // Асинхронно: sane_cancel у genesys делает USB-работу (остановка
        // мотора, парковка) — main блокировать нельзя.
        device?.requestCancelFromMain()
    }

    private func updateProgress(_ value: Double) {
        runOnMain {
            self.progress = value
        }
    }

    private func handleScanResult(_ result: ScanResult,
                                  preview: Bool,
                                  format: ImageFormat,
                                  saveFolder: URL) {
        let scanImage = NSImage(
            cgImage: result.image,
            size: NSSize(width: result.image.width, height: result.image.height))

        if preview {
            runOnMain {
                self.isBusy = false
                self.isScanning = false
                self.progress = 1
                self.previewImage = scanImage
                self.statusText = L10n.t("Preview ready")
            }
            return
        }

        if format == .pdf {
            runOnMain {
                self.isBusy = false
                self.isScanning = false
                self.progress = 1
                self.previewImage = scanImage
                self.pdfPages.append(PdfBuilder.Page(image: result.image, dpi: result.dpi))
                self.pendingPdfPages = self.pdfPages.count
                self.statusText = String(
                    format: L10n.t("Page %d scanned — scan the next one or save the PDF"),
                    self.pdfPages.count)
            }
            return
        }

        // PNG/JPEG: кодирование может занимать десятки секунд на высоких dpi —
        // делаем его в фоне, чтобы не блокировать окно.
        do {
            let url = try saveImage(result.image, format: format, dpi: result.dpi, folder: saveFolder)
            runOnMain {
                self.isBusy = false
                self.isScanning = false
                self.progress = 1
                self.previewImage = scanImage
                self.lastSavedURL = url
                self.statusText = String(format: L10n.t("Done: %@"), url.lastPathComponent)
            }
        } catch {
            runOnMain {
                self.isBusy = false
                self.isScanning = false
                self.progress = 1
                self.previewImage = scanImage
                self.statusText = L10n.t("Error")
                self.errorBox = ErrorBox(text: error.localizedDescription)
            }
        }
    }

    private func handleJobError(_ error: Error) {
        // cancelFlag читаем из фонового потока (AtomicFlag): отмена на этапе
        // sane_start может дойти до нас как ошибка ввода-вывода.
        let cancelRequested = cancelFlag.isSet
        runOnMain {
            self.isBusy = false
            self.isScanning = false
            if cancelRequested {
                self.progress = 0
                self.statusText = L10n.t("Scan cancelled")
            } else {
                self.statusText = L10n.t("Error")
                self.errorBox = ErrorBox(text: error.localizedDescription)
            }
        }
    }

    /// Вызывается из фонового потока (см. handleScanResult).
    /// Все входные данные захвачены на main, `dpi` — фактическое
    /// разрешение от бэкенда.
    private func saveImage(_ image: CGImage, format: ImageFormat, dpi: Int, folder: URL) throws -> URL {
        let targetFolder = ensureSaveFolder(folder)
        let url = targetFolder.appendingPathComponent("Scan_\(Self.timestamp()).\(format.fileExtension)")
        try ImageEncoder.write(image, format: format, dpi: dpi, to: url)
        return url
    }

    private func ensureSaveFolder(_ folder: URL) -> URL {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: folder.path) {
            try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder
    }

    static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    // MARK: - PDF

    func savePdf() {
        guard !pdfPages.isEmpty, !isBusy, !isSearching else { return }
        let pages = pdfPages
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Scan_\(Self.timestamp()).pdf"
        panel.directoryURL = saveFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Занятость на время записи: запрещает и новый скан (страница не
        // «выпадет» из сохраняемого набора), и повторный savePdf.
        isBusy = true
        statusText = L10n.t("Saving PDF…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try PdfBuilder.write(pages: pages, to: url)
                self?.runOnMain {
                    self?.isBusy = false
                    self?.statusText = String(format: L10n.t("PDF saved: %@"), url.lastPathComponent)
                    self?.pdfPages.removeAll()
                    self?.pendingPdfPages = 0
                    self?.lastSavedURL = url
                }
            } catch {
                self?.runOnMain {
                    self?.isBusy = false
                    self?.statusText = L10n.t("Error")
                    self?.errorBox = ErrorBox(text: error.localizedDescription)
                }
            }
        }
    }

    func clearPdfPages() {
        guard !isBusy else { return }
        pdfPages.removeAll()
        pendingPdfPages = 0
        statusText = L10n.t("Pending PDF pages discarded")
    }

    // MARK: - Прочее

    func chooseFolder() {
        guard !isBusy, !isSearching else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = saveFolder
        if panel.runModal() == .OK, let url = panel.url {
            saveFolder = url
        }
    }

    func revealLastSaved() {
        guard let url = lastSavedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func prepareForTermination() {
        if isBusy || isSearching {
            // sane_exit во время сканирования или поиска небезопасен
            // (фоновой поток ещё работает с бэкендом) — отменяем синхронно
            // (при выходе async-запрос мог бы не выполниться) и оставляем
            // остальное процессу: ОС освободит USB-устройство.
            cancelFlag.set()
            device?.terminateCancel()
            return
        }
        if let device {
            device.close()
            self.device = nil
        }
        session.shutdown()
    }

    // MARK: - Утилиты

    private func runOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}
