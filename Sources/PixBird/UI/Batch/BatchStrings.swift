import Foundation

/// Chinese/English strings for the Batch Process screen. Keys are `batch.*`.
///
/// Only UI-owned strings live here. Keys owned by `CoreStrings` — menu titles, open-panel
/// titles, preset names/summaries, `batch.summary.*`, `batch.warning.*` and `batch.error.*` —
/// are deliberately not duplicated; they are read through `L`/`BatchModel` instead.
enum BatchStrings {
    static let table: [String: LocalizedEntry] = [

        // MARK: Header

        "batch.title": LocalizedEntry(en: "Batch Process", zh: "批量处理"),
        "batch.back.tooltip": LocalizedEntry(en: "Back to library (⌘L)", zh: "返回照片图库（⌘L）"),
        "batch.header.processing": LocalizedEntry(
            en: "Processing %d of %d…",
            zh: "正在处理 %d / %d…"
        ),
        "batch.header.allFinished": LocalizedEntry(en: "All %d finished", zh: "已完成 %d 张"),
        "batch.header.queued": LocalizedEntry(en: "%d queued · %@", zh: "%d 张待处理 · %@"),
        "batch.header.tagline": LocalizedEntry(
            en: "Queue photos, pick a look, export in one pass",
            zh: "添加照片，选择风格，一次全部导出"
        ),

        // MARK: Header actions

        "batch.start.button": LocalizedEntry(en: "Start Batch", zh: "开始批量处理"),
        "batch.start.tooltip.empty": LocalizedEntry(en: "Add photos to start a batch", zh: "添加照片以开始批量处理"),
        "batch.start.tooltip.allFinished": LocalizedEntry(
            en: "All queued photos are finished",
            zh: "所有已排队照片都已完成"
        ),
        "batch.start.tooltip.count.one": LocalizedEntry(
            en: "Process %d queued photo",
            zh: "处理排队的 %d 张照片"
        ),
        "batch.start.tooltip.count.other": LocalizedEntry(
            en: "Process %d queued photos",
            zh: "处理排队的 %d 张照片"
        ),
        "batch.cancel.button": LocalizedEntry(en: "Cancel", zh: "取消"),
        "batch.cancel.tooltip": LocalizedEntry(
            en: "Stop after the current photo finishes",
            zh: "处理完当前照片后停止"
        ),
        "batch.addPhotos.button": LocalizedEntry(en: "Add Photos…", zh: "添加照片…"),
        "batch.addPhotos.tooltip.queue": LocalizedEntry(en: "Queue more photos (⌘O)", zh: "继续添加照片（⌘O）"),
        "batch.addPhotos.tooltip.nextRun": LocalizedEntry(en: "Add files for the next run", zh: "添加文件到下一次运行"),
        "batch.addPhotos.tooltip.empty": LocalizedEntry(en: "Choose photos for the batch", zh: "选择要批量处理的照片"),
        "batch.addPhotos.a11y": LocalizedEntry(en: "Add Photos", zh: "添加照片"),
        "batch.action.removeFinished": LocalizedEntry(en: "Remove Finished", zh: "移除已完成"),
        "batch.action.clearQueue": LocalizedEntry(en: "Clear Queue", zh: "清空队列"),
        "batch.menu.showOutputInFinder": LocalizedEntry(en: "Show Output in Finder", zh: "在访达中显示输出"),
        "batch.menu.queueActions": LocalizedEntry(en: "Queue actions", zh: "队列操作"),

        // MARK: Queue column

        "batch.queue.title": LocalizedEntry(en: "QUEUE", zh: "队列"),
        "batch.queue.addingJoinsNextRun": LocalizedEntry(
            en: "Adding files joins the next run",
            zh: "新添加的文件将加入下一次运行"
        ),
        "batch.queue.processedOneAtATime": LocalizedEntry(en: "Processed one at a time", zh: "逐张处理"),
        "batch.settings.nextRun": LocalizedEntry(en: "NEXT RUN", zh: "下次运行"),

        // MARK: Empty state

        "batch.empty.title": LocalizedEntry(en: "Drop photos to batch process", zh: "拖入照片开始批量处理"),
        "batch.empty.title.targeted": LocalizedEntry(en: "Drop to add to the batch", zh: "松开以添加到队列"),
        "batch.empty.subtitle": LocalizedEntry(
            en: "Queue a folder of photos and export them with one look.",
            zh: "把一批照片排入队列，用同一风格一次导出。"
        ),
        "batch.empty.footnote.sequential": LocalizedEntry(
            en: "Processed one at a time · originals are never modified",
            zh: "逐张处理 · 原始文件不会被修改"
        ),
        "batch.empty.footnote.drag": LocalizedEntry(
            en: "You can also drag photos from Finder or press ⌘B from anywhere",
            zh: "也可以从访达拖入照片，或随时按 ⌘B"
        ),

        // MARK: Row / status
        // The four status words (waiting/processing/done/failed) are owned by CoreStrings so
        // BatchModel.Status.label and the queue chip share one translation; only the extra
        // "editing" badge is Batch-owned.

        "batch.status.editing": LocalizedEntry(en: "EDITING", zh: "编辑中"),
        "batch.row.imageType": LocalizedEntry(en: "IMAGE", zh: "图片"),
        "batch.row.remove.tooltip": LocalizedEntry(en: "Remove from queue", zh: "从队列中移除"),
        "batch.row.remove.a11y": LocalizedEntry(en: "Remove %@", zh: "移除 %@"),
        "batch.row.context.showExported": LocalizedEntry(
            en: "Show Exported File in Finder",
            zh: "在访达中显示导出文件"
        ),
        "batch.row.context.showOriginal": LocalizedEntry(en: "Show Original in Finder", zh: "在访达中显示原文件"),
        "batch.row.context.remove": LocalizedEntry(en: "Remove from Queue", zh: "从队列中移除"),

        // MARK: Run footer

        "batch.footer.processing": LocalizedEntry(en: "PROCESSING %d OF %d", zh: "正在处理第 %d 张 · 共 %d 张"),
        "batch.footer.preparing": LocalizedEntry(en: "Preparing…", zh: "准备中…"),
        "batch.footer.showInFinder": LocalizedEntry(en: "Show in Finder", zh: "在访达中显示"),
        "batch.footer.showInFinder.tooltip": LocalizedEntry(en: "Reveal the exported photos", zh: "显示导出的照片"),
        "batch.footer.savedTo": LocalizedEntry(en: "Saved to %@", zh: "已保存至 %@"),
        "batch.footer.noFiles": LocalizedEntry(en: "No files were exported", zh: "没有导出任何文件"),
        "batch.footer.idle.empty": LocalizedEntry(
            en: "Drop photos anywhere on this screen to start a batch.",
            zh: "将照片拖到此屏幕任意位置即可开始批量处理。"
        ),
        "batch.footer.idle.finished": LocalizedEntry(
            en: "All queued photos are finished · remove them to queue a new batch.",
            zh: "队列中的照片已全部完成 · 移除后可开始新的批量处理。"
        ),
        "batch.footer.idle.hint": LocalizedEntry(
            en: "Files are processed one at a time · originals are never modified.",
            zh: "文件逐张处理 · 原始文件不会被修改。"
        ),
        "batch.footer.queued": LocalizedEntry(en: "%d queued · %@", zh: "%d 张待处理 · %@"),

        // MARK: Settings rail — header / presets

        "batch.settings.title": LocalizedEntry(en: "BATCH SETTINGS", zh: "批量设置"),
        "batch.settings.nextRun.tooltip": LocalizedEntry(
            en: "Changes apply to the next batch run",
            zh: "更改将应用于下一次批量处理"
        ),
        "batch.settings.currentLook": LocalizedEntry(en: "Current Look", zh: "当前效果"),
        "batch.settings.currentLook.tooltip": LocalizedEntry(
            en: "Use the look currently open in the editor",
            zh: "使用编辑器中当前的效果"
        ),
        "batch.settings.presets": LocalizedEntry(en: "Presets", zh: "预设"),
        "batch.a11y.selected": LocalizedEntry(en: "Selected", zh: "已选择"),

        // MARK: Settings rail — encoding

        "batch.settings.format": LocalizedEntry(en: "Format", zh: "格式"),
        "batch.settings.format.lossy": LocalizedEntry(en: "%@ · lossy compression", zh: "%@ · 有损压缩"),
        "batch.settings.format.lossless": LocalizedEntry(en: "%@ · lossless", zh: "%@ · 无损压缩"),
        "batch.settings.quality": LocalizedEntry(en: "Quality", zh: "质量"),
        "batch.settings.quality.tooltip": LocalizedEntry(
            en: "JPEG / HEIF quality — double-click to reset to 92%",
            zh: "JPEG / HEIF 质量 — 双击恢复 92%"
        ),
        "batch.settings.lossless": LocalizedEntry(en: "Lossless", zh: "无损"),

        // MARK: Settings rail — destination

        "batch.settings.destination": LocalizedEntry(en: "Destination", zh: "输出位置"),
        "batch.settings.destination.sources": LocalizedEntry(en: "Next to Originals", zh: "原文件夹"),
        "batch.settings.destination.sources.tooltip": LocalizedEntry(
            en: "Write each export beside its source photo",
            zh: "将每个导出文件放在原照片旁"
        ),
        "batch.settings.destination.custom": LocalizedEntry(en: "Custom Folder", zh: "自定义文件夹"),
        "batch.settings.destination.custom.tooltip": LocalizedEntry(
            en: "Write every export into one folder",
            zh: "将所有导出文件放入同一文件夹"
        ),
        "batch.settings.destination.choose": LocalizedEntry(en: "Choose Folder…", zh: "选择文件夹…"),
        "batch.settings.destination.reset.tooltip": LocalizedEntry(
            en: "Reset to the folder next to each original",
            zh: "重置为每个原文件所在文件夹"
        ),

        // MARK: Settings rail — filename

        "batch.settings.filename": LocalizedEntry(en: "Filename", zh: "文件名"),
        "batch.settings.filename.tooltip": LocalizedEntry(
            en: "Appended to every exported file name",
            zh: "附加到每个导出文件名后"
        ),
        "batch.settings.filename.example": LocalizedEntry(en: "Example: %@", zh: "示例：%@"),

        // MARK: Settings rail — overwrite

        "batch.settings.overwrite": LocalizedEntry(en: "Overwrite existing files", zh: "覆盖已有文件"),
        "batch.settings.overwrite.on": LocalizedEntry(en: "Matching names are replaced.", zh: "同名文件将被替换。"),
        "batch.settings.overwrite.off": LocalizedEntry(
            en: "Matching names get a number instead.",
            zh: "同名文件将自动编号。"
        ),
        "batch.settings.overwrite.tooltip": LocalizedEntry(
            en: "Replace existing files instead of numbering them",
            zh: "替换已有文件，而不是自动编号"
        ),

        // MARK: Settings rail — output summary

        "batch.settings.output": LocalizedEntry(en: "OUTPUT", zh: "输出"),
        "batch.settings.output.empty": LocalizedEntry(en: "No photos queued", zh: "队列中没有照片"),
        "batch.settings.output.quality": LocalizedEntry(en: "Quality %@", zh: "质量 %@"),
        "batch.settings.output.lossless": LocalizedEntry(en: "Lossless", zh: "无损"),
        "batch.settings.output.noSuffix": LocalizedEntry(en: "no suffix", zh: "无后缀"),
        "batch.settings.output.suffix": LocalizedEntry(en: "suffix “%@”", zh: "后缀“%@”"),
        "batch.settings.output.nextToOriginals": LocalizedEntry(en: "next to originals", zh: "原文件夹"),
        "batch.settings.output.customFolder": LocalizedEntry(en: "custom folder", zh: "自定义文件夹"),
        "batch.settings.output.overwriteOn": LocalizedEntry(en: "overwrite on", zh: "覆盖已开启"),
        "batch.settings.output.numberDuplicates": LocalizedEntry(en: "number duplicates", zh: "重名自动编号"),

        // MARK: Counts

        "batch.count.zero": LocalizedEntry(en: "No photos", zh: "没有照片"),
        "batch.count.one": LocalizedEntry(en: "1 photo", zh: "1 张照片"),
        "batch.count.other": LocalizedEntry(en: "%d photos", zh: "%d 张照片"),

        // MARK: Accessibility

        "batch.segment.a11y": LocalizedEntry(en: "Segment", zh: "选项")
    ]
}
