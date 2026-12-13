import Foundation

enum L {

    enum Lang: String, CaseIterable {
        case system, ru, en, zh

        var displayName: String {
            switch self {
            case .system: return L.s("По системе", "System", "跟随系统")
            case .ru:     return "Русский"
            case .en:     return "English"
            case .zh:     return "中文"
            }
        }
    }

    private static let prefKey = "userLanguage"
    // Mutated only from main thread (menu actions, language switcher).
    nonisolated(unsafe) private static var cachedLang: String?

    static var userPreference: Lang {
        get {
            let raw = UserDefaults.standard.string(forKey: prefKey) ?? "system"
            return Lang(rawValue: raw) ?? .system
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: prefKey)
            cachedLang = nil
        }
    }

    private static var systemLang: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    private static var currentLang: String {
        if let c = cachedLang { return c }
        let pref = userPreference
        let lang: String
        switch pref {
        case .system: lang = systemLang
        case .ru:     lang = "ru"
        case .en:     lang = "en"
        case .zh:     lang = "zh"
        }
        cachedLang = lang
        return lang
    }

    static var isRU: Bool { currentLang == "ru" }
    static var isZH: Bool { currentLang == "zh" || currentLang.hasPrefix("zh") }

    /// Three-way string with optional Chinese. Falls back to English if Chinese missing.
    static func s(_ ru: String, _ en: String, _ zh: String? = nil) -> String {
        if isZH, let zh = zh { return zh }
        if isRU { return ru }
        return en
    }

    static func timeAgo(_ seconds: Int) -> String {
        if isZH {
            if seconds < 60    { return "刚刚" }
            if seconds < 3600  { return "\(seconds / 60) 分钟前" }
            if seconds < 86400 { return "\(seconds / 3600) 小时前" }
            return "\(seconds / 86400) 天前"
        }
        if isRU {
            if seconds < 60    { return "только что" }
            if seconds < 3600  { return "\(seconds / 60) мин назад" }
            if seconds < 86400 { return "\(seconds / 3600) ч назад" }
            return "\(seconds / 86400) дн назад"
        }
        if seconds < 60    { return "just now" }
        if seconds < 3600  { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86400)d ago"
    }

    static func layoutsCount(_ n: Int) -> String {
        if isZH { return "\(n) 个布局" }
        if isRU {
            let mod10 = n % 10, mod100 = n % 100
            let word: String
            if mod10 == 1 && mod100 != 11 { word = "расположение" }
            else if (2...4).contains(mod10) && !(12...14).contains(mod100) { word = "расположения" }
            else { word = "расположений" }
            return "\(n) \(word)"
        }
        return n == 1 ? "1 layout" : "\(n) layouts"
    }

    static func displaysCount(_ n: Int) -> String {
        if isZH { return "\(n) 个显示器" }
        if isRU {
            let mod10 = n % 10, mod100 = n % 100
            let word: String
            if mod10 == 1 && mod100 != 11 { word = "дисплей" }
            else if (2...4).contains(mod10) && !(12...14).contains(mod100) { word = "дисплея" }
            else { word = "дисплеев" }
            return "\(n) \(word)"
        }
        return n == 1 ? "1 display" : "\(n) displays"
    }
}

extension LayoutOperationReport {
    var summary: String {
        let result: String
        switch outcome {
        case .saved(let windows, _, _):
            result = L.s("Сохранено окон: \(windows)", "Windows saved: \(windows)", "已保存 \(windows) 个窗口")
        case .restored(let counts):
            if counts.ambiguous > 0 && counts.ambiguous == counts.saved {
                return L.s("Не удалось различить окна", "Couldn’t tell the windows apart", "无法区分所选窗口")
            }
            result = L.s("При проверке на месте: \(counts.confirmedAtTarget) из \(counts.saved)",
                         "Last check: \(counts.confirmedAtTarget) of \(counts.saved) in place",
                         "上次检查：\(counts.confirmedAtTarget) / \(counts.saved) 已就位")
        case .blocked(let reason):
            switch reason {
            case .accessibilityDenied:
                result = L.s("Нет доступа к окнам", "No access to windows", "无法访问窗口")
            case .noDisplays:
                result = L.s("Дисплеи не найдены", "No displays found", "未找到显示器")
            case .noWindows:
                result = action == .save
                    ? L.s("Нет окон для сохранения", "No windows to save", "没有可保存的窗口")
                    : L.s("В расположении нет окон", "No windows in the layout", "布局中没有窗口")
            case .storage:
                result = L.s("Файл расположений недоступен", "Layouts file unavailable", "布局文件不可用")
            case .profileUnavailable:
                result = L.s("Нет подходящего расположения", "No matching layout", "没有匹配的布局")
            case .stageManager:
                result = L.s("Пауза: включён Stage Manager", "Paused: Stage Manager is on", "已暂停：台前调度已开启")
            }
        }
        return action == .autoRestore ? L.s("Авто · \(result)", "Auto · \(result)", "自动 · \(result)") : result
    }

