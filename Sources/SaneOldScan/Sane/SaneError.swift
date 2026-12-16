import Foundation
import CSane

/// Ошибки уровня SANE/приложения. Сообщения локализуются через L10n.
enum SaneError: Error, LocalizedError {
    case notInitialized
    case noDeviceHandle
    case status(SANE_Status, operation: String)
    case cancelled
    case unsupportedFrame(SANE_Frame)
    case unexpectedDepth(Int32)
    case optionNotFound(String)
    case imageBuildFailed
    case imageTooLarge(gigabytes: Double)
    case encodeFailed(String)
    case emptyPdf

    var errorDescription: String? {
        switch self {
        case .notInitialized:
            return L10n.t("SANE is not initialized")
        case .noDeviceHandle:
            return L10n.t("Scanning device is not open")
        case .status(let status, let operation):
            switch status {
            case SANE_STATUS_DEVICE_BUSY:
                return L10n.t("Scanner is busy (possibly used by another application). Wait a few seconds and try again.")
            case SANE_STATUS_IO_ERROR:
                return L10n.t("I/O error while talking to the scanner (%@). Check the USB connection and try again.")
                    .replacingOccurrences(of: "%@", with: operation)
            case SANE_STATUS_ACCESS_DENIED:
                return L10n.t("Access to the scanner is denied by macOS. Allow USB access in the dialog that appears.")
            default:
                // sane_strstatus возвращает канонический английский текст SANE.
                return "\(operation): \(statusText(status))"
            }
        case .cancelled:
            return L10n.t("Scan cancelled")
        case .unsupportedFrame(let frame):
            return L10n.t("Backend returned an unsupported frame format (%d)")
                .replacingOccurrences(of: "%d", with: String(frame.rawValue))
        case .unexpectedDepth(let depth):
            return L10n.t("Unexpected scan bit depth: %d bits (expected 8 bits, or 1 bit for black & white)")
                .replacingOccurrences(of: "%d", with: String(depth))
        case .optionNotFound(let name):
            return L10n.t("Scanner option \"%@\" not found")
                .replacingOccurrences(of: "%@", with: name)
        case .imageBuildFailed:
            return L10n.t("Failed to assemble image from scanner data")
        case .imageTooLarge(let gigabytes):
            return L10n.t("Resolution too high: the frame would need ~%.1f GB of memory. Choose a lower resolution or a smaller area.")
                .replacingOccurrences(of: "%.1f", with: String(format: "%.1f", gigabytes))
        case .encodeFailed(let what):
            return L10n.t("Failed to write file: %@")
                .replacingOccurrences(of: "%@", with: what)
        case .emptyPdf:
            return L10n.t("No scanned pages to save the PDF")
        }
    }

    private func statusText(_ status: SANE_Status) -> String {
        guard let cString = sane_strstatus(status) else {
            return "unknown SANE error (\(status.rawValue))"
        }
        return String(cString: cString)
    }
}
