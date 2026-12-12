# PixBird

![PixBird 图标](Resources/icon/AppIcon-1024.png)

**为高感照片而生的本地 RAW 噪点与色彩编辑器。** 当前版本 **1.5**：AI 降噪升级为**三档质量（标准 / 精细 / 专业）**，新增基于成熟真实噪声模型 NAFNet-SIDD 的「AI 专业」，专门改善真实野生动物照片的毛发/羽毛细节（默认使用）。界面支持 **English / 简体中文**。

打开照片 → 把降噪拉到合适的位置 → 选一个预设 → 导出。也可以从「照片图库」首页继续上次的照片，或把一整批照片排队处理。全程在本机用 GPU 完成：不上传、不联网、不登录、不弹订阅。

PixBird 是一个原生 macOS 照片编辑器，专注两件事：**把高 ISO 照片的噪点处理干净**，以及**用顺手的滑杆和预设把颜色调好**；外加一个克制的照片图库首页和批量处理流程，让"一张照片"和"一批照片"都能一次做完。它不做合成、不做相册管理、不假装自己是 Lightroom。

---

## 功能特性

### 降噪
- 三种降噪模式：**关闭 / 快速 / AI**（Denoise 面板顶部的分段控件）。
- **快速**：亮度噪点与彩色噪点分开控制，另有「细节保留」滑杆；自研边缘保护（双边式）降噪，亮度按边缘差异加权，真实轮廓不被抹平，彩色噪点用更大的采样范围消除色斑；优先使用运行时编译的 Metal 内核，不支持动态内核的设备自动回退到 Core Image。
- **AI（新）**：内置一个约 **4.3 万参数**的残差卷积网络（Core ML，512×512 分块 + 羽化混合），在照片解码后（去马赛克后）一次性处理亮度与彩色噪点，不需要再调两个降噪滑杆。
  - **三档质量（AI 模式内选择，1.5 起默认「专业」）**：
    - **标准 Standard**：1.3 的紧凑网络（约 4.3 万参数），最快、最平滑，适合普通高感照片。
    - **精细 Max detail**：更大的自训练网络（约 12 万参数），用真实相机 RAW 噪声校准（raw.pixls.us CC0 样张；验证 PSNR ≈ 31.5 dB），保留更多细节，可能在干净照片上保留少量颗粒。
    - **专业 Pro（新）**：内置成熟的 **NAFNet-SIDD width32**（MIT，CVPR 2022，约 **2900 万参数**、**56 MB** Core ML fp16），在真实噪声数据集 SIDD 上训练，是**通用真实世界 sRGB 降噪模型**。它比标准/精细慢，但能显著更好地保留真实野生动物照片的毛发/羽毛/鹿角细节——此前的紧凑模型会把这类细节过度平滑。引擎对专业输出做轻度色调匹配 + 微对比锐化以恢复毛发质感。**它不是鸟类/野生动物专用模型**（目前没有成熟的开源动物降噪模型），且仍是通用 SIDD 模型，对某些相机的特殊噪声只是近似。
  - **RAW 感知**：AI 模式下 RAW 解码器**不再**把快速降噪/细节/锐化参数映射进 `CIRAWFilter`——网络看到的是未经预先降噪的去马赛克图像（解码/白平衡仍由系统 RAW 解码器完成）；快速模式行为不变。专业模型同样受益于这一点。
  - **仍是后去马赛克 AI，不是联合去马赛克+降噪**：macOS 不向第三方应用暴露 RAW Bayer 数据，本版本（包括专业模型）都没有实现联合去马赛克+降噪；基于 LibRaw + Bayer 域模型的技术计划见 **[docs/RAW_ROADMAP.md](docs/RAW_ROADMAP.md)**（尚未实现）。
  - **回退**：专业模型不可用 → 精细 → 标准；模型全部随 App 打包（App 体积增至约 61 MB），推理全部在本机，不联网。
  - **AI 强度**滑杆在「原图 ↔ 网络输出」之间混合（0 = 不生效，100 = 完整网络输出）。
  - 首次 AI 渲染需要加载模型并跑推理，通常要几秒；结果按「文档 + 渲染尺寸」缓存，之后拖动曝光/颜色/强度等滑杆都是毫秒级重混合，不会重复跑网络。
  - 导出时对全分辨率图像分块推理，所以 **45MP 大图导出会明显慢于快速模式**；批量处理同理。
  - 网络输出之后还有一道**很轻的引擎内清理**（少量亮度 + 彩色收敛，强度随 AI 强度缩放）：模型训练噪声分布与极端合成高感图略有差异，这一步用来去掉残留色斑/颗粒；它是 AI 模式的一部分，**快速模式不包含**这道清理。
  - 模型是**完全本地**的：推理走本机 Neural Engine/GPU，不联网、不上传照片。
  - 如果模型缺失或加载失败，会**自动回退到快速降噪**（并在界面提示 AI 不可用），不会让渲染失败。

### 色彩与光线
- **7 个内置预设**：Neutral、Clean、Punchy、Portrait、Landscape、Film、Mono。
- **Light**：Exposure、Contrast、Highlights、Shadows、Whites、Blacks、Clarity。
- **Colour**：Temp、Tint、Vibrance、Saturation，以及黑白转换开关。
- **Detail**：输出锐化的 Amount 与 Radius。
- 处理顺序经过设计：降噪 → 白平衡 → 单次平滑色调曲线 → 鲜艳度/饱和度 → 局部对比（Clarity）→ 黑白 → 最后锐化。

