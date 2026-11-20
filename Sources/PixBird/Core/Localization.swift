import Foundation

// MARK: - Language

/// Interface languages. Stored as a user preference; switching applies immediately because every
/// view reads `L.t(...)` at render time and the owning `AppState` publishes the change.
enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case english = "en"
    case chineseSimplified = "zh-Hans"

    var id: String { rawValue }

    var locale: Locale { Locale(identifier: rawValue) }

    /// Name of the language in that language, so users can always find their own language.
    var displayName: String {
        switch self {
        case .english: return "English"
        case .chineseSimplified: return "简体中文"
        }
    }

    /// The best initial language for a fresh install: follow the system's preferred language,
    /// falling back to English.
    static var systemDefault: AppLanguage {
        let preferred = Locale.preferredLanguages.first ?? "en"
        return preferred.hasPrefix("zh") ? .chineseSimplified : .english
    }
}

// MARK: - Localized string entry

struct LocalizedEntry {
    let en: String
    let zh: String

    func value(for language: AppLanguage) -> String {
        language == .chineseSimplified ? zh : en
    }
}

// MARK: - Lookup

/// Tiny, dependency-free localization layer.
///
/// Strings live in per-screen tables (`CoreStrings`, `LibraryStrings`, `BatchStrings`,
/// `EditorStrings`) so separate files/agents can own their own translations. Lookup falls back to
/// the key itself, which makes a missing translation visible in QA screenshots instead of crashing.
enum L {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _language: AppLanguage = .english

    static var language: AppLanguage {
        lock.lock()
        defer { lock.unlock() }
        return _language
    }

    static func setLanguage(_ language: AppLanguage) {
        lock.lock()
        _language = language
        lock.unlock()
    }

    static func t(_ key: String) -> String {
        entry(key)?.value(for: language) ?? key
    }

    /// `String(format:)` with `%@`/`%d` placeholders and the active language's locale.
    static func f(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: t(key), locale: language.locale, arguments: arguments)
    }

    static var isChinese: Bool { language == .chineseSimplified }

    private static func entry(_ key: String) -> LocalizedEntry? {
        for table in tables {
            if let entry = table[key] { return entry }
        }
        return nil
    }

    /// Order matters only for duplicate keys; the completeness test rejects duplicates.
    static let tables: [[String: LocalizedEntry]] = [
        CoreStrings.table,
        LibraryStrings.table,
        BatchStrings.table,
        EditorStrings.table
    ]

    /// All defined keys (for the localization completeness test).
    static var definedKeys: Set<String> {
        Set(tables.flatMap { $0.keys })
    }
}

// MARK: - Core / app-wide strings

