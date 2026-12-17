import Foundation
import CSane

/// Описание SANE-устройства.
struct SaneDeviceInfo: Identifiable, Hashable {
    let name: String    // например "genesys:libusb:002:001"
    let vendor: String
    let model: String
    let type: String

    var id: String { name }

    var displayName: String {
        let vendorModel = [vendor, model]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return vendorModel.isEmpty ? name : vendorModel
    }
}

/// Обёртка над libsane.
///
/// SANE не потокобезопасен: все вызовы выполняются последовательно
/// на приватной serial-очереди.
final class SaneSession {
    static let shared = SaneSession()

    private let queue = DispatchQueue(label: "ru.local.saneoldscan.sane")
    private var initialized = false

    private init() {}

    /// Каталог конфигов SANE. В установленном приложении приоритет у
    /// конфигов из бандла (вместе с ними едет пропатченный genesys);
    /// при разработке (swift run без бандла) — Homebrew-путь.
    static var configDir: String {
        let bundled = Bundle.main.bundlePath + "/Contents/Resources/sane.d"
        if FileManager.default.fileExists(atPath: bundled + "/dll.conf") {
            return bundled
        }
        return "/opt/homebrew/etc/sane.d"
    }

    /// Инициализация SANE. SANE_CONFIG_DIR выставляется до sane_init,
    /// чтобы dll-бэкенд нашёл каталог конфигов.
    func initialize() throws {
        try queue.sync {
            guard !initialized else { return }
            setenv("SANE_CONFIG_DIR", Self.configDir, 1)
            var version: SANE_Int = 0
            let status = sane_init(&version, nil)
            guard status == SANE_STATUS_GOOD else {
                throw SaneError.status(status, operation: L10n.t("SANE initialization"))
            }
            initialized = true
        }
    }

    /// Корректное завершение работы с SANE.
    func shutdown() {
        queue.sync {
            guard initialized else { return }
            sane_exit()
            initialized = false
        }
    }

    /// Список подключённых устройств.
    func listDevices() throws -> [SaneDeviceInfo] {
        try queue.sync {
            guard initialized else { throw SaneError.notInitialized }
            var list: UnsafeMutablePointer<UnsafePointer<SANE_Device>?>? = nil
            let status = sane_get_devices(&list, 1 /* SANE_TRUE: только локальные */)
            guard status == SANE_STATUS_GOOD else {
                throw SaneError.status(status, operation: L10n.t("Device discovery"))
            }
            var devices: [SaneDeviceInfo] = []
            var index = 0
            while let deviceRef = list?[index] {
                let device = deviceRef.pointee
                devices.append(SaneDeviceInfo(
                    name: stringFrom(device.name, fallback: "?"),
                    vendor: stringFrom(device.vendor),
                    model: stringFrom(device.model),
                    type: stringFrom(device.type)))
                index += 1
            }
            return devices
        }
    }

    /// Открытие устройства. Возвращённый SaneDevice использует ту же очередь,
    /// поэтому все его методы безопасно вызывать из любого потока.
    func openDevice(_ info: SaneDeviceInfo) throws -> SaneDevice {
        try queue.sync {
            guard initialized else { throw SaneError.notInitialized }
            var handle: UnsafeMutableRawPointer? = nil
            let status = sane_open(info.name, &handle)
            guard status == SANE_STATUS_GOOD, let openHandle = handle else {
                throw SaneError.status(status, operation: L10n.t("Opening device %@").replacingOccurrences(of: "%@", with: info.name))
            }
            return SaneDevice(info: info, handle: openHandle, queue: queue)
        }
    }

    private func stringFrom(_ pointer: UnsafePointer<CChar>?, fallback: String = "") -> String {
        guard let pointer else { return fallback }
        return String(cString: pointer)
    }
}