### 查看与对比
- **Before / Split / After** 三种对比模式（Before 显示未调整的原始像素）；Split 模式下的分割线可以拖动。
- RGB + 亮度直方图，带阴影/高光溢出百分比。
- 画布缩放与平移：触控板捏合、拖拽、双击在适应窗口与 2× 之间切换（按当前界面实现；缩放范围相对适应窗口，最高 400%）。

### 照片图库（默认首页）
- 没有打开照片时，主窗口就是「Recent Photos」图库：最近打开和导出的照片按 **今天 / 昨天 / 过去 7 天 / 过去 30 天 / 月份** 分组展示。
- 右上角可切换 **图标 / 列表 / 分栏 / 画廊** 四种浏览方式（类似 Finder），选择会记住。
- 每张卡片有缩略图、文件名、所在文件夹、分辨率与 RAW/RGB 标记；导出过的照片带 **EXPORTED** 徽章，原文件被移动/删除的带 **MISSING** 提示。
- 单击卡片回到编辑器继续编辑；右键可 Open / Show in Finder / Remove from Library；页脚可清空图库（Clear Library）。
- 多选打开（⇧⌘O）或把文件拖进窗口：**1 张 → 编辑器，多张 → 批量处理**。
- 图库索引与缩略图持久化在本机（见下文「存储位置」），重启 App 后仍在。

### 选片（批量处理之前）
- 首页「选片…」按钮或溢出菜单打开选片台：选择一个文件夹；当前导入该文件夹第一层的照片（JPEG/HEIC/TIFF/PNG 及常见 RAW）。
- 左侧大图预览、底部胶片条快速浏览；← / → 切换，空格下一张。
- 自动读取相机的对焦点（Sony MakerNote 的 FocusLocation/FocusFrameSize）：在照片上显示类似相机的对焦框；按 **F** 跳到对焦位置（2.5× 居中），**Esc** 回到适应窗口。没有对焦元数据的照片用 Vision 主体检测回退。
- **P** 标记 Pass、**X** 标记 Fail、**U** 清除；顶部可按全部 / Pass / Fail 过滤。
- Pass/Fail 标记按文件路径保存在本机；对焦框每次根据相机元数据或主体检测自动恢复。点「Pass 送去批量」只把通过的照片加入批量队列。

### 批量处理
- ⌘B 或首页的 Batch Process 按钮进入批量处理：用 Add Photos…、拖放，或启动时传入多个文件路径把照片加入队列。
- 统一选择预设、输出格式（JPEG/PNG/TIFF/HEIF）、质量、目标文件夹、文件名后缀，以及是否覆盖已有文件。
- 逐张顺序处理（一次只解码/渲染一张，控制 RAW 内存峰值），带进度与取消；单张文件损坏/不可读不会中断整批。
- 输出命名规则：`<原名><后缀>.<扩展名>`（默认后缀 `-PixBird`）。目标目录已有同名文件且未勾选覆盖时，自动编号为 `… 2.jpg`、`… 3.jpg`；后缀中的非法字符（`/`、`:` 等）会被清理，绝不会写到目标文件夹之外，也绝不会覆盖源文件。
- 处理完成后显示「N / M exported」摘要，并可直接在 Finder 中显示输出。
- 编辑器里的当前调色可以通过 **⇧⌘B（Batch Apply Current Look…）** 直接带进批量处理。

### 界面语言（English / 简体中文）
- **首次启动跟随系统语言**：中文系统默认进入简体中文，其他系统默认 English；之后可以在 **设置（⌘,）→ 界面语言**，或 **显示 → 界面语言** 菜单里随时切换。
- **切换立即生效**：不需要重启 App，当前窗口、菜单、错误提示、批量处理进度/摘要都会马上换成新语言。
- 选择会持久化在 `PixBird.language`；自动化/测试可用环境变量 `PIXBIRD_LANGUAGE=en|zh-Hans` 强制语言（优先级最高，且不会写入偏好）。
- 保持技术原文（不翻译）：文件名、文件夹路径、RAW / RGB / JPEG / HEIC / TIFF / PNG / JPG、百分比与尺寸数字、`-PixBird` 等后缀、相机 EXIF 字符串；命令行（CLI）输出固定为英文。
- 系统菜单栏项和设置窗口标题（“PixBird Settings”）由 macOS 提供，仍是英文——这是当前轻量本地化层的已知边界。

### 打开与导出
- 启动默认进入照片图库首页；拖放打开、⌘O 或点 Open 进入编辑器。支持 JPEG、HEIC、TIFF、PNG。
- ⇧⌘O（Open Photos…）多选：1 张进编辑器，多张直接进入批量处理。
- RAW 文件通过 macOS 的 `CIRAWFilter` 解码（支持哪些机型取决于系统 RAW 解码器）。
- 全分辨率导出 **JPEG / PNG / TIFF / HEIF**，sRGB，质量可调（JPEG/HEIF）。
- 导出为纯像素输出：方向已烘焙进像素，**不写入 EXIF / 相机元数据**。
- 打开和导出都会记录到照片图库（最近文件索引）。
- 深色原生界面，无 Electron、无网页壳。