enum CoreStrings {
    static let table: [String: LocalizedEntry] = [
        // Menus
        "menu.openPhoto": LocalizedEntry(en: "Open Photo…", zh: "打开照片…"),
        "menu.openPhotos": LocalizedEntry(en: "Open Photos…", zh: "打开多张照片…"),
        "menu.batchProcess": LocalizedEntry(en: "Batch Process…", zh: "批量处理…"),
        "menu.batchApplyLook": LocalizedEntry(en: "Batch Apply Current Look…", zh: "用当前调色批量处理…"),
        "menu.exportPhoto": LocalizedEntry(en: "Export Photo…", zh: "导出照片…"),
        "menu.closePhoto": LocalizedEntry(en: "Close Photo", zh: "关闭照片"),
        "menu.resetAll": LocalizedEntry(en: "Reset All Adjustments", zh: "重置所有调整"),
        "menu.toggleBW": LocalizedEntry(en: "Toggle Black & White", zh: "切换黑白"),
        "menu.zoomIn": LocalizedEntry(en: "Zoom In", zh: "放大"),
        "menu.zoomOut": LocalizedEntry(en: "Zoom Out", zh: "缩小"),
        "menu.fit": LocalizedEntry(en: "Fit to Window", zh: "适应窗口"),
        "menu.photoLibrary": LocalizedEntry(en: "Photo Library", zh: "照片图库"),
        "menu.editor": LocalizedEntry(en: "Editor", zh: "编辑器"),
        "menu.batchProcessShort": LocalizedEntry(en: "Batch Process", zh: "批量处理"),

        // Panels
        "panel.open.title": LocalizedEntry(en: "Open a photo", zh: "打开照片"),
        "panel.open.prompt": LocalizedEntry(en: "Open", zh: "打开"),
        "panel.openPhotos.title": LocalizedEntry(en: "Open photos", zh: "打开照片"),
        "panel.export.title": LocalizedEntry(en: "Export photo", zh: "导出照片"),
        "panel.export.prompt": LocalizedEntry(en: "Export", zh: "导出"),
        "panel.addPhotos.title": LocalizedEntry(en: "Add photos to batch", zh: "添加照片到批量处理"),
        "panel.addPhotos.prompt": LocalizedEntry(en: "Add", zh: "添加"),
        "panel.chooseFolder.title": LocalizedEntry(en: "Choose output folder", zh: "选择输出文件夹"),
        "panel.chooseFolder.prompt": LocalizedEntry(en: "Choose", zh: "选择"),

        // Settings
        "settings.language.title": LocalizedEntry(en: "Interface Language", zh: "界面语言"),
        "settings.language.description": LocalizedEntry(
            en: "Choose the language used by the PixBird interface.",
            zh: "选择 PixBird 界面使用的语言。"
        ),
        "settings.language.note": LocalizedEntry(
            en: "Changes apply immediately.",
            zh: "切换后立即生效。"
        ),
        "settings.version": LocalizedEntry(en: "Version %@ (build %@)", zh: "版本 %@（内部版本 %@）"),

        // Shared controls
        "common.toggle": LocalizedEntry(en: "Toggle", zh: "开关"),
        "common.on": LocalizedEntry(en: "On", zh: "开"),
        "common.off": LocalizedEntry(en: "Off", zh: "关"),

        // Batch status / destination labels (BatchModel-owned)
        "batch.status.waiting": LocalizedEntry(en: "Waiting", zh: "等待中"),
        "batch.status.processing": LocalizedEntry(en: "Processing", zh: "处理中"),
        "batch.status.done": LocalizedEntry(en: "Done", zh: "已完成"),
        "batch.status.failed": LocalizedEntry(en: "Failed", zh: "失败"),
        "batch.destination.next": LocalizedEntry(en: "Next to originals · %@", zh: "原文件夹 · %@"),
        "batch.destination.nextNone": LocalizedEntry(en: "Next to originals", zh: "原文件夹"),

        // Recent-file date groups
        "group.today": LocalizedEntry(en: "Today", zh: "今天"),
        "group.yesterday": LocalizedEntry(en: "Yesterday", zh: "昨天"),
        "group.previous7": LocalizedEntry(en: "Previous 7 Days", zh: "过去 7 天"),
        "group.previous30": LocalizedEntry(en: "Previous 30 Days", zh: "过去 30 天"),

        // Presets
        "preset.neutral.name": LocalizedEntry(en: "Neutral", zh: "中性"),
        "preset.neutral.summary": LocalizedEntry(en: "No look applied", zh: "不做任何调整"),
        "preset.clean.name": LocalizedEntry(en: "Clean", zh: "干净"),
        "preset.clean.summary": LocalizedEntry(
            en: "Balanced noise control and gentle contrast",
            zh: "均衡降噪，柔和对比"
        ),
        "preset.punchy.name": LocalizedEntry(en: "Punchy", zh: "浓郁"),
        "preset.punchy.summary": LocalizedEntry(en: "Deep contrast, saturated colour", zh: "高对比、浓郁色彩"),
        "preset.portrait.name": LocalizedEntry(en: "Portrait", zh: "人像"),
        "preset.portrait.summary": LocalizedEntry(en: "Soft skin, lifted shadows", zh: "柔化肤色，提亮暗部"),
        "preset.landscape.name": LocalizedEntry(en: "Landscape", zh: "风光"),
        "preset.landscape.summary": LocalizedEntry(en: "Open shadows, crisp colour", zh: "打开暗部，色彩通透"),
        "preset.film.name": LocalizedEntry(en: "Film", zh: "胶片"),
        "preset.film.summary": LocalizedEntry(en: "Faded blacks, muted colour", zh: "褪色暗部，柔和色彩"),
        "preset.mono.name": LocalizedEntry(en: "Mono", zh: "黑白"),
        "preset.mono.summary": LocalizedEntry(en: "High-contrast black & white", zh: "高对比黑白"),

        // Core errors
        "error.fileNotFound": LocalizedEntry(en: "The file could not be found.", zh: "找不到该文件。"),
        "error.unreadable": LocalizedEntry(
            en: "PixBird could not decode this file. Try a JPEG, HEIC, TIFF, PNG or a camera RAW file.",
            zh: "PixBird 无法解码此文件。请尝试 JPEG、HEIC、TIFF、PNG 或相机 RAW 文件。"
        ),
        "error.renderFailed": LocalizedEntry(
            en: "PixBird could not render this photo for export.",
            zh: "PixBird 无法渲染这张照片用于导出。"
        ),
        "error.writeFailed": LocalizedEntry(en: "PixBird could not write the exported file.", zh: "PixBird 无法写入导出文件。"),
        "error.alertTitle": LocalizedEntry(en: "Something went wrong", zh: "出错了"),
        "error.ok": LocalizedEntry(en: "OK", zh: "好"),
        "error.missingFile": LocalizedEntry(en: "“%@” has been moved or deleted.", zh: "“%@”已被移动或删除。"),
        "export.notice": LocalizedEntry(en: "Exported %@", zh: "已导出 %@"),
        "export.defaultName": LocalizedEntry(en: "%@-PixBird.%@", zh: "%@-PixBird.%@"),

        // Batch summaries (BatchModel)
        "batch.summary.done": LocalizedEntry(en: "%d of %d exported", zh: "已导出 %d 张（共 %d 张）"),
        "batch.summary.doneOne": LocalizedEntry(en: "1 of 1 exported", zh: "已导出 1 张（共 1 张）"),
        "batch.summary.failed": LocalizedEntry(en: "%d exported · %d failed", zh: "已导出 %d 张 · 失败 %d 张"),
        "batch.summary.cancelled": LocalizedEntry(
            en: "Cancelled · %d exported, %d failed",
            zh: "已取消 · 已导出 %d 张，失败 %d 张"
        ),

        // Batch settings warnings
        "batch.warning.emptySuffix": LocalizedEntry(
            en: "No filename suffix: outputs reuse the source name and are numbered when that would overwrite a file.",
            zh: "没有文件名后缀：输出会沿用原文件名，若会覆盖文件则自动编号。"
        ),
        "batch.warning.cleanedSuffix": LocalizedEntry(
            en: "Filename suffix cleaned: “/”, “:” and control characters are not allowed in file names.",
            zh: "文件名后缀已清理：文件名中不允许“/”、“:”和控制字符。"
        ),
        "batch.warning.longSuffix": LocalizedEntry(
            en: "Filename suffix shortened to keep the file name within the macOS limit.",
            zh: "文件名后缀已截短，以符合 macOS 的文件名长度限制。"
        ),

        // Batch processor per-file errors
        "batch.error.notFound": LocalizedEntry(
            en: "“%@” could not be found. It may have been moved or deleted.",
            zh: "找不到“%@”。它可能已被移动或删除。"
        ),
        "batch.error.prepareOutput": LocalizedEntry(
            en: "Could not prepare an output file for “%@”: %@",
            zh: "无法为“%@”准备输出文件：%@"
        ),
        "batch.error.couldNotOpen": LocalizedEntry(
            en: "Could not open “%@”: %@",
            zh: "无法打开“%@”：%@"
        ),
        "batch.error.decode": LocalizedEntry(
            en: "Could not decode “%@”: PixBird could not read this file. Try a JPEG, HEIC, TIFF, PNG or a camera RAW file.",
            zh: "无法解码“%@”：PixBird 读不出这个文件。请尝试 JPEG、HEIC、TIFF、PNG 或相机 RAW 文件。"
        ),
        "batch.error.export": LocalizedEntry(
            en: "Could not export “%@” to “%@”: %@",
            zh: "无法将“%@”导出到“%@”：%@"
        ),
        "batch.error.alreadyExists": LocalizedEntry(
            en: "The output file “%@” already exists.",
            zh: "输出文件“%@”已存在。"
        ),
        "batch.error.replace": LocalizedEntry(
            en: "Could not replace “%@” in “%@”: %@",
            zh: "无法替换“%@”中的“%@”：%@"
        ),
        "batch.error.save": LocalizedEntry(
            en: "Could not save “%@” in “%@”: %@",
            zh: "无法将“%@”保存到“%@”：%@"
        ),
        "batch.error.invalidName": LocalizedEntry(
            en: "Could not build a valid %@ file name for “%@”.",
            zh: "无法为“%@”生成有效的 %@ 文件名。"
        ),
        "batch.error.folderExists": LocalizedEntry(
            en: "A folder named “%@” already exists in “%@”. Choose a different suffix or destination.",
            zh: "“%@”中已存在名为“%@”的文件夹。请更换后缀或目标位置。"
        ),
        "batch.error.noName": LocalizedEntry(
            en: "Could not find an unused output name for “%@” in “%@” after %d attempts. Choose another destination or suffix.",
            zh: "在“%@”中尝试 %d 次后仍未能为“%@”找到可用的输出名称。请更换目标位置或后缀。"
        ),
        "batch.error.destinationIsFile": LocalizedEntry(
            en: "The output location “%@” is a file, not a folder.",
            zh: "输出位置“%@”是一个文件，而不是文件夹。"
        ),
        "batch.error.createFolder": LocalizedEntry(
            en: "Could not create the output folder “%@”: %@",
            zh: "无法创建输出文件夹“%@”：%@"
        ),
        "batch.error.notWritable": LocalizedEntry(
            en: "The output folder “%@” is not writable. Choose another destination or fix its permissions.",
            zh: "输出文件夹“%@”不可写。请更换目标位置或修改权限。"
        ),
        "batch.error.render": LocalizedEntry(
            en: "Could not process “%@”: PixBird could not render this photo for export.",
            zh: "无法处理“%@”：PixBird 无法渲染这张照片用于导出。"
        ),
        "batch.error.write": LocalizedEntry(
            en: "Could not write “%@” for “%@” to “%@”: check that the folder is writable and has free space.",
            zh: "无法将“%@”（来自“%@”）写入“%@”：请检查文件夹是否可写、磁盘是否有剩余空间。"
        )
    ]
}

// MARK: - Preset helpers

extension Preset {
    var localizedName: String { L.t("preset.\(id).name") }
    var localizedSummary: String { L.t("preset.\(id).summary") }
}
