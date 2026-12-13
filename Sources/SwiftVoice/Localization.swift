import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case english = "en"
    case russian = "ru"
    case ukrainian = "uk"

    var id: String { rawValue }

    func displayName(in current: AppLanguage = .system) -> String {
        switch self {
        case .system:
            switch current.resolvedCode {
            case "ru": return "Системный по умолчанию"
            case "uk": return "Системна за замовчуванням"
            default: return "System Default"
            }
        case .english: return "English"
        case .russian: return "Русский"
        case .ukrainian: return "Українська"
        }
    }

    var resolvedCode: String {
        if self != .system {
            return rawValue
        }
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
        if preferred.hasPrefix("ru") {
            return "ru"
        } else if preferred.hasPrefix("uk") {
            return "uk"
        } else {
            return "en"
        }
    }
}

final class LocalizationManager: ObservableObject, @unchecked Sendable {
    static let shared = LocalizationManager()

    @Published private(set) var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "appLanguage")
        }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: "appLanguage") ?? "system"
        self.language = AppLanguage(rawValue: saved) ?? .system
    }

    @MainActor
    func setLanguage(_ newLanguage: AppLanguage) {
        guard language != newLanguage else { return }
        language = newLanguage
    }

    var currentCode: String {
        language.resolvedCode
    }

    nonisolated func string(_ key: String) -> String {
        guard let dict = translations[key] else { return key }
        return dict[currentCode] ?? dict["en"] ?? key
    }

    private let translations: [String: [String: String]] = [
        // Settings Window
        "app_settings_title": [
            "en": "SwiftVoice Settings",
            "ru": "Настройки SwiftVoice",
            "uk": "Налаштування SwiftVoice"
        ],
        "tab_general": [
            "en": "General",
            "ru": "Основные",
            "uk": "Основні"
        ],
        "tab_dictionary": [
            "en": "Dictionary",
            "ru": "Словарь",
            "uk": "Словник"
        ],
        "tab_recognition": [
            "en": "Recognition",
            "ru": "Распознавание",
            "uk": "Розпізнавання"
        ],
        "tab_transcription": [
            "en": "Transcription",
            "ru": "Расшифровка",
            "uk": "Транскрипція"
        ],
        "tab_about": [
            "en": "About",
            "ru": "О программе",
            "uk": "Про програму"
        ],
        "lbl_version": [
            "en": "Version",
            "ru": "Версия",
            "uk": "Версія"
        ],
        "desc_about": [
            "en": "Minimal, fast, and 100% private local voice dictation for macOS powered by whisper.cpp and Metal GPU acceleration.",
            "ru": "Минимальное, быстрое и 100% локальное приложение для голосовой диктовки на macOS на базе whisper.cpp с ускорением Metal.",
            "uk": "Мінімальний, швидкий та 100% локальний додаток для голосової диктовки на macOS на базі whisper.cpp з прискоренням Metal."
        ],
        "lbl_license": [
            "en": "Released under MIT License",
            "ru": "Распространяется по лицензии MIT",
            "uk": "Розповсюджується за ліцензією MIT"
        ],
        "menu_about": [
            "en": "About SwiftVoice",
            "ru": "О программе SwiftVoice",
            "uk": "Про програму SwiftVoice"
        ],

        // General Tab
        "sec_dictation": [
            "en": "Dictation",
            "ru": "Диктовка",
            "uk": "Диктовка"
        ],
        "lbl_language": [
            "en": "Interface Language",
            "ru": "Язык интерфейса",
            "uk": "Мова інтерфейсу"
        ],
        "lbl_push_to_talk": [
            "en": "Push-to-talk",
            "ru": "Push-to-talk",
            "uk": "Push-to-talk"
        ],
        "lbl_continuous_recording": [
            "en": "Continuous recording",
            "ru": "Длительная запись",
            "uk": "Тривалий запис"
        ],
        "lbl_system_audio_recording": [
            "en": "System audio",
            "ru": "Системный звук",
            "uk": "Системний звук"
        ],
        "lbl_recording_hotkey": [
            "en": "Press key combination…",
            "ru": "Нажми сочетание клавиш…",
            "uk": "Натисни комбінацію клавіш…"
        ],
        "btn_reset_default": [
            "en": "Reset",
            "ru": "Сбросить",
            "uk": "Скинути"
        ],
        "warn_system_conflict": [
            "en": "⚠️ This shortcut may conflict with a macOS system hotkey (e.g. Spotlight or Copy).",
            "ru": "⚠️ Этот хоткей может конфликтовать с системным сокращением macOS (например, Spotlight или Копировать).",
            "uk": "⚠️ Ця комбінація може конфліктувати із системним скороченням macOS (наприклад, Spotlight або Копіювати)."
        ],
        "warn_hotkeys_same": [
            "en": "Choose a different shortcut for each recording mode.",
            "ru": "Выбери разные сочетания для двух режимов записи.",
            "uk": "Обери різні комбінації для двох режимів запису."
        ],
        "val_push_to_talk": [
            "en": "Hold right ⌥",
            "ru": "Удерживай правый ⌥",
            "uk": "Утримуй правий ⌥"
        ],
        "lbl_processing": [
            "en": "Processing",
            "ru": "Обработка",
            "uk": "Обробка"
        ],
        "val_processing": [
            "en": "Locally on this Mac",
            "ru": "Локально на этом Mac",
            "uk": "Локально на цьому Mac"
        ],
        "lbl_launch_at_login": [
            "en": "Launch SwiftVoice at macOS login",
            "ru": "Запускать SwiftVoice при входе в macOS",
            "uk": "Запускати SwiftVoice при вході в macOS"
        ],
        "lbl_show_overlay": [
            "en": "Show Floating Dictation Overlay",
            "ru": "Показывать плавающий индикатор диктовки",
            "uk": "Показувати плаваючий індикатор диктовки"
        ],
        "lbl_autostart_status": [
            "en": "Auto-launch",
            "ru": "Автозагрузка",
            "uk": "Автозавантаження"
        ],
        "sec_microphone": [
            "en": "Microphone",
            "ru": "Микрофон",
            "uk": "Мікрофон"
        ],
        "lbl_input_device": [
            "en": "Input Device",
            "ru": "Устройство ввода",
            "uk": "Пристрій введення"
        ],

        // Dictionary Tab
        "desc_dictionary": [
            "en": "Terms are prompted to Whisper and normalized before text insertion.",
            "ru": "Термины подсказываются Whisper и нормализуются перед вставкой.",
            "uk": "Терміни підказуються Whisper та нормалізуються перед вставкою."
        ],
        "col_canonical": [
            "en": "Canonical Spelling",
            "ru": "Правильное написание",
            "uk": "Правильне написання"
        ],
        "col_aliases": [
            "en": "Comma-separated spoken variants",
            "ru": "Варианты произношения через запятую",
            "uk": "Варіанти вимови через кому"
        ],
        "ph_canonical": [
            "en": "FortiGate",
            "ru": "FortiGate",
            "uk": "FortiGate"
        ],
        "ph_aliases": [
            "en": "fortigate, forti gate",
            "ru": "фортигейт, форти гейт",
            "uk": "фортігейт, форті гейт"
        ],
        "btn_add": [
            "en": "Add",
            "ru": "Добавить",
            "uk": "Додати"
        ],
        "btn_remove": [
            "en": "Remove",
            "ru": "Удалить",
            "uk": "Видалити"
        ],
        "btn_import": [
            "en": "Import…",
            "ru": "Импорт…",
            "uk": "Імпорт…"
        ],
        "btn_export": [
            "en": "Export…",
            "ru": "Экспорт…",
            "uk": "Експорт…"
        ],
        "dlg_import_title": [
            "en": "Import Dictionary",
            "ru": "Импорт словаря",
            "uk": "Імпорт словника"
        ],
        "dlg_export_title": [
            "en": "Export Dictionary",
            "ru": "Экспорт словаря",
            "uk": "Експорт словника"
        ],
        "msg_import_success": [
            "en": "Successfully imported terms into dictionary.",
            "ru": "Импорт терминов в словарь успешно завершен.",
            "uk": "Імпорт термінів у словник успішно завершено."
        ],
        "txt_terms_count": [
            "en": "terms",
            "ru": "терминов",
            "uk": "термінів"
        ],
        "txt_new_word": [
            "en": "New term",
            "ru": "Новое слово",
            "uk": "Нове слово"
        ],

        // Recognition Tab
        "sec_engine": [
            "en": "Engine",
            "ru": "Движок",
            "uk": "Двигун"
        ],
        "engine_bundled": [
            "en": "Bundled with SwiftVoice",
            "ru": "Встроен в SwiftVoice",
            "uk": "Вбудовано у SwiftVoice"
        ],
        "sec_model": [
            "en": "Model",
            "ru": "Модель",
            "uk": "Модель"
        ],
        "lbl_status_ready": [
            "en": "Ready",
            "ru": "Готова к работе",
            "uk": "Готова до роботи"
        ],
        "lbl_status_not_downloaded": [
            "en": "Not downloaded",
            "ru": "Не скачана",
            "uk": "Не завантажена"
        ],
        "btn_download_model": [
            "en": "Download Model",
            "ru": "Скачать модель",
            "uk": "Завантажити модель"
        ],
        "btn_cancel_download": [
            "en": "Cancel Download",
            "ru": "Отменить скачивание",
            "uk": "Скасувати завантаження"
        ],
        "sec_privacy": [
            "en": "Privacy",
            "ru": "Конфиденциальность",
            "uk": "Конфіденційність"
        ],
        "lbl_language_detect": [
            "en": "Language",
            "ru": "Язык",
            "uk": "Мова"
        ],
        "val_auto_detect": [
            "en": "Detected automatically",
            "ru": "Определяется автоматически",
            "uk": "Визначається автоматично"
        ],
        "desc_privacy": [
            "en": "Recording and recognition are performed locally. Network APIs are not used.",
            "ru": "Запись и распознавание выполняются локально. Сетевые API не используются.",
            "uk": "Запис та розпізнавання виконуються локально. Мережеві API не використовуються."
        ],
        "btn_choose": [
            "en": "Choose…",
            "ru": "Выбрать…",
            "uk": "Обрати…"
        ],
        "val_not_selected": [
            "en": "Not selected",
            "ru": "Не выбрано",
            "uk": "Не обрано"
        ],
        "dlg_choose_model": [
            "en": "Select Whisper model file",
            "ru": "Выбери модель Whisper",
            "uk": "Обери модель Whisper"
        ],

        // File Transcription Tab
        "file_description": [
            "en": "Transcribe an audio file locally with the selected Whisper model. The personal dictation dictionary is not applied.",
            "ru": "Расшифровка аудиофайла выполняется локально выбранной моделью Whisper. Личный словарь диктовки не применяется.",
            "uk": "Транскрипція аудіофайлу виконується локально вибраною моделлю Whisper. Особистий словник диктування не застосовується."
        ],
        "file_drop_prompt": [
            "en": "Choose or drop an audio file here",
            "ru": "Выбери или перетащи сюда аудиофайл",
            "uk": "Обери або перетягни сюди аудіофайл"
        ],
        "file_choose": [
            "en": "Choose File…",
            "ru": "Выбрать файл…",
            "uk": "Обрати файл…"
        ],
        "file_choose_title": [
            "en": "Choose Audio File",
            "ru": "Выбери аудиофайл",
            "uk": "Обери аудіофайл"
        ],
        "file_transcribe": [
            "en": "Transcribe",
            "ru": "Расшифровать",
            "uk": "Транскрибувати"
        ],
        "file_copy": [
            "en": "Copy",
            "ru": "Скопировать",
            "uk": "Скопіювати"
        ],
        "file_save": [
            "en": "Save TXT…",
            "ru": "Сохранить TXT…",
            "uk": "Зберегти TXT…"
        ],
        "file_clear": [
            "en": "Clear",
            "ru": "Очистить",
            "uk": "Очистити"
        ],
        "file_save_title": [
            "en": "Save Transcription",
            "ru": "Сохранить расшифровку",
            "uk": "Зберегти транскрипцію"
        ],
        "file_status_preparing": [
            "en": "Preparing audio…",
            "ru": "Подготавливаю аудио…",
            "uk": "Готую аудіо…"
        ],
        "file_status_transcribing": [
            "en": "Transcribing audio…",
            "ru": "Распознаю аудио…",
            "uk": "Розпізнаю аудіо…"
        ],
        "file_status_ready": [
            "en": "Transcription ready",
            "ru": "Расшифровка готова",
            "uk": "Транскрипція готова"
        ],
        "err_file_unsupported": [
            "en": "Unsupported audio format. Choose WAV, M4A, MP3, or AAC.",
            "ru": "Формат аудио не поддерживается. Выбери WAV, M4A, MP3 или AAC.",
            "uk": "Формат аудіо не підтримується. Обери WAV, M4A, MP3 або AAC."
        ],
        "err_file_conversion": [
            "en": "Could not prepare the audio file for Whisper.",
            "ru": "Не удалось подготовить аудиофайл для Whisper.",
            "uk": "Не вдалося підготувати аудіофайл для Whisper."
        ],
        "err_system_no_display": [
            "en": "No display is available for system audio capture.",
            "ru": "Не найден экран для захвата системного звука.",
            "uk": "Не знайдено екран для захоплення системного звуку."
        ],
        "err_system_recording": [
            "en": "Could not record system audio.",
            "ru": "Не удалось записать системный звук.",
            "uk": "Не вдалося записати системний звук."
        ],

        // Menu items
        "menu_checking": [
            "en": "Checking configuration…",
            "ru": "Проверяю конфигурацию…",
            "uk": "Перевіряю конфігурацію…"
        ],
        "menu_mic_detecting": [
            "en": "Microphone: detecting…",
            "ru": "Микрофон: определяю…",
            "uk": "Мікрофон: визначаю…"
        ],
        "menu_mic_prefix": [
            "en": "Microphone:",
            "ru": "Микрофон:",
            "uk": "Мікрофон:"
        ],
        "menu_mic_unknown": [
            "en": "unknown",
            "ru": "неизвестен",
            "uk": "невідомий"
        ],
        "menu_ready": [
            "en": "Ready for dictation",
            "ru": "Готов к диктовке",
            "uk": "Готовий до диктовки"
        ],
        "menu_recording": [
            "en": "Recording audio…",
            "ru": "Записываю аудио…",
            "uk": "Записую аудіо…"
        ],
        "menu_transcribing": [
            "en": "Transcribing audio…",
            "ru": "Распознаю аудио…",
            "uk": "Розпізнаю аудіо…"
        ],
        "menu_ptt_hint": [
            "en": "Push-to-talk",
            "ru": "Push-to-talk",
            "uk": "Push-to-talk"
        ],
        "menu_continuous_start": [
            "en": "Start continuous recording",
            "ru": "Начать длительную запись",
            "uk": "Почати тривалий запис"
        ],
        "menu_continuous_stop": [
            "en": "Stop and transcribe",
            "ru": "Остановить и распознать",
            "uk": "Зупинити й розпізнати"
        ],
        "menu_copy_last": [
            "en": "Copy last text",
            "ru": "Скопировать последний текст",
            "uk": "Скопіювати останній текст"
        ],
        "menu_show_live_text": [
            "en": "Show last Live Text",
            "ru": "Показать последний Live Text",
            "uk": "Показати останній Live Text"
        ],
        "menu_system_audio_start": [
            "en": "Start system audio recording",
            "ru": "Записать системный звук",
            "uk": "Записати системний звук"
        ],
        "menu_system_audio_stop": [
            "en": "Stop system audio and transcribe",
            "ru": "Остановить системный звук и распознать",
            "uk": "Зупинити системний звук і розпізнати"
        ],
        "menu_system_audio_recording": [
            "en": "Recording system audio…",
            "ru": "Записываю системный звук…",
            "uk": "Записую системний звук…"
        ],
        "live_title": [
            "en": "SwiftVoice Live Text",
            "ru": "SwiftVoice Live Text",
            "uk": "SwiftVoice Live Text"
        ],
        "live_loading": [
            "en": "Loading Whisper model…",
            "ru": "Загружаю модель Whisper…",
            "uk": "Завантажую модель Whisper…"
        ],
        "live_listening": [
            "en": "Listening to system audio…",
            "ru": "Слушаю системный звук…",
            "uk": "Слухаю системний звук…"
        ],
        "live_processing": [
            "en": "Finishing the last fragment…",
            "ru": "Обрабатываю последний фрагмент…",
            "uk": "Обробляю останній фрагмент…"
        ],
        "live_ready": [
            "en": "Ready — full text copied",
            "ru": "Готово — весь текст скопирован",
            "uk": "Готово — увесь текст скопійовано"
        ],
        "live_waiting_text": [
            "en": "Recognized text will appear here after the first fragment.",
            "ru": "Распознанный текст появится здесь после первого фрагмента.",
            "uk": "Розпізнаний текст з’явиться тут після першого фрагмента."
        ],
        "live_original": [
            "en": "Original",
            "ru": "Оригинал",
            "uk": "Оригінал"
        ],
        "live_translation_format": [
            "en": "%@ translation",
            "ru": "Перевод: %@",
            "uk": "Переклад: %@"
        ],
        "live_waiting_translation": [
            "en": "The translation will appear here.",
            "ru": "Перевод появится здесь.",
            "uk": "Переклад з’явиться тут."
        ],
        "live_decrease_font": [
            "en": "Decrease text size (Command−)",
            "ru": "Уменьшить текст (Command−)",
            "uk": "Зменшити текст (Command−)"
        ],
        "live_increase_font": [
            "en": "Increase text size (Command+)",
            "ru": "Увеличить текст (Command+)",
            "uk": "Збільшити текст (Command+)"
        ],
        "lbl_translate_live_text": [
            "en": "Translate Live Text",
            "ru": "Переводить Live Text",
            "uk": "Перекладати Live Text"
        ],
        "lbl_translation_language": [
            "en": "Translation Language",
            "ru": "Язык перевода",
            "uk": "Мова перекладу"
        ],
        "hint_translate_live_text": [
            "en": "The source language is detected automatically. Required languages may download the first time.",
            "ru": "Исходный язык определяется автоматически. При первом запуске система может загрузить языки.",
            "uk": "Початкова мова визначається автоматично. Під час першого запуску система може завантажити мови."
        ],
        "menu_settings": [
            "en": "Settings…",
            "ru": "Настройки…",
            "uk": "Налаштування…"
        ],
        "menu_select_model": [
            "en": "Select model…",
            "ru": "Выбрать модель…",
            "uk": "Обрати модель…"
        ],
        "menu_quit": [
            "en": "Quit SwiftVoice",
            "ru": "Завершить SwiftVoice",
            "uk": "Завершити SwiftVoice"
        ],

        // Status Descriptions & Errors
        "status_enabled": [
            "en": "Enabled",
            "ru": "Включён",
            "uk": "Увімкнено"
        ],
        "status_requires_approval": [
            "en": "Requires approval in Login Items",
            "ru": "Требуется разрешение в Login Items",
            "uk": "Потрібен дозвіл у Login Items"
        ],
        "status_not_found": [
            "en": "SwiftVoice must be in Applications folder",
            "ru": "SwiftVoice должен находиться в папке Applications",
            "uk": "SwiftVoice повинен знаходитися в папці Applications"
        ],
        "status_disabled": [
            "en": "Disabled",
            "ru": "Выключен",
            "uk": "Вимкнено"
        ],
        "err_rec_failed": [
            "en": "Audio device failed to start recording.",
            "ru": "Аудиоустройство не начало запись.",
            "uk": "Аудіопристрій не розпочав запис."
        ],
        "err_mic_perm": [
            "en": "Grant SwiftVoice microphone access in Privacy & Security → Microphone.",
            "ru": "Разреши SwiftVoice доступ к микрофону в Privacy & Security → Microphone.",
            "uk": "Надай SwiftVoice дозвіл на доступ до мікрофона в Privacy & Security → Microphone."
        ],
        "err_rec_short": [
            "en": "Recording shorter than 0.5s. Pause slightly between starting and stopping.",
            "ru": "Запись короче 0,5 секунды. Удерживай паузу между включением и выключением диктовки.",
            "uk": "Запис коротший за 0,5 секунди. Утримуй паузу між увімкненням та вимкненням диктовки."
        ],
        "err_missing_config": [
            "en": "The recognition model is not downloaded. Open Settings → Recognition.",
            "ru": "Модель распознавания не загружена. Открой Настройки → Распознавание.",
            "uk": "Модель розпізнавання не завантажена. Відкрий Налаштування → Розпізнавання."
        ],
        "err_transcription_failed": [
            "en": "whisper-cli failed with error:",
            "ru": "whisper-cli завершился с ошибкой:",
            "uk": "whisper-cli завершився з помилкою:"
        ],
        "err_empty_transcription": [
            "en": "Model returned no text.",
            "ru": "Модель не вернула текст.",
            "uk": "Модель не повернула текст."
        ],
        "lbl_engine": [
            "en": "Recognition engine",
            "ru": "Движок распознавания",
            "uk": "Рушій розпізнавання"
        ],
        "lbl_parakeet_model": [
            "en": "Parakeet model",
            "ru": "Модель Parakeet",
            "uk": "Модель Parakeet"
        ],
        "hint_fluid_speech_pro": [
            "en": "Fluid Speech Pro by FluidVoice Labs, CC BY 4.0: Parakeet v3 fine-tuned for higher accuracy. A fixed dictation language does not filter its output, and the dictionary is applied only as replacements after recognition.",
            "ru": "Fluid Speech Pro от FluidVoice Labs, лицензия CC BY 4.0: Parakeet v3, дообученный для большей точности. Выбранный язык диктовки не фильтрует результат, а словарь применяется только заменами после распознавания.",
            "uk": "Fluid Speech Pro від FluidVoice Labs, ліцензія CC BY 4.0: Parakeet v3, донавчений для більшої точності. Вибрана мова диктування не фільтрує результат, а словник застосовується лише замінами після розпізнавання."
        ],
        "hint_parakeet": [
            "en": "Parakeet runs on the Apple Neural Engine and stays loaded between dictations. Supports 25 European languages including Russian, Ukrainian and English.",
            "ru": "Parakeet работает на Apple Neural Engine и остаётся загруженным между диктовками. Поддерживает 25 европейских языков, включая русский, украинский и английский.",
            "uk": "Parakeet працює на Apple Neural Engine і залишається завантаженим між диктуваннями. Підтримує 25 європейських мов, зокрема українську, російську та англійську."
        ],
        "hint_whisper_still_used": [
            "en": "The Whisper model below is still used for system audio Live Text and file transcription.",
            "ru": "Модель Whisper ниже по-прежнему используется для Live Text системного звука и расшифровки файлов.",
            "uk": "Модель Whisper нижче й надалі використовується для Live Text системного звуку та розшифрування файлів."
        ],
        "sec_whisper_model": [
            "en": "Whisper model",
            "ru": "Модель Whisper",
            "uk": "Модель Whisper"
        ],
        "lbl_recognition_language": [
            "en": "Dictation language",
            "ru": "Язык диктовки",
            "uk": "Мова диктування"
        ],
        "hint_recognition_language": [
            "en": "A fixed language prevents Russian/Ukrainian mix-ups on short phrases.",
            "ru": "Фиксированный язык убирает путаницу русского и украинского на коротких фразах.",
            "uk": "Фіксована мова прибирає плутанину української та російської на коротких фразах."
        ],
        "lbl_insertion_mode": [
            "en": "Text insertion",
            "ru": "Вставка текста",
            "uk": "Вставлення тексту"
        ],
        "val_insert_paste": [
            "en": "Paste (⌘V, clipboard restored)",
            "ru": "Вставка (⌘V, буфер восстанавливается)",
            "uk": "Вставлення (⌘V, буфер відновлюється)"
        ],
        "val_insert_type": [
            "en": "Type characters",
            "ru": "Посимвольный набор",
            "uk": "Посимвольний набір"
        ],
        "lbl_sounds": [
            "en": "Start and stop sounds",
            "ru": "Звуки начала и конца записи",
            "uk": "Звуки початку та кінця запису"
        ],
        "lbl_numbers_as_digits": [
            "en": "Write numbers as digits",
            "ru": "Числа цифрами",
            "uk": "Числа цифрами"
        ],
        "hint_numbers_as_digits": [
            "en": "Russian and Ukrainian numbers spoken as words become digits: «двадцать пять тысяч» → 25000. Ordinals too: «две тысячи двадцать шестой» → 2026-й, «двадцать пятое мая» → 25 мая. A lone 0–9 or «первый» stays a word unless a unit follows («пять процентов» → 5 процентов).",
            "ru": "Русские и украинские числа словами становятся цифрами: «двадцать пять тысяч» → 25000. Порядковые тоже: «две тысячи двадцать шестой» → 2026-й, «двадцать пятое мая» → 25 мая. Одиночные 0–9 и «первый» остаются словами, если после них нет единицы измерения («пять процентов» → 5 процентов).",
            "uk": "Російські та українські числа словами стають цифрами: «двадцять п'ять тисяч» → 25000. Порядкові теж: «дві тисячі двадцять шостий» → 2026-й, «двадцять п'яте травня» → 25 травня. Поодинокі 0–9 і «перший» залишаються словами, якщо після них немає одиниці виміру («п'ять відсотків» → 5 відсотків)."
        ],
        "lbl_ai_cleanup": [
            "en": "AI cleanup (Apple Intelligence)",
            "ru": "AI-очистка (Apple Intelligence)",
            "uk": "AI-очищення (Apple Intelligence)"
        ],
        "hint_ai_cleanup": [
            "en": "Removes fillers and fixes punctuation with the on-device Apple model. Russian and Ukrainian are not officially supported by Apple: if the model changes words or the language, the original text is kept. Adds about 0.5–1 s.",
            "ru": "Удаляет слова-паразиты и правит пунктуацию локальной моделью Apple. Русский и украинский Apple официально не поддерживает: если модель меняет слова или язык, остаётся исходный текст. Добавляет около 0,5–1 с.",
            "uk": "Видаляє слова-паразити та виправляє пунктуацію локальною моделлю Apple. Українську та російську Apple офіційно не підтримує: якщо модель змінює слова або мову, залишається вихідний текст. Додає близько 0,5–1 с."
        ],
        "val_ai_unavailable": [
            "en": "Apple Intelligence is unavailable:",
            "ru": "Apple Intelligence недоступен:",
            "uk": "Apple Intelligence недоступний:"
        ],
        "lbl_status_loaded": [
            "en": "Loaded and ready",
            "ru": "Загружена и готова",
            "uk": "Завантажена й готова"
        ],
        "btn_load_model": [
            "en": "Load now",
            "ru": "Загрузить сейчас",
            "uk": "Завантажити зараз"
        ],
        "lbl_echo_cancellation": [
            "en": "Echo cancellation (slow start)",
            "ru": "Эхоподавление (медленный старт)",
            "uk": "Придушення відлуння (повільний старт)"
        ],
        "hint_echo_cancellation": [
            "en": "Cuts music and video playing from the Mac speakers out of the recording, but recording starts 2–4 s after the hotkey.",
            "ru": "Убирает из записи музыку и видео из динамиков Mac, но запись начинается через 2–4 с после нажатия.",
            "uk": "Прибирає із запису музику та відео з динаміків Mac, але запис починається через 2–4 с після натискання."
        ],
        "lbl_keep_last_recording": [
            "en": "Keep last recording for diagnostics",
            "ru": "Сохранять последнюю запись для диагностики",
            "uk": "Зберігати останній запис для діагностики"
        ],
        "hint_keep_last_recording": [
            "en": "Saves the last dictation as latest.wav in ~/Library/Application Support/SwiftVoice. Off: recordings are deleted right after recognition.",
            "ru": "Сохраняет последнюю диктовку как latest.wav в ~/Library/Application Support/SwiftVoice. Выключено: записи удаляются сразу после распознавания.",
            "uk": "Зберігає останню диктовку як latest.wav у ~/Library/Application Support/SwiftVoice. Вимкнено: записи видаляються одразу після розпізнавання."
        ],
        "lbl_live_preview": [
            "en": "Show text while speaking",
            "ru": "Показывать текст во время речи",
            "uk": "Показувати текст під час мовлення"
        ],
        "hint_live_preview": [
            "en": "Parakeet only. The preview may differ slightly from the inserted text, which is recognized from the whole recording.",
            "ru": "Только для Parakeet. Предпросмотр может немного отличаться от вставленного текста: он распознаётся по всей записи.",
            "uk": "Лише для Parakeet. Попередній перегляд може трохи відрізнятися від вставленого тексту: він розпізнається з усього запису."
        ],
        "err_acc_perm": [
            "en": "Grant SwiftVoice control access in Privacy & Security → Accessibility.",
            "ru": "Разреши SwiftVoice управлять компьютером в Privacy & Security → Accessibility.",
            "uk": "Надай SwiftVoice дозвіл на керування комп'ютером в Privacy & Security → Accessibility."
        ]
    ]
}