### 无界面命令行
- `--selftest`：一条命令验证成像管线（预览、降噪、细节保留、直方图、滑杆极值、导出）。
- 单张无界面导出：`PixBird <photo> --export <out> --preset clean --format jpeg --quality 0.92`。
- 批量无界面导出：`PixBird --batch <输出目录> <photo...> [--preset clean] [--suffix -PixBird] [--overwrite]`，命名、冲突编号、后缀清理规则与 GUI 批量处理完全一致。
- CLI 与 GUI 走完全相同的渲染代码路径，方便自动化回归。

### 隐私
- 所有处理（包括 AI 降噪）都在本机完成，不联网、不上传任何照片。AI 模型随 App 一起打包，推理走本机 Neural Engine/GPU。

---

## 系统要求

| 项目 | 要求 |
| --- | --- |
| 系统 | macOS 14 Sonoma 或更新 |
| 芯片 | 当前构建为 Apple Silicon（arm64）；Intel 理论上可通过 Core Image 回退运行，但**未在 Intel 机器上验证** |
| 从源码构建 | 需要完整安装 **Xcode**（仅装 Command Line Tools 时 SwiftUI 宏不可用） |
| 磁盘 | App 约 61 MB（含 56 MB 专业模型）；构建缓存另计 |

> 为什么必须用 Xcode 而不是只装 CLT：项目使用 SwiftUI 的宏展开，Command Line Tools 自带的工具链缺少对应插件，`swift build` 会直接失败。仓库里的 `scripts/build.sh` 固定使用 Xcode 工具链。

---

## 构建

```bash
# 1) 构建 release 应用包：dist/PixBird.app（含图标、Info.plist、ad-hoc 签名）
./scripts/build_app.sh

# 2) 只想快速构建 debug 可执行文件（用于自检 / CLI）
./scripts/build.sh            # 产物：.build/out/Products/Debug/PixBird
```

可选：

```bash
./scripts/build_app.sh debug      # 用 debug 构建打包（暴露 PIXBIRD_UI_QA 测试钩子）
./scripts/build_app.sh --dmg      # 额外生成 dist/PixBird-<version>.dmg（hdiutil 可用时）
./scripts/build_app.sh --no-icon  # 不打包图标
```

构建脚本会：校验 `Resources/Info.plist`（`plutil -lint`）→ 拷贝可执行文件与 `AppIcon.icns` → 写入版本戳（版本号来自 Info.plist，当前 **1.2**；构建时间/配置见 `Contents/Resources/BuildInfo.txt`）→ 做 ad-hoc 签名并验证签名。

---

## 运行

```bash
open dist/PixBird.app
```

或者带照片启动：

```bash
./scripts/run_app.sh                                    # 照片图库（空）
./scripts/run_app.sh test-assets/generated/highiso.jpg  # 直接打开一张测试照片
./scripts/run_app.sh photo.jpg --shot .build/shots/open.png   # 启动并只截取 PixBird 窗口
```

### 首次启动（Gatekeeper）

- 在**构建它的这台 Mac 上**直接 `open dist/PixBird.app` 即可，本地 ad-hoc 签名不会被拦截。
- 如果 App 被移动到别的 Mac，或文件被加上了隔离属性，系统会提示“无法验证开发者”。此时：**右键点击 App → 打开**，或在终端执行：
  ```bash
  xattr -dr com.apple.quarantine dist/PixBird.app
  ```
- 这是本地构建版本，**没有** Developer ID 签名和 notarization，也不是 App Store 分发版本。
- 想“安装”的话，自己把 `dist/PixBird.app` 拖进 `/Applications` 即可（构建脚本不会、也不应该替你写到系统目录）。

---

## 使用指南

### 照片图库（首页）

1. 启动 PixBird：没有打开照片时显示照片图库，最近打开/导出的照片按日期分组排列。
2. 单击卡片回到编辑器继续编辑；右键可 Open / Show in Finder / Remove from Library；页脚 Clear Library 清空图库（缩略图一并删除）。
3. Open Photos…（⇧⌘O）一次选多张：1 张进编辑器，多张进批量处理。
4. 把 1 个文件拖进窗口 → 编辑器；拖入多个文件 → 批量处理队列。
5. 关闭当前照片（⌘W）或点 Photo Library（⌘L）回到图库。

### 编辑

1. **打开照片**：把文件拖进窗口，按 ⌘O，或从图库点开。
2. **套预设**：右侧调整栏顶部点击预设卡片。打开照片时默认是 **Neutral（真正的零调整，预览即原始像素）**；Clean 适合高感照片，Mono 会直接转黑白。Reset 也回到零调整。
3. **选降噪模式**：Denoise 面板顶部 **关闭 / 快速 / AI**。AI 模式下方是 **AI 强度**（默认 80）；首次切换要等模型推理完成（画布上有「AI denoising…」提示），之后调其他滑杆会复用缓存结果。
4. **调滑杆**：Denoise / Light / Colour / Detail 四组；双击滑杆归位（见界面提示），右侧数值实时更新。
5. **对比**：顶栏 Before / Split / After。Split 模式下拖动中间分隔线，适合检查降噪前后的细节差异。
6. **导出**：⌘E 或右上角 Export…，选格式与质量，保存。默认文件名为 `<原名>-PixBird.<扩展名>`，导出完成后会在 Finder 中显示。

