import Foundation

/// Chinese/English strings for the editor screen (top bar, canvas, adjustment rail, presets,
/// export sheet). Keys are `editor.*`.
enum EditorStrings {
    static let table: [String: LocalizedEntry] = [
        // MARK: Top bar
        "editor.topbar.library.tooltip": LocalizedEntry(
            en: "Photo library (⌘L)",
            zh: "照片图库（⌘L）"
        ),
        "editor.topbar.histogram.tooltip": LocalizedEntry(
            en: "Show or hide the histogram",
            zh: "显示或隐藏直方图"
        ),
        "editor.topbar.noPhoto": LocalizedEntry(en: "No photo open", zh: "未打开照片"),
        "editor.topbar.dropHint": LocalizedEntry(
            en: "Drop a file anywhere, or press ⌘O",
            zh: "拖入文件，或按 ⌘O"
        ),
        "editor.open": LocalizedEntry(en: "Open", zh: "打开"),
        "editor.open.tooltip": LocalizedEntry(en: "Open a photo (⌘O)", zh: "打开照片（⌘O）"),
        "editor.export": LocalizedEntry(en: "Export…", zh: "导出…"),
        "editor.export.tooltip": LocalizedEntry(
            en: "Export the edited photo (⌘E)",
            zh: "导出编辑后的照片（⌘E）"
        ),

        // MARK: Compare
        "editor.compare.before": LocalizedEntry(en: "Before", zh: "原图"),
        "editor.compare.split": LocalizedEntry(en: "Split", zh: "分屏"),
        "editor.compare.after": LocalizedEntry(en: "After", zh: "编辑后"),
        "editor.compare.before.tooltip": LocalizedEntry(en: "Show original", zh: "显示原图"),
        "editor.compare.split.tooltip": LocalizedEntry(en: "Split compare", zh: "分屏对比"),
        "editor.compare.after.tooltip": LocalizedEntry(en: "Show edited", zh: "显示编辑效果"),
        "editor.compare.a11yTitle": LocalizedEntry(en: "Compare mode", zh: "对比模式"),
        "editor.compare.a11yView": LocalizedEntry(en: "%@ view", zh: "%@视图"),
        "editor.selected": LocalizedEntry(en: "Selected", zh: "已选中"),

        // MARK: Canvas
        "editor.canvas.fitHint": LocalizedEntry(en: "Double-click to fit", zh: "双击适应窗口"),
        "editor.canvas.dropToOpen": LocalizedEntry(en: "Drop to open", zh: "松开以打开"),
        "editor.canvas.rendering": LocalizedEntry(en: "Rendering preview…", zh: "正在渲染预览…"),
        "editor.canvas.opening": LocalizedEntry(en: "Opening photo…", zh: "正在打开照片…"),
        "editor.canvas.beforeChip": LocalizedEntry(en: "BEFORE", zh: "原图"),
        "editor.canvas.afterChip": LocalizedEntry(en: "AFTER", zh: "编辑后"),
        "editor.zoom.out.tooltip": LocalizedEntry(en: "Zoom out (⌘−)", zh: "缩小（⌘−）"),
        "editor.zoom.in.tooltip": LocalizedEntry(en: "Zoom in (⌘+)", zh: "放大（⌘+）"),
        "editor.zoom.clickFit": LocalizedEntry(en: "Click to fit to window", zh: "点击适应窗口"),
        "editor.zoom.fit.tooltip": LocalizedEntry(en: "Fit to window (⌘0)", zh: "适应窗口（⌘0）"),
        "editor.exporting": LocalizedEntry(en: "Exporting…", zh: "正在导出…"),

        // MARK: Empty state
        "editor.empty.title": LocalizedEntry(en: "Drop a photo here", zh: "将照片拖到此处"),
        "editor.empty.hint": LocalizedEntry(
            en: "or press ⌘O to browse your library",
            zh: "或按 ⌘O 浏览图库"
        ),
        "editor.empty.footnote": LocalizedEntry(
            en: "Non-destructive edits · processing stays on this Mac",
            zh: "非破坏性编辑 · 所有处理都在本机完成"
        ),
        "editor.empty.open": LocalizedEntry(en: "Open Photo…", zh: "打开照片…"),
        "editor.empty.openA11y": LocalizedEntry(en: "Open Photo", zh: "打开照片"),

        // MARK: Histogram
        "editor.histogram.title": LocalizedEntry(en: "Histogram", zh: "直方图"),
        "editor.histogram.shadows": LocalizedEntry(en: "S", zh: "阴影"),
        "editor.histogram.highlights": LocalizedEntry(en: "H", zh: "高光"),
        "editor.histogram.shadows.tooltip": LocalizedEntry(en: "Shadow clipping", zh: "暗部截断"),
        "editor.histogram.highlights.tooltip": LocalizedEntry(
            en: "Highlight clipping",
            zh: "高光截断"
        ),
        "editor.histogram.analysing": LocalizedEntry(en: "Analysing…", zh: "分析中…"),

        // MARK: Slider row
        "editor.slider.tooltip": LocalizedEntry(
            en: "%@ · double-click to reset · hold ⌥ for fine control",
            zh: "%@ · 双击重置 · 按住 ⌥ 精细调整"
        ),

        // MARK: Adjustment rail
        "editor.rail.title": LocalizedEntry(en: "ADJUSTMENTS", zh: "调整"),
        "editor.rail.presets": LocalizedEntry(en: "Presets", zh: "预设"),
        "editor.rail.custom": LocalizedEntry(en: "Custom", zh: "自定义"),
        "editor.rail.reset.tooltip": LocalizedEntry(
            en: "Reset all adjustments (⇧⌘R)",
            zh: "重置所有调整（⇧⌘R）"
        ),
        "editor.rail.resetAll": LocalizedEntry(en: "Reset All Adjustments", zh: "重置所有调整"),
        "editor.rail.resetAll.buttonTooltip": LocalizedEntry(
            en: "Reset every slider (⇧⌘R)",
            zh: "重置所有滑块（⇧⌘R）"
        ),

        // Sections
        "editor.section.denoise": LocalizedEntry(en: "Denoise", zh: "降噪"),
        "editor.section.light": LocalizedEntry(en: "Light", zh: "光线"),
        "editor.section.colour": LocalizedEntry(en: "Colour", zh: "颜色"),
        "editor.section.detail": LocalizedEntry(en: "Detail", zh: "细节"),
        "editor.denoise.mode.off": LocalizedEntry(en: "Off", zh: "关闭"),
        "editor.denoise.mode.fast": LocalizedEntry(en: "Fast", zh: "快速"),
        "editor.denoise.mode.ai": LocalizedEntry(en: "AI", zh: "AI 模式"),
        "editor.denoise.mode.a11y": LocalizedEntry(en: "Denoise mode", zh: "降噪模式"),
        "editor.denoise.mode.off.tooltip": LocalizedEntry(
            en: "Noise reduction off",
            zh: "降噪已关闭"
        ),
        "editor.denoise.mode.fast.tooltip": LocalizedEntry(
            en: "Fast edge-preserving denoise",
            zh: "快速边缘保留降噪"
        ),
        "editor.denoise.ai.tooltip": LocalizedEntry(
            en: "On-device neural denoise, best for high-ISO photos. The first render can take a few seconds; later renders are cached.",
            zh: "本地神经网络降噪，适合高感光度照片。首次处理可能需要几秒，之后使用缓存。"
        ),
        "editor.denoise.ai.unavailable.tooltip": LocalizedEntry(
            en: "AI denoise is unavailable in this build",
            zh: "AI 降噪在当前构建中不可用"
        ),
        "editor.denoise.ai.strength": LocalizedEntry(en: "AI strength", zh: "AI 强度"),
        "editor.denoise.ai.detail": LocalizedEntry(en: "AI detail", zh: "AI 细节"),
        "editor.denoise.ai.note": LocalizedEntry(
            en: "AI handles luminance and colour noise automatically.",
            zh: "AI 模型自动处理亮度与彩色噪点。"
        ),
        "editor.denoise.ai.quality": LocalizedEntry(en: "Quality", zh: "质量"),
        "editor.denoise.ai.quality.standard": LocalizedEntry(en: "Standard", zh: "标准"),
        "editor.denoise.ai.quality.max": LocalizedEntry(en: "Max detail", zh: "精细"),
        "editor.denoise.ai.quality.pro": LocalizedEntry(en: "Pro", zh: "专业"),
        "editor.denoise.ai.quality.standard.tooltip": LocalizedEntry(
            en: "Fast and general purpose",
            zh: "快速、通用"
        ),
        "editor.denoise.ai.quality.max.tooltip": LocalizedEntry(
            en: "Larger model: keeps more detail, may leave some grain",
            zh: "更大模型：保留更多细节，可能残留少量颗粒"
        ),
        "editor.denoise.ai.quality.pro.tooltip": LocalizedEntry(
            en: "NAFNet-SIDD real-noise model: best detail, slower export",
            zh: "NAFNet-SIDD 真实噪声模型：细节最好，导出较慢"
        ),
        "editor.denoise.ai.quality.max.unavailable.tooltip": LocalizedEntry(
            en: "AI max detail is unavailable in this build",
            zh: "AI 精细模型在当前构建中不可用"
        ),
        "editor.denoise.ai.quality.pro.unavailable.tooltip": LocalizedEntry(
            en: "AI pro is unavailable in this build",
            zh: "AI 专业模型在当前构建中不可用"
        ),
        "editor.denoise.rawBayer": LocalizedEntry(en: "RAW Bayer AI (experimental)", zh: "RAW Bayer AI（实验）"),
        "editor.denoise.rawBayer.tooltip": LocalizedEntry(
            en: "Decode with LibRaw, denoise the Bayer plane, then demosaic. Experimental: slower, some files may be unsupported.",
            zh: "用 LibRaw 解码并对 Bayer 原始数据去噪，再去做马赛克。实验功能：较慢，部分相机文件可能不支持。"
        ),
        "editor.denoise.rawBayer.unavailable.tooltip": LocalizedEntry(
            en: "RAW Bayer AI is unavailable in this build",
            zh: "当前构建不可用 RAW Bayer AI"
        ),
        "editor.denoise.ai.pro.caption": LocalizedEntry(
            en: "Pro uses a real-noise SIDD model: best detail, ~6 s for 8 MP export.",
            zh: "专业模式针对真实相机噪声训练，细节最好；8MP 导出约 6 秒。"
        ),
        "editor.denoise.ai.badge": LocalizedEntry(en: "AI", zh: "AI 降噪"),
        "editor.denoise.ai.processing": LocalizedEntry(
            en: "AI denoising…",
            zh: "AI 降噪处理中…"
        ),
        "editor.monochrome": LocalizedEntry(en: "Black & White", zh: "黑白"),
        "editor.monochrome.tooltip": LocalizedEntry(
            en: "Convert to black & white (⌥⌘B)",
            zh: "转换为黑白（⌥⌘B）"
        ),

        // Photo info
        "editor.info.dimensions": LocalizedEntry(en: "Dimensions", zh: "尺寸"),
        "editor.info.file": LocalizedEntry(en: "File", zh: "文件"),
        "editor.info.camera": LocalizedEntry(en: "Camera", zh: "相机"),
        "editor.info.lens": LocalizedEntry(en: "Lens", zh: "镜头"),
        "editor.info.captured": LocalizedEntry(en: "Captured", zh: "拍摄时间"),
        "editor.info.imageType": LocalizedEntry(en: "IMAGE", zh: "图像"),

        // Slider names
        "editor.slider.luminance": LocalizedEntry(en: "Luminance", zh: "亮度"),
        "editor.slider.chroma": LocalizedEntry(en: "Chroma", zh: "色度"),
        "editor.slider.detail": LocalizedEntry(en: "Detail", zh: "细节保留"),
        "editor.slider.exposure": LocalizedEntry(en: "Exposure", zh: "曝光"),
        "editor.slider.contrast": LocalizedEntry(en: "Contrast", zh: "对比度"),
        "editor.slider.highlights": LocalizedEntry(en: "Highlights", zh: "高光"),
        "editor.slider.shadows": LocalizedEntry(en: "Shadows", zh: "阴影"),
        "editor.slider.whites": LocalizedEntry(en: "Whites", zh: "白色"),
        "editor.slider.blacks": LocalizedEntry(en: "Blacks", zh: "黑色"),
        "editor.slider.clarity": LocalizedEntry(en: "Clarity", zh: "清晰度"),
        "editor.slider.temp": LocalizedEntry(en: "Temp", zh: "色温"),
        "editor.slider.tint": LocalizedEntry(en: "Tint", zh: "色调"),
        "editor.slider.vibrance": LocalizedEntry(en: "Vibrance", zh: "自然饱和度"),
        "editor.slider.saturation": LocalizedEntry(en: "Saturation", zh: "饱和度"),
        "editor.slider.amount": LocalizedEntry(en: "Amount", zh: "数量"),
        "editor.slider.radius": LocalizedEntry(en: "Radius", zh: "半径"),

        // MARK: Presets
        "editor.preset.reset": LocalizedEntry(en: "Reset", zh: "重置"),
        "editor.preset.reset.tooltip": LocalizedEntry(
            en: "Reset every adjustment",
            zh: "重置所有调整"
        ),
        "editor.preset.reset.a11y": LocalizedEntry(en: "Reset adjustments", zh: "重置调整"),

        // MARK: Export sheet
        "editor.export.title": LocalizedEntry(en: "Export Photo", zh: "导出照片"),
        "editor.export.noPhoto": LocalizedEntry(en: "No photo", zh: "无照片"),
        "editor.export.close": LocalizedEntry(en: "Close", zh: "关闭"),
        "editor.export.format": LocalizedEntry(en: "FORMAT", zh: "格式"),
        "editor.export.formatAs": LocalizedEntry(en: "Export as %@", zh: "导出为 %@"),
        "editor.export.quality": LocalizedEntry(en: "Quality", zh: "质量"),
        "editor.export.quality.tooltip": LocalizedEntry(
            en: "Lossy compression quality (JPEG and HEIF)",
            zh: "有损压缩质量（JPEG 与 HEIF）"
        ),
        "editor.export.colourSpace": LocalizedEntry(en: "Colour space", zh: "色彩空间"),
        "editor.export.fileType": LocalizedEntry(en: "File type", zh: "文件类型"),
        "editor.export.cancel": LocalizedEntry(en: "Cancel", zh: "取消")
    ]
}