    var details: [String] {
        switch outcome {
        case .saved(_, let applications, let skipped):
            var lines = [L.s("Приложений в расположении: \(applications)",
                             "Apps in the layout: \(applications)", "布局中的应用：\(applications)")]
            if skipped > 0 {
                lines.append(L.s("Пропущено из найденных окон: \(skipped)",
                                 "Windows found but skipped: \(skipped)", "已找到但跳过的窗口：\(skipped)"))
            }
            return lines
        case .restored(let counts):
            var lines: [String] = []
            if counts.alreadyAtTarget > 0 {
                lines.append(L.s("Уже были на месте: \(counts.alreadyAtTarget)",
                                 "Already in place: \(counts.alreadyAtTarget)", "原本已就位：\(counts.alreadyAtTarget)"))
            }
            if counts.offTarget > 0 {
                lines.append(L.s("Не на месте при проверке: \(counts.offTarget)",
                                 "Not in place when checked: \(counts.offTarget)", "检查时未就位：\(counts.offTarget)"))
            }
            if counts.unverified > 0 {
                lines.append(L.s("Не удалось проверить позицию: \(counts.unverified)",
                                 "Position could not be verified: \(counts.unverified)", "无法确认位置：\(counts.unverified)"))
            }
            if counts.placementUnresolved > 0 {
                lines.append(L.s("Не удалось определить нужный дисплей: \(counts.placementUnresolved)",
                                 "Target display could not be identified: \(counts.placementUnresolved)",
                                 "无法识别目标显示器：\(counts.placementUnresolved)"))
                lines.append(L.s("Проверь подключение дисплеев. Если расположение старое, сохрани его заново.",
                                 "Check the connected displays. If the layout is old, save it again.",
                                 "请检查已连接的显示器。如果布局较旧，请重新保存。"))
            }
            if counts.ambiguous > 0 {
                lines.append(L.s("Пропущено окон: \(counts.ambiguous). Проверь, открыты ли те же окна, что и при сохранении.",
                                 "Couldn’t distinguish the selected windows. Skipped \(counts.ambiguous). Check which windows are open.",
                                 "无法区分所选窗口，已跳过 \(counts.ambiguous) 个。请检查打开的窗口。"))
            }
            if counts.unmatched > 0 {
                lines.append(L.s("Не найдено подходящих открытых окон: \(counts.unmatched)",
                                 "No matching open window: \(counts.unmatched)", "未找到匹配的打开窗口：\(counts.unmatched)"))
            }
            if counts.confirmedAtTarget + counts.offTarget + counts.unverified > 0 {
                lines.append(L.s("Результат учитывает положение и размер окон после повторной проверки.",
                                 "The result uses a follow-up check of window positions and sizes.", "结果依据对窗口位置和大小的再次检查。"))
            }
            return lines
        case .blocked(let reason):
            switch reason {
            case .accessibilityDenied:
                return [L.s("Проверь Универсальный доступ для запущенной копии WindowLayout.",
                            "Check Accessibility for the running copy of WindowLayout.", "请检查当前运行的 WindowLayout 副本的辅助功能权限。")]
            case .noDisplays:
                return [L.s("Дождись, пока macOS распознает дисплеи, и повтори.",
                            "Wait for macOS to recognize the displays, then try again.", "请等待 macOS 识别显示器后重试。")]
            case .noWindows:
                return action == .save
                    ? [L.s("Открой обычные окна и проверь список исключённых приложений.",
                           "Open regular windows and check the excluded apps list.", "请打开普通窗口并检查排除的应用列表。")]
                    : [L.s("Сохрани новое расположение с открытыми окнами.",
                           "Save a new layout with open windows.", "请使用打开的窗口保存新布局。")]
            case .storage:
                return [L.s("Проверь файл расположений и свободное место.",
                            "Check the layouts file and available disk space.", "请检查布局文件和可用磁盘空间。")]
            case .profileUnavailable:
                return [L.s("Сохрани расположение для подключённых дисплеев.",
                            "Save a layout for the connected displays.", "请为已连接的显示器保存布局。")]
            case .stageManager:
                return [L.s("Ручное восстановление доступно из меню.",
                            "Manual restore is available from the menu.", "可以从菜单手动还原。")]
            }
        }
    }
}

extension L {
    static func automaticReportsConsent(destinationHost: String) -> String {
        s("На \(destinationHost) будут отправляться версия и сборка WindowLayout, версия macOS, тип и количество ошибок. Каждый пакет содержит случайный код для повторной доставки. Заголовки окон, сведения о приложениях, пути к файлам и журналы не отправляются. При отсутствии сети отчёты могут быть отправлены позже. Выключить отправку можно здесь в любое время.",
          "WindowLayout version and build, macOS version, error category and occurrence count will be sent to \(destinationHost). Each batch includes a random code for retry delivery. Window titles, app details, file paths and logs are not sent. Reports may be sent later if the network is unavailable. You can turn sending off here at any time.",
          "将向 \(destinationHost) 发送 WindowLayout 版本和构建号、macOS 版本、错误类别及发生次数。每批报告包含用于重试投递的随机代码。不会发送窗口标题、应用详情、文件路径或日志。网络不可用时，报告可能稍后发送。您可以随时在此关闭发送。")
    }