### 界面语言

1. 打开 **设置（⌘,）→ 界面语言**，或在菜单 **显示 → 界面语言** 里选择 English / 简体中文；点选后立即生效。
2. 首次启动默认跟随 macOS 系统语言；之后记住你的选择（`PixBird.language`）。
3. 想临时用某种语言启动（例如测试截图）：`PIXBIRD_LANGUAGE=zh-Hans open dist/PixBird.app`。

### 批量处理

1. ⌘B（或首页 Batch Process）进入批量处理；Add Photos…、把多个文件拖进窗口、或带多个文件路径启动都能入队。
2. 右侧设置统一作用于整批：预设、格式、质量、目标文件夹（默认 Next to Originals）、文件名后缀、Overwrite existing files。
3. Start Batch 开始：逐张顺序处理，进度条显示当前文件；随时可 Cancel，已完成的输出会保留。
4. 结束后看摘要（例如 "3 of 3 exported"），Show in Finder 直接定位输出；失败的条目留在队列里并显示原因，可 Remove Finished 清掉。

### 键盘快捷键

| 快捷键 | 操作 |
| --- | --- |
| ⌘O | 打开照片 |
| ⇧⌘O | 打开多张照片（1 张进编辑器，多张进批量处理） |
| ⌘, | 设置（界面语言） |
| ⌘B | 批量处理 |
| ⇧⌘B | 用当前调色批量处理 |
| ⌘L | 照片图库 |
| ⌘1 | 回到编辑器 |
| ⌘E | 导出照片 |
| ⌘W | 关闭当前照片（回到图库） |
| ⇧⌘R | 重置所有调整 |
| ⌥⌘B | 切换黑白 |
| ⌘+ / ⌘− | 放大 / 缩小 |
| ⌘0 | 适应窗口 |
| 双击画面 | 在适应窗口与 2× 之间切换 |

---

## 命令行参考

可执行文件有两个等价入口：

```bash
# 打包后的 App 内部二进制
dist/PixBird.app/Contents/MacOS/PixBird
# 或 debug 构建
.build/out/Products/Debug/PixBird
```

### 用法

```text
PixBird <photo> [photo...]              打开照片；多个路径时进入批量处理界面（启动 GUI）
PixBird --open <photo>                  …显式写法
PixBird <photo> --export <out> [opts]   无界面渲染并导出，完成后退出
PixBird --batch <dir> <photo...> [opts] 无界面批量渲染并导出，完成后退出
PixBird --selftest                      运行成像管线自检，退出
PixBird --help                          显示帮助
```

### 批量导出选项

| 参数 | 取值 | 默认 | 说明 |
| --- | --- | --- | --- |
| `--preset <id>` | `neutral` `clean` `punchy` `portrait` `landscape` `film` `mono` | 单张 `neutral` / 批量 `clean` | 套用内置预设 |
| `--format <fmt>` | `jpeg` `png` `tiff` `heif` | 单张由 `--export` 扩展名推断 / 批量 `jpeg` | 导出格式 |
| `--quality <0..1>` | 0–1 | `0.92` | JPEG / HEIF 质量 |
| `--max <px>` | 像素 | `2400` | 交互预览最长边（**不影响导出分辨率**；`--batch` 忽略此参数） |
| `--denoise <mode>` | `fast` `neural` | 由预设决定（默认 `fast`） | 降噪引擎：快速或 AI 神经网络 |
| `--neural-strength <0..100>` | 0–100 | `80` | AI 降噪强度（原图 ↔ 网络输出混合比例） |
| `--neural-quality <q>` | `standard` `max` `pro` | `pro` | AI 模型：标准 / 精细 / 专业（专业不可用时自动回退到精细/标准） |
| `--no-denoise` | — | — | 关闭降噪 |
| `--nr <0..100>` | 0–100 | 预设值 | 直接覆盖亮度降噪 |
| `--chroma <0..100>` | 0–100 | 预设值 | 直接覆盖彩色降噪 |
| `--detail <0..100>` | 0–100 | 预设值 | 直接覆盖细节保留 |
| `--sharpen <0..100>` | 0–100 | 预设值 | 直接覆盖输出锐化 |
| `--suffix <text>` | 文本 | `-PixBird` | 批量输出文件名后缀（`/`、`:` 等非法字符会被清理） |
| `--overwrite` | — | — | 覆盖同名输出，而不是自动编号 |

### 示例

