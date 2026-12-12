import Foundation

/// Chinese/English strings for the Photo Library home page. Keys are `library.*`.
enum LibraryStrings {
    static let table: [String: LocalizedEntry] = [
        "library.cull": LocalizedEntry(en: "Cull…", zh: "选片…"),
        "library.cull.tooltip": LocalizedEntry(en: "Import a folder and select the keepers before batch processing", zh: "导入文件夹选片，再把 Pass 照片送去批量处理"),

        // Culling desk
        "cull.title": LocalizedEntry(en: "Cull", zh: "选片"),
        "cull.back.tooltip": LocalizedEntry(en: "Back to Library", zh: "返回图库"),
        "cull.header.hint": LocalizedEntry(en: "Choose a folder to start culling", zh: "选择一个文件夹开始选片"),
        "cull.import.tooltip": LocalizedEntry(en: "Import every photo in a folder", zh: "导入一个文件夹里的所有照片"),
        "cull.import.panelTitle": LocalizedEntry(en: "Choose a folder to cull", zh: "选择要选片的文件夹"),
        "cull.import.panelPrompt": LocalizedEntry(en: "Import", zh: "导入"),
        "cull.empty.title": LocalizedEntry(en: "Cull before you edit", zh: "先选片，再批量修图"),
        "cull.empty.subtitle": LocalizedEntry(en: "Import a folder, browse photos, mark a focus box and pass/fail the keepers.", zh: "导入一个文件夹，快速浏览每张照片，标注对焦框并标记 Pass / Fail。"),
        "cull.empty.button": LocalizedEntry(en: "Import Folder", zh: "导入文件夹"),
        "cull.loading": LocalizedEntry(en: "Loading preview…", zh: "正在加载预览…"),
        "cull.noPreview": LocalizedEntry(en: "No preview", zh: "暂无预览"),
        "cull.filter.all": LocalizedEntry(en: "All", zh: "全部"),
        "cull.filter.pass": LocalizedEntry(en: "Pass", zh: "通过"),
        "cull.filter.fail": LocalizedEntry(en: "Fail", zh: "淘汰"),
        "cull.mark.title": LocalizedEntry(en: "Mark", zh: "标记"),
        "cull.mark.pass": LocalizedEntry(en: "Pass", zh: "通过"),
        "cull.mark.fail": LocalizedEntry(en: "Fail", zh: "淘汰"),
        "cull.mark.unmarked": LocalizedEntry(en: "Unmarked", zh: "未标记"),
        "cull.mark.clear": LocalizedEntry(en: "Clear mark", zh: "清除标记"),
        "cull.focus.title": LocalizedEntry(en: "Focus point", zh: "对焦框"),
        "cull.focus.empty": LocalizedEntry(en: "Detecting focus…", zh: "正在自动检测对焦位置…"),
        "cull.focus.jump": LocalizedEntry(en: "Zoom to focus", zh: "跳到对焦位置"),
        "cull.focus.clear": LocalizedEntry(en: "Clear focus", zh: "清除对焦框"),
        "cull.focus.source.camera": LocalizedEntry(en: "Camera AF point", zh: "相机自动对焦点"),
        "cull.focus.source.subject": LocalizedEntry(en: "Detected subject", zh: "检测到的主体"),
        "cull.focus.source.center": LocalizedEntry(en: "Centre (no AF data)", zh: "画面中心（无对焦信息）"),
        "cull.summary.title": LocalizedEntry(en: "Summary", zh: "统计"),
        "cull.sendToBatch": LocalizedEntry(en: "Send Pass to Batch", zh: "Pass 送去批量"),
        "cull.sendToBatch.tooltip": LocalizedEntry(en: "Queue the passing photos for batch processing", zh: "把标记为 Pass 的照片加入批量处理队列"),
        "cull.sendToBatch.empty": LocalizedEntry(en: "No passing photos yet", zh: "还没有 Pass 照片"),
        "cull.shortcut.browse": LocalizedEntry(en: "browse", zh: "浏览"),
        "cull.shortcut.pass": LocalizedEntry(en: "pass", zh: "通过"),
        "cull.shortcut.fail": LocalizedEntry(en: "fail", zh: "淘汰"),
        "cull.shortcut.unmark": LocalizedEntry(en: "clear", zh: "清除"),
        "cull.shortcut.focus": LocalizedEntry(en: "focus", zh: "对焦位置"),
        "cull.shortcut.fit": LocalizedEntry(en: "fit", zh: "适应窗口"),
        "cull.footer.note": LocalizedEntry(en: "Marks and focus boxes are saved per photo", zh: "标记与对焦框会按照片保存"),
        "cull.import": LocalizedEntry(en: "Import Folder", zh: "导入文件夹"),        // View mode (Finder-like)
        "library.view.icons": LocalizedEntry(en: "Icons", zh: "图标"),
        "library.view.icons.tooltip": LocalizedEntry(en: "View as icons", zh: "以图标显示"),
        "library.view.list": LocalizedEntry(en: "List", zh: "列表"),
        "library.view.list.tooltip": LocalizedEntry(en: "View as list", zh: "以列表显示"),
        "library.view.columns": LocalizedEntry(en: "Columns", zh: "分栏"),
        "library.view.columns.tooltip": LocalizedEntry(en: "View as columns", zh: "以分栏显示"),
        "library.view.gallery": LocalizedEntry(en: "Gallery", zh: "画廊"),
        "library.view.gallery.tooltip": LocalizedEntry(en: "View as gallery", zh: "以画廊显示"),
        "library.view.a11y": LocalizedEntry(en: "Library view", zh: "图库显示方式"),
        "library.list.name": LocalizedEntry(en: "Name", zh: "名称"),
        "library.list.dimensions": LocalizedEntry(en: "Dimensions", zh: "尺寸"),
        "library.list.folder": LocalizedEntry(en: "Folder", zh: "文件夹"),
        "library.list.date": LocalizedEntry(en: "Last opened", zh: "最近访问"),
        "library.list.open": LocalizedEntry(en: "Open", zh: "打开"),
        "library.columns.groups": LocalizedEntry(en: "Dates", zh: "日期"),
        "library.columns.photos": LocalizedEntry(en: "Photos", zh: "照片"),
        "library.columns.select": LocalizedEntry(en: "Select a photo to preview", zh: "选择一张照片预览"),
        "library.gallery.open": LocalizedEntry(en: "Open photo", zh: "打开照片"),
        "library.gallery.empty": LocalizedEntry(en: "No photo selected", zh: "未选择照片"),
        // Chrome
        "library.header.title": LocalizedEntry(en: "Library", zh: "图库"),

        // Photo counts (one key per plural form; Chinese uses the same text for both)
        "library.photoCount.one": LocalizedEntry(en: "%d photo", zh: "%d 张照片"),
        "library.photoCount.other": LocalizedEntry(en: "%d photos", zh: "%d 张照片"),

        // Header actions
        "library.openPhoto": LocalizedEntry(en: "Open Photo…", zh: "打开照片…"),
        "library.openPhotos": LocalizedEntry(en: "Open Photos…", zh: "打开多张照片…"),
        "library.openPhotos.tooltip": LocalizedEntry(
            en: "Open one photo or several photos (⇧⌘O)",
            zh: "打开一张或多张照片（⇧⌘O）"
        ),
        "library.openPhotos.a11y": LocalizedEntry(en: "Open Photos", zh: "打开多张照片"),
        "library.batch": LocalizedEntry(en: "Batch Process", zh: "批量处理"),
        "library.batch.tooltip": LocalizedEntry(
            en: "Process many photos with one look (⌘B)",
            zh: "用一项调色批量处理多张照片（⌘B）"
        ),
        "library.moreActions": LocalizedEntry(en: "More library actions", zh: "更多图库操作"),
        "library.clearLibrary": LocalizedEntry(en: "Clear Library…", zh: "清空图库…"),
        "library.clearLibrary.tooltip": LocalizedEntry(
            en: "Remove every photo from this library list (originals stay on disk)",
            zh: "从图库列表中移除所有照片（原文件仍保留在磁盘上）"
        ),

        // Clear-library confirmation
        "library.alert.clearTitle": LocalizedEntry(en: "Clear the library?", zh: "清空图库？"),
        "library.alert.message.one": LocalizedEntry(
            en: "This removes %d photo from the library list. The original files are not deleted.",
            zh: "这将从图库列表中移除 %d 张照片。原始文件不会被删除。"
        ),
        "library.alert.message.other": LocalizedEntry(
            en: "This removes %d photos from the library list. The original files are not deleted.",
            zh: "这将从图库列表中移除 %d 张照片。原始文件不会被删除。"
        ),
        "library.alert.cancel": LocalizedEntry(en: "Cancel", zh: "取消"),
        "library.alert.clearConfirm": LocalizedEntry(en: "Clear Library", zh: "清空图库"),

        // Drop overlay
        "library.drop.title": LocalizedEntry(en: "Drop to open", zh: "拖放以打开"),
        "library.drop.subtitle": LocalizedEntry(
            en: "One photo opens the editor · several go to Batch Process",
            zh: "一张照片会在编辑器中打开 · 多张照片将进入批量处理"
        ),

        // Summary strip
        "library.recent.title": LocalizedEntry(en: "Recent Photos", zh: "最近照片"),
        "library.rawCount": LocalizedEntry(en: "%d RAW", zh: "%d 张 RAW"),
        "library.exportedCount": LocalizedEntry(en: "%d exported", zh: "%d 张已导出"),
        "library.missingCount": LocalizedEntry(en: "%d missing", zh: "%d 张缺失"),

        // Cards
        "library.badge.exported": LocalizedEntry(en: "EXPORTED", zh: "已导出"),
        "library.badge.missing": LocalizedEntry(en: "MISSING", zh: "缺失"),
        "library.card.fileNotFound": LocalizedEntry(en: "File not found", zh: "找不到文件"),
        "library.card.missing": LocalizedEntry(en: "Missing", zh: "缺失"),
        "library.card.hintMissing": LocalizedEntry(
            en: "The file is missing from disk",
            zh: "文件已从磁盘中丢失"
        ),
        "library.card.hintOpen": LocalizedEntry(
            en: "Opens this photo in the editor",
            zh: "在编辑器中打开这张照片"
        ),
        "library.card.helpMissing": LocalizedEntry(
            en: "“%@” is missing from disk",
            zh: "“%@”已从磁盘中丢失"
        ),
        "library.card.helpOpen": LocalizedEntry(
            en: "Open %@ in the editor",
            zh: "在编辑器中打开 %@"
        ),

        // Card hover actions / context menu
        "library.action.openEditor.tooltip": LocalizedEntry(
            en: "Open in the editor",
            zh: "在编辑器中打开"
        ),
        "library.action.openInEditor": LocalizedEntry(en: "Open in Editor", zh: "在编辑器中打开"),
        "library.action.showInFinder": LocalizedEntry(en: "Show in Finder", zh: "在访达中显示"),
        "library.action.remove.tooltip": LocalizedEntry(
            en: "Remove from library",
            zh: "从图库中移除"
        ),
        "library.action.removeFromLibrary": LocalizedEntry(
            en: "Remove from Library",
            zh: "从图库中移除"
        ),

        // Card accessibility label parts
        "library.card.a11y.rawPhoto": LocalizedEntry(en: "RAW photo", zh: "RAW 照片"),
        "library.card.a11y.photo": LocalizedEntry(en: "photo", zh: "照片"),
        "library.card.a11y.exported": LocalizedEntry(en: "exported", zh: "已导出"),
        "library.card.a11y.missing": LocalizedEntry(en: "missing from disk", zh: "已从磁盘中丢失"),

        // Empty state
        "library.empty.title": LocalizedEntry(en: "Your library is empty", zh: "你的图库是空的"),
        "library.empty.subtitle": LocalizedEntry(
            en: "Photos you open or export appear here, grouped by date.\nDrop one anywhere to start — processing stays on this Mac.",
            zh: "打开或导出的照片会按日期显示在这里。\n将照片拖到任意位置即可开始——处理始终在这台 Mac 上进行。"
        ),
        "library.empty.footnote": LocalizedEntry(
            en: "Non-destructive editing · nothing leaves this Mac",
            zh: "非破坏性编辑 · 不会离开这台 Mac"
        ),

        // Footer
        "library.footer.label": LocalizedEntry(en: "LIBRARY", zh: "图库"),
        "library.footer.revealTooltip": LocalizedEntry(
            en: "Show the library folder in Finder",
            zh: "在访达中显示图库文件夹"
        ),

        // Date group header accessibility
        "library.group.a11y.one": LocalizedEntry(en: "%@, %d photo", zh: "%@，%d 张照片"),
        "library.group.a11y.other": LocalizedEntry(en: "%@, %d photos", zh: "%@，%d 张照片")
    ]
}