    /// Builds a reviewable GitHub form from bundle/OS metadata and operation totals.
    /// No profile, window, application list, error description, or log input is used.
    static func issueReportURL(version: String, build: String, macOS: OperatingSystemVersion,
                               displayCount: Int, trusted: Bool, report: LayoutOperationReport?) -> URL? {
        func metadata(_ value: String, pattern: String) -> String {
            guard let range = value.range(of: pattern, options: .regularExpression),
                  range == value.startIndex..<value.endIndex else { return "unknown" }
            return value
        }
        let safeVersion = metadata(version, pattern: "^[0-9]{1,6}(\\.[0-9]{1,6}){1,3}([-+][A-Za-z0-9.+-]{1,32})?$")
        let safeBuild = metadata(build, pattern: "^[0-9]{1,12}$")
        let body = """
        **\(s("Что произошло?", "What happened?", "发生了什么？"))**


        **\(s("Что должно было произойти?", "What did you expect to happen?", "您期望发生什么？"))**


        **\(s("Шаги для повторения", "Steps to reproduce", "复现步骤"))**
        1.
        2.
        3.

        **\(s("Краткая диагностика", "Brief diagnostics", "简要诊断信息"))**
        - WindowLayout: \(safeVersion) (build \(safeBuild))
        - macOS: \(max(0, macOS.majorVersion)).\(max(0, macOS.minorVersion)).\(max(0, macOS.patchVersion))
        - Displays: \(max(0, displayCount))
        - Accessibility: \(trusted ? "allowed" : "not_confirmed")
        - Last operation: \(report?.issueReportValues ?? "none")

        \(s("Проверь текст перед публикацией: сообщение на GitHub будет публичным.",
             "Review before posting: the GitHub issue will be public.", "发布前请检查内容：GitHub 问题将公开显示。"))
        """
        var components = URLComponents()
        components.scheme = "https"
        components.host = "github.com"
        components.path = "/sylpht/WindowLayout/issues/new"
        components.queryItems = [
            URLQueryItem(name: "template", value: "bug_report.md"),
            URLQueryItem(name: "title", value: "WindowLayout: " + s("сообщение об ошибке", "bug report", "问题报告")),
            URLQueryItem(name: "body", value: body)
        ]
        // GitHub decodes query parameters as form data, where an unescaped + is a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    /// Preview the exact sanitized query values that the browser will send.
    static func issueReportPreview(url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https", components.host == "github.com",
              components.path == "/sylpht/WindowLayout/issues/new",
              let values = components.queryItems,
              let title = values.first(where: { $0.name == "title" })?.value,
              let body = values.first(where: { $0.name == "body" })?.value else { return nil }
        return title + "\n\n" + body
    }

    static func accessibilityStatus(trusted: Bool) -> String {
        trusted
            ? s("Универсальный доступ: разрешён", "Accessibility: allowed", "辅助功能权限：已授权")
            : s("Универсальный доступ: не подтверждён", "Accessibility: not confirmed", "辅助功能权限：未确认")
    }

    static func diagnosticsText(version: String, build: String, macOS: String, displayCount: Int,
                                trusted: Bool, report: LayoutOperationReport?) -> String {
        var lines = [s("WindowLayout \(version), сборка \(build)",
                       "WindowLayout \(version), build \(build)", "WindowLayout \(version)，构建 \(build)"),
                     "macOS \(macOS)", accessibilityStatus(trusted: trusted),
                     s("Дисплеев: \(displayCount)", "Displays: \(displayCount)", "显示器：\(displayCount)")]
        if let report {
            lines += ["", s("Последняя операция:", "Last operation:", "上次操作："), report.summary] + report.details
        }
        return lines.joined(separator: "\n")
    }
}

private extension LayoutOperationReport {
    /// Fixed categories and numerical totals only; localized error descriptions
    /// can contain private paths and must not be added here.
    var issueReportValues: String {
        let operation: String
        switch action {
        case .save: operation = "save"
        case .restore: operation = "restore"
        case .autoRestore: operation = "auto_restore"
        }
        switch outcome {
        case .saved(let windows, let applications, let skipped):
            return "\(operation); saved_windows=\(windows); applications=\(applications); skipped=\(skipped)"
        case .restored(let counts):
            return "\(operation); saved=\(counts.saved); confirmed=\(counts.confirmedAtTarget); already=\(counts.alreadyAtTarget); off_target=\(counts.offTarget); unverified=\(counts.unverified); placement_unresolved=\(counts.placementUnresolved); unmatched=\(counts.unmatched); ambiguous=\(counts.ambiguous)"
        case .blocked(let blocker):
            let category: String
            switch blocker {
            case .accessibilityDenied: category = "accessibility_denied"
            case .noDisplays: category = "no_displays"
            case .noWindows: category = "no_windows"
            case .storage: category = "storage"
            case .profileUnavailable: category = "profile_unavailable"
            case .stageManager: category = "stage_manager"
            }
            return "\(operation); blocked=\(category)"
        }
    }
}