```bash
BIN=dist/PixBird.app/Contents/MacOS/PixBird

# 自检（17 项检查：9 项成像 + AI 标准/精细/专业模型与降噪检查，约 3–5 秒含模型加载）
$BIN --selftest

# 导出全分辨率 JPEG
$BIN test-assets/generated/highiso.jpg --export ~/Desktop/highiso-clean.jpg --preset clean

# 导出 HEIF，质量 0.8
$BIN test-assets/generated/daylight.jpg --export ~/Desktop/daylight.heic --format heif --quality 0.8

# 对比降噪开关（同样的输入和预设）
$BIN test-assets/generated/highiso.jpg --export /tmp/with-denoise.jpg --preset clean
$BIN test-assets/generated/highiso.jpg --export /tmp/no-denoise.jpg --preset clean --no-denoise

# 不用预设，直接给降噪/锐化参数（不做任何其他调整）
$BIN test-assets/generated/highiso.jpg --export /tmp/nr-only.jpg \
  --nr 80 --chroma 80 --detail 55 --sharpen 15

# AI 降噪（端侧 Core ML）：强度 80，全分辨率导出
$BIN test-assets/generated/highiso.jpg --export /tmp/highiso-ai.jpg \
  --preset clean --denoise neural --neural-strength 80

# AI max 精细模型（真实相机噪声校准训练，更慢、保留更多细节）
$BIN test-assets/generated/highiso.jpg --export /tmp/highiso-ai-max.jpg \
  --preset clean --denoise neural --neural-quality max --neural-strength 80

# AI 专业（NAFNet-SIDD，默认质量；真实野生动物 RAW 的毛发细节更好，导出更慢）
$BIN /path/to/DSC09286.ARW --export /tmp/wildlife-pro.jpg \
  --preset clean --denoise neural --neural-quality pro --neural-strength 80

# RAW 也能用 AI 模式；AI 模式下解码器不再预先降噪
$BIN /path/to/photo.ARW --export /tmp/raw-ai.jpg \
  --preset clean --denoise neural --neural-quality max

# 对比 AI / 快速 / 无降噪
$BIN test-assets/generated/highiso.jpg --export /tmp/highiso-ai.jpg  --preset clean --denoise neural
$BIN test-assets/generated/highiso.jpg --export /tmp/highiso-fast.jpg --preset clean --denoise fast
$BIN test-assets/generated/highiso.jpg --export /tmp/highiso-off.jpg  --preset clean --no-denoise

# 批量导出到一个目录：默认 Clean 预设、JPEG、后缀 -PixBird
$BIN --batch /tmp/batch-out test-assets/generated/daylight.jpg \
  test-assets/generated/highiso.jpg test-assets/generated/lowlight.jpg --preset clean
# → /tmp/batch-out/daylight-PixBird.jpg …

# 目标目录已有同名文件：不加 --overwrite 会自动编号 "-PixBird 2.jpg"；
# 加 --overwrite 则覆盖原输出。后缀里的非法字符会被清理：
$BIN --batch /tmp/batch-out test-assets/generated/daylight.jpg --suffix '/bad:name'
# → /tmp/batch-out/daylightbadname.jpg

# 批量导出 PNG
$BIN --batch /tmp/batch-out test-assets/generated/*.jpg --format png

# 批量导出 HEIF，质量 0.8
$BIN --batch /tmp/batch-out test-assets/generated/*.jpg --format heif --quality 0.8
```

退出码：`0` 成功；`1` 失败（文件不存在、格式不支持、渲染/写入失败等），错误信息写到 stderr。`--batch` 在任一文件失败或被取消时也返回 `1`。缺失/不可读的输入按**单个文件**隔离处理：该文件记一条失败（例如 `FAIL missing.jpg: "missing.jpg" could not be found.`），队列里其余文件照常导出，最后汇总 `exported N / failed M` 并以 `1` 退出。

---

## 架构

```text
Sources/PixBird/
├── App/
│   ├── PixBirdApp.swift      # @main；菜单/快捷键；无参数调用 GUI，CLI 调用在进入 AppKit 前退出
│   ├── CLI.swift             # 参数解析、--selftest、单张导出、--batch、--help
│   ├── AppState.swift        # 路由（图库/编辑器/批量）、编辑状态、最近文件、导出、拖放
│   ├── AppPaths.swift        # Application Support 路径 + PIXBIRD_STATE_DIR 覆盖
│   ├── Localization.swift    # AppLanguage(en/zh-Hans)、L.t/L.f、CoreStrings 表、预设本地化
│   ├── RecentStore.swift     # 图库索引：持久化、按日期分组、缩略图关联、删除/清空
│   ├── ThumbnailCache.swift  # 图库缩略图（JPEG 持久化）与批量队列缩略图
│   ├── BatchModel.swift      # 批量队列状态机：进度、取消、摘要、设置持久化
│   ├── Environment.swift     # AppState / ProcessingEngine 单例注入
│   └── Diagnostics.swift     # 合成高 ISO 测试片 + 17 项自检（9 成像 + 8 项 AI 模型/降噪检查）
├── Resources/
│   ├── NeuralDenoiser.mlmodelc    # 标准 Core ML 模型（mlprogram，约 43k 参数）
│   ├── NeuralDenoiserMax.mlmodelc # 精细 AI max 模型（真实相机噪声校准训练）
│   └── NeuralDenoiserPro.mlmodelc # 专业 NAFNet-SIDD 模型（56 MB，MIT；见 docs/THIRD_PARTY.md）
├── Core/
│   ├── Adjustments.swift     # 可序列化的编辑状态、7 个预设、对比模式、导出格式
│   ├── BatchSettings.swift   # 批量输出设置（预设/格式/质量/目标目录/后缀/覆盖）+ 持久化
│   ├── BatchProcessor.swift  # UI 无关的顺序批量渲染、冲突编号、错误隔离、取消
│   ├── NeuralDenoiser.swift  # 端侧 Core ML 降噪：标准/Max/Pro 三模型、512 分块 + 羽化混合、加载与回退
│   ├── NeuralDenoiseCache.swift # 神经网络结果 LRU 缓存（按文档 + 尺寸，限制内存）
│   ├── PhotoDocument.swift   # 元数据、方向、预览基图（≤2200px）、惰性全分辨率解码、RAW 判定
│   ├── RAWSupport.swift      # CIRAWFilter：缓存预览解码 + 全分辨率解码
│   ├── ProcessingEngine.swift# 渲染编排：预览 / 导出 / 直方图
│   ├── ImagePipeline.swift   # 创意阶段顺序：降噪→白平衡→色调曲线→颜色→Clarity→黑白→锐化
│   ├── ToneCurveBuilder.swift# 单次 CIColorCurves LUT，避免多级滤镜叠加
│   ├── DenoiseFilter.swift   # 运行时编译的 Metal 内核（双边降噪 / Clarity / 锐化）+ CI 回退
│   └── HistogramData.swift   # RGB + 亮度直方图数据
└── UI/
    ├── ContentView.swift     # 路由：图库 / 批量 / 编辑器；全局拖放、错误提示、QA 钩子
    ├── Theme.swift           # 深色设计令牌（颜色、字体、间距）
    ├── Library/              # HomeView、LibraryHeader、RecentSection、HomeCard、LibraryEmptyState、LibraryFooter（+ LibraryStrings 表）
    ├── Batch/                # BatchView、BatchQueueRow、BatchSettingsPanel、BatchRunFooter、BatchEmptyState（+ BatchStrings 表）
    ├── Settings/             # SettingsView（⌘, 界面语言）
    ├── Components/           # TopBar、CanvasView、EmptyStateView、ExportSheet、HistogramView、PBSliderRow、AIMaxQualityRow
    ├── Panels/               # AdjustmentRail、PresetGrid（+ EditorStrings 表，顶层 EditorStrings.swift）
```

