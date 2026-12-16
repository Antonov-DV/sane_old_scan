import Foundation

/// Локализация. Английский — базовый язык: ключ `t()` совпадает с
/// английским текстом (удобно читать в коде и ничего не теряется при
/// отсутствии перевода). Русский берётся из таблицы ниже. Язык выбирается
/// один раз по системным настройкам (первый из предпочитаемых).
enum L10n {
    static let language: String = {
        let preferred = Locale.preferredLanguages.first ?? "en"
        return preferred.lowercased().hasPrefix("ru") ? "ru" : "en"
    }()

    /// Перевод строки; для английского интерфейса возвращается сам ключ.
    static func t(_ key: String) -> String {
        guard language == "ru" else { return key }
        return ru[key] ?? key
    }

    private static let ru: [String: String] = [
        // MARK: Режимы сканирования
        "Color": "Цветной",
        "Grayscale": "Оттенки серого",
        "Black & white": "Чёрно-белый",

        // MARK: Ошибки (SaneError)
        "SANE is not initialized": "SANE не инициализирован",
        "Scanning device is not open": "Устройство сканирования не открыто",
        "Scanner is busy (possibly used by another application). Wait a few seconds and try again.":
            "Сканер занят (возможно, используется другим приложением). Подождите несколько секунд и повторите.",
        "I/O error while talking to the scanner (%@). Check the USB connection and try again.":
            "Ошибка ввода-вывода при обращении к сканеру (%@). Проверьте USB-подключение и повторите.",
        "Access to the scanner is denied by macOS. Allow USB access in the dialog that appears.":
            "Доступ к сканеру запрещён macOS. Разрешите доступ к USB-устройству в появляющемся диалоге.",
        "Scan cancelled": "Сканирование отменено",
        "Backend returned an unsupported frame format (%d)": "Бэкенд вернул неподдерживаемый формат кадра (%d)",
        "Unexpected scan bit depth: %d bits (expected 8 bits, or 1 bit for black & white)":
            "Неожиданная разрядность сканирования: %d бит (ожидались 8 бит или 1 бит для чёрно-белого режима)",
        "Scanner option \"%@\" not found": "Опция сканера «%@» не найдена",
        "Failed to assemble image from scanner data": "Не удалось собрать изображение из данных сканера",
        "Resolution too high: the frame would need ~%.1f GB of memory. Choose a lower resolution or a smaller area.":
            "Разрешение слишком высокое: кадр потребует ~%.1f ГБ памяти. Уменьшите разрешение или выберите меньшую область.",
        "Failed to write file: %@": "Не удалось записать файл: %@",
        "No scanned pages to save the PDF": "Нет отсканированных страниц для сохранения PDF",

        // MARK: Операции SANE (в сообщениях об ошибках)
        "SANE initialization": "Инициализация SANE",
        "Device discovery": "Поиск устройств",
        "Opening device %@": "Открытие устройства %@",
        "Starting the scan": "Запуск сканирования",
        "Getting parameters": "Получение параметров",
        "Reading data": "Чтение данных",
        "Setting option #%d": "Установка опции #%d",

        // MARK: Статусы (ScanViewModel)
        "Searching for scanner…": "Поиск сканера…",
        "Scanner found": "Сканер найден",
        "Scanner not found": "Сканер не найден",
        "Connect a scanner via USB and press Refresh": "Подключите сканер по USB и нажмите «Обновить»",
        "Scanner unavailable": "Сканер недоступен",
        "Error": "Ошибка",
        "Ready to scan": "готов к работе",
        "Preview…": "Предпросмотр…",
        "Scanning…": "Сканирование…",
        "Scanning area…": "Сканирование области…",
        "Scan area": "Сканировать область",
        "Cancellation…": "Отмена…",
        "Preview ready": "Предпросмотр готов",
        "Page %d scanned — scan the next one or save the PDF":
            "Страница %d отсканирована — добавьте следующую или сохраните PDF",
        "Done: %@": "Готово: %@",
        "Saving PDF…": "Сохранение PDF…",
        "PDF saved: %@": "PDF сохранён: %@",
        "Pending PDF pages discarded": "Накопленные страницы PDF сброшены",
        "Area: %d×%d mm": "Область: %d×%d мм",
        "Resolution %d dpi would require more than 1 GB of memory per frame. Choose a lower resolution or a smaller area.":
            "Разрешение %d dpi потребует более 1 ГБ памяти на кадр. Уменьшите разрешение или выберите меньшую область.",

        // MARK: Интерфейс (ContentView)
        "Progress": "Прогресс",
        "Scanner": "Сканер",
        "Device": "Устройство",
        "Refresh": "Обновить",
        "Settings": "Настройки",
        "Resolution": "Разрешение",
        "Mode": "Режим",
        "Format": "Формат",
        "Folder": "Папка",
        "Choose…": "Выбрать…",
        "Corrections": "Коррекции",
        "Auto white balance": "Автобаланс белого",
        "Aged strip profile": "Профиль состаренной полосы",
        "White balance makes paper neutral; the strip profile removes residual color bands (a Canon LiDE 100 quirk).":
            "Баланс делает бумагу нейтрально-белой; профиль убирает остаточные цветные полосы (особенность Canon LiDE 100).",
        "White balance makes paper neutral on scans with a color tint.":
            "Баланс делает бумагу нейтрально-белой на сканах с цветным фоном.",
        "Scanning": "Сканирование",
        "Preview": "Предпросмотр",
        "Scan": "Сканировать",
        "Cancel": "Отмена",
        "Multi-page PDF": "Многостраничный PDF",
        "Scanned pages: %d": "Отсканировано страниц: %d",
        "Save PDF": "Сохранить PDF",
        "Discard": "Сбросить",
        "Reset area": "Сбросить область",
        "Show in Finder": "Показать в Finder",
        "Put a document on the glass and press Preview.\nTo scan just a fragment, select it with the mouse and press Scan Area.":
            "Положите документ на стекло и нажмите «Предпросмотр».\nЧтобы отсканировать фрагмент — выделите его мышью и нажмите «Сканировать область».",
    ]
}