**渲染流程**：交互预览与最终导出走同一条 `ProcessingEngine` → `ImagePipeline` 代码路径，只是输入分辨率不同。预览使用照片的预览基图（RAW 使用 `CIRAWFilter` 的缓存预览），最长边约 2400 px；导出则解码全分辨率图像后重新运行同一管线，所以所见即所得。

**色彩**：工作空间与输出均为 sRGB，8-bit RGBA。所有滤镜在 sRGB 编码域计算——这正是感知噪点阈值和锐化应该工作的域。

**RAW**：通过 `CIRAWFilter` 解码；如果解码器支持，白平衡/降噪/锐化参数会被映射进 RAW 解码器，避免二次处理。

**AI 降噪**：AI 模式在**去马赛克之后、白平衡/色调/颜色之前**运行——它是后去马赛克降噪，而不是 DxO 那种联合去马赛克+降噪（平台限制与 LibRaw 计划见 [docs/RAW_ROADMAP.md](docs/RAW_ROADMAP.md)）。`NeuralDenoiser` 独立加载**标准**与 **AI max** 两个 Core ML 模型（各自可用性、`--neural-quality`/UI 开关选择；Max 缺失时回退标准），从模型描述读取 512×512 分块尺寸，按羽化权重分块推理（内存里只保留一行 band 的累加器，导出大图也保持有界内存）；`NeuralDenoiseCache` 以「文档 + 渲染像素尺寸 + 模型身份」为键做 LRU 缓存，所以拖动色调/颜色/强度滑杆或切换 Max 不会互相污染缓存。**RAW 感知**：AI 模式下 `RAWSupport` 不再把快速降噪/细节/锐化参数映射进 `CIRAWFilter`，网络拿到的是解码器未预先降噪的去马赛克图像（快速模式保持旧行为）。网络输出后会再走一道轻量的引擎内清理（`colourCleanup`：小幅亮度 + 彩色收敛，随 AI 强度缩放；这是 AI 模式的一部分，快速模式不经过它）。`ProcessingEngine.prepare(for:)` 换照片时清缓存；模型缺失/推理失败时回退到快速降噪。

**图库与批量**：`RecentStore` 把索引（`library.json`）和缩略图（`thumbnails/`）写进本机 Application Support；`BatchProcessor` 是与 UI 无关的纯 Core 类型，GUI 与 `--batch` CLI 共用它，所以两条路径的输出命名/失败隔离行为一致。批量处理逐张渲染，每张处理完立即释放解码缓存，避免多张 RAW 同时驻留内存。

**本地化**：`Core/Localization.swift` 提供极简的 `L.t(key)` / `L.f(key, args…)`（`String(format:)` + 当前语言 locale）和四张按领域拆分的字符串表（Core / Library / Batch / Editor）。`AppState.language` 是 `@Published`，切换时更新 `L` 并触发视图重绘，所以不需要重启；视图在渲染时通过 `L.t` 取值，落回 key 本身（缺少翻译时屏幕上是可发现的 key，而不是崩溃）。日期分组、预设名/说明、批量摘要与错误、面板/菜单/设置都已接入；文件名、路径、RAW/JPEG 等技术串保持原文。

### 存储位置（图库状态）

- 默认目录：`~/Library/Application Support/PixBird/`
  - `library.json`：最近打开/导出的照片索引（最多 150 条；含路径、文件名、尺寸、RAW 标记、打开次数、最后打开/导出时间、缩略图文件名）。
  - `thumbnails/thumb-<hash>.jpg`：图库缩略图（约 520 px 长边，JPEG）。
- 环境变量 `PIXBIRD_STATE_DIR` 可以把上述状态重定向到任意目录；自动化测试用它把状态隔离在仓库内的 `.build/qa-state`，不会读写真实用户图库。
- 图库只记录「打开 / 导出」两类事件，不写侧车文件，也不保存调整参数。

---

## 性能

测试机：Apple M5（10 核）/ 32 GB 内存 / macOS 14+ 测试环境。以下为 `--selftest` 与 CLI 实测：

| 场景（Apple M5，最终构建实测） | 实测 |
| --- | --- |
| `--selftest` 全部 17 项检查（release 构建，含 3 个 AI 模型加载） | ≈ 4.6–5.2 s |
| 中性 JPEG 导出（无 GPU 内核调用） | ≈ 0.15–0.2 s |
| Clean 预设 JPEG 导出（降噪 + 锐化，全新进程含首次 Metal 内核编译） | ≈ 0.6–0.7 s |
| Clean 预设 PNG / TIFF / HEIF 导出 | ≈ 0.6–0.8 s |
| 无界面批量导出 3 张 3840×2160 JPEG（Clean，单进程） | ≈ 0.9 s |
| 无界面批量导出 8 张 3840×2160 JPEG（Clean） | ≈ 1.8 s |
| 无界面批量导出 8 张 3840×2160 JPEG（Neutral） | ≈ 1.1 s |
| AI 降噪全分辨率导出（标准模型，1 张 3840×2160 JPEG，Clean，release 构建） | ≈ 0.9 s |
| AI max 全分辨率导出（8.3 MP JPEG，release 构建） | ≈ 1.0 s（debug ≈ 1.2 s） |
| AI max 全分辨率导出（32.7 MP RAW → JPEG，release 构建） | ≈ 2.8 s |
| AI 专业全分辨率导出（8.3 MP JPEG，release 构建） | ≈ 5.6 s |
| AI 专业全分辨率导出（32.7 MP RAW → JPEG，release 构建） | ≈ 15.5 s |
| AI 专业首次预览（模型加载 + 第一帧，约 1600–2400 px；之后滑杆改动走缓存） | ≈ 1 s 内 |
| AI 降噪批量导出 2 张 3840×2160 JPEG（release 构建） | ≈ 1.1 s |
| AI 降噪预览级推理（1600 px，release 构建） | ≈ 0.07–0.1 s |
| AI 首次渲染（加载模型 + 第一帧推理，release 构建） | ≈ 0.3–0.5 s（之后滑杆改动走缓存，毫秒级） |
| AI 降噪全分辨率导出（debug 构建，脚本验证用） | ≈ 0.9–1.1 s |
| 自检中的降噪首帧（含 Metal 内核编译） | ≈ 0.3 s |
| 自检中的中性预览 | ≈ 8 ms |

交互预览经过防抖（40 ms）与后台渲染，拖动滑杆时只渲染最终位置；直方图在 640 px 的缩略图上统计，避免阻塞主线程。

---

## 验证

仓库自带三层验证，全部可一条命令运行：

```bash
# 1) 成像自检（17 项检查，含 AI 标准/精细/专业模型）
dist/PixBird.app/Contents/MacOS/PixBird --selftest

# 2) 无界面综合验证（134 项检查）：构建、3 张测试图 × 4 格式 × 3 预设导出、
#    批量 CLI 矩阵（命名/冲突编号/覆盖/后缀清理/多格式/缺失文件）、
#    图库持久化（PIXBIRD_STATE_DIR）、本地化完整性（键覆盖/重复/空串/中文覆盖）
#    + PIXBIRD_LANGUAGE 启动冒烟、AI 降噪（标准/Max 双模型产物与差异性、神经网络导出质量
#    vs 快速/无降噪、AI max 过平滑保护、AI 专业（NAFNet）模型/质量/接缝/回退、CLI 回退、批量神经）
#    以及真实 RAW 样本冒烟
#    （.build/raw/samples 存在时跑 ARW/ORF × off/fast/neural/max，缺样本时 SKIP）、
#    CLI 契约、App 包结构/签名。失败时以非 0 退出。
./scripts/verify.sh

# 3) GUI 冒烟（74 项检查）：真实启动 App，只截取 PixBird 窗口，
#    覆盖 照片 / Split / 图库空 / 图库有最近照片 / 批量队列/完成 / Settings 窗口，
#    中文界面的 编辑器 / 图库 / 批量队列 / 运行时切换，以及 AI 降噪三档质量（标准/精细/专业，英/中 + 最小窗口）等状态
./scripts/test_gui.sh
```

测试素材由 `scripts/make_test_assets.py` 从本机自带的 Sonoma Horizon 壁纸生成（干净照片、模拟 ISO 12800、暗光、1:1 细节裁切、24 色卡），放在 `test-assets/generated/`（已加入 `.gitignore`，生成脚本本身提交在仓库里）。

更详细的检查项、预期输出和故障排查见 **[docs/TESTING.md](docs/TESTING.md)**；AI 模型的训练数据、真实相机噪声校准、环境、复现步骤与质量限制见 **[docs/TRAINING.md](docs/TRAINING.md)**；专业模型的第三方许可与来源见 **[docs/THIRD_PARTY.md](docs/THIRD_PARTY.md)**；RAW 域（联合去马赛克）的平台限制与 LibRaw 计划见 **[docs/RAW_ROADMAP.md](docs/RAW_ROADMAP.md)**（当前未实现）。

---

## 已知限制

PixBird 是聚焦的、诚实的原型，当前版本**不包含**：

- ❌ 裁剪、旋转、镜头校正、透视校正、去污点
- ❌ AI 降噪仍**不是 DxO DeepPRIME**：标准/精细是小型自训练网络，专业模型虽是成熟 NAFNet-SIDD，但它是**通用真实世界 SIDD 模型、不是鸟类/野生动物专用模型**，在极端高感 RAW 上未必达到 DeepPRIME/DeepPRIME XD 的水平
- ❌ 专业模型来自 SIDD（多为手机真实噪声）训练：与某些相机传感器的噪声分布仍有差距；它对毛发/羽毛细节更好，但并不保证所有相机/ISO 都更优
- ❌ 专业模型让 App 体积增加到约 61 MB（+56 MB 模型），全分辨率导出明显更慢（32.7MP RAW 约十几秒；标准模型仍是最快选项）
- ❌ AI 降噪是**后去马赛克**降噪（Core Image 先解码 RAW，再跑网络），**不是**联合去马赛克+降噪：macOS 不暴露 RAW Bayer 数据；joint-demosaic 计划见 docs/RAW_ROADMAP.md，尚未实现
- ❌ AI 模式只用一个强度滑杆（不再暴露亮度/彩色噪点滑杆）；**AI max 比标准模型更慢**，45MP 全分辨率导出会明显慢于快速模式
- ❌ RAW 噪声校准用的 CC0 样本（raw.pixls.us，来自 Sony A7V / Olympus E-P5 等）体积大、**不随仓库分发**，只用于训练/校准与本地验证
- ❌ 批量处理不支持"每张照片不同参数"：一批共用同一套设置，也不能暂停/续跑（只能取消）
- ❌ 批量处理逐张顺序执行（不并行），完成后不会自动打开输出
- ❌ 侧车文件、编辑历史、撤销/重做栈（`Adjustments` 可序列化，但当前不会持久化）
- ❌ 相册/堆栈管理：图库只是最近打开/导出的平铺列表，不扫描文件夹
- ❌ 图库不会自动发现被移动/删除的文件：条目会显示 MISSING，直到手动 Remove
- ❌ 宽色域 / 16-bit / 自定义 ICC 导出（当前统一 sRGB 8-bit）
- ❌ EXIF / 相机元数据保留：导出文件不含原始 EXIF（光圈、快门、ISO、镜头等），方向已在像素中烘焙
- ❌ 全分辨率像素级检视：交互预览最长边约 2400 px，放大看到的是预览渲染结果，界面上的“100%”是相对适应窗口的缩放比例而不是像素 1:1；**导出仍是全分辨率**
- ❌ 镜头配置文件、机内降噪参数编辑、HDR 合成
- ❌ 自动更新、公证与 Developer ID 签名（本地 ad-hoc 构建）
- ❌ 界面语言只有 English / 简体中文；系统菜单栏与设置窗口标题仍是英文（由 macOS 提供）

其他说明：

- RAW 支持完全依赖 macOS 的 RAW 解码能力：不同系统版本/机型支持的文件不同；自动化测试没有覆盖真实 RAW 样本。
- Metal 内核需要设备支持动态库；不支持时回退到 Core Image 实现（未在 Intel 机器上实测）。
- 单窗口：编辑器一次只打开一张照片；从 Finder 一次打开多张会进入批量处理。重复打开同一张照片会复用同一个窗口（⌘W 关闭当前照片回到图库）。
- 中文界面里文件名、文件夹路径、相机 EXIF 字符串、技术格式名（RAW/JPEG/HEIC/…）与数字仍显示原文；命令行输出固定英文。
- 设置窗口标题（“PixBird Settings”）由系统根据 App 名称生成，未本地化。

---

## 路线图

- 裁剪 / 旋转 / 镜头校正
- 侧车文件 + 编辑历史 / 撤销重做
- 更大/更强的 AI 降噪模型（同一 mlprogram 契约即可替换）
- RAW 联合去马赛克+降噪（LibRaw + Bayer 域模型，见 docs/RAW_ROADMAP.md；当前未实现）
- 批量处理的每张独立参数、暂停/续跑、并发处理
- 全分辨率 100% 检视（按需解码瓦片）
- 宽色域与 16-bit 导出
- RAW 解码选项（降噪/锐化映射开关）
- 更多界面语言（当前 English / 简体中文）
- 签名 / 公证 / 自动更新（如果走向分发）

---

## 目录结构

```text
PixBird/
├── Package.swift
├── Resources/            # Info.plist、AppIcon.icns、源尺寸图标
├── Sources/PixBird/      # App / Core / UI
├── tools/                # AI 降噪模型训练脚本（docs/TRAINING.md）
├── scripts/              # 构建、图标、测试素材、验证、截图
├── docs/                 # TESTING.md、TRAINING.md（模型训练）、RAW_ROADMAP.md（RAW 域计划）、THIRD_PARTY.md（第三方模型许可）等
├── test-assets/          # 测试素材生成脚本（生成结果 gitignored）
├── dist/                 # 构建产物 PixBird.app（gitignored）
└── .build/               # SwiftPM 构建目录、截图、日志（gitignored）
```

英文版说明：[README.en.md](README.en.md)
