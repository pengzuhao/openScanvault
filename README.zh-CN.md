# ScanVault

**100% 离线、开源的原生 iOS 17+ 文档扫描器、多语言 OCR 引擎与无水印可检索 PDF 文档库。**

[English](README.md) | 简体中文

[![iOS 17+](https://img.shields.io/badge/iOS-17%2B-007AFF?style=flat-square&logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://www.swift.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-2EA44F?style=flat-square)](LICENSE)

---

## 为什么选择 ScanVault？

市面上的商业扫描应用常将多页 PDF 导出、去除水印、文字识别等基础能力锁在订阅付费墙后，同时会把身份证、合同、发票等敏感文件上传至第三方云端。

**ScanVault** 完全基于苹果原生框架（`VisionKit`、`Vision`、`CoreImage`、`CoreText`、`PDFKit`、`LocalAuthentication`、`SwiftUI`）打造，所有处理均在设备本地完成：

- **零订阅、零云端、零水印** — 无需注册账号，无遥测统计，无网络请求，导出的 PDF 绝不附加任何水印或广告页脚。
- **原生扫描与四角透视矫正** — 封装 `VNDocumentCameraViewController` 实现多页自动切边扫描（并提供 `PhotosPicker` 相册导入回退），同时支持 `VNDetectRectanglesRequest` 自动四角识别与拖拽微调。
- **无损 CoreImage 文档增强** — 原始扫描 JPEG 仅写入磁盘一次，四角透视矫正、归一化裁剪、90° 旋转与 4 种文档滤镜（原图、锐利黑白、清晰灰度、增强对比）以轻量元数据保存并动态渲染。
- **离线多语言 OCR 与可检索 PDF** — 基于 Apple `Vision` 本地识别简体中文（`zh-Hans`）、繁体中文（`zh-Hant`）与英文（`en-US`），并通过 `CoreText` 将不可见可选文字层（`3 Tr`）精准嵌入导出的 PDF 中。
- **生物识别保险箱锁与防窥模糊** — 内置 `VaultLockManager`，支持 Face ID / Touch ID / Optic ID 与设备密码兜底解锁，并在 iOS 多任务切换器中自动模糊敏感页面。
- **清晰的 Swift 6 模块化核心** — 核心业务全部位于 `Packages/ScanVaultCore`（支持 iOS 17+ / macOS 14+），无需启动模拟器即可通过 `swift test` 完整运行单元测试。

---

## 系统架构

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/scanvault-architecture.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/scanvault-architecture.light.png">
  <img alt="ScanVault 系统架构图" src="docs/architecture/scanvault-architecture.light.png" width="100%">
</picture>

> 交互浏览：[交互式 HTML](docs/architecture/scanvault-architecture.html) · [亮色 SVG](docs/architecture/scanvault-architecture.light.svg) · [暗色 SVG](docs/architecture/scanvault-architecture.dark.svg)

**一眼看懂**

- **清晰双层解耦**：`ScanVaultApp` 专注 SwiftUI 界面、`@MainActor @Observable` 状态编排（`VaultViewModel`）、相机/相册采集与系统分享；`Packages/ScanVaultCore` 承载所有跨平台核心引擎，零 UIKit 耦合。
- **Actor 隔离的原子持久化**：`VaultStore` 通过 `.atomic` 原子写入维护 `vault.json` 与原始页图（`pages/<document-uuid>/<page-uuid>.jpg`），确保透视四边形、裁剪、旋转、滤镜及 OCR 文本块全程无损。
- **端侧隐私防线**：`VaultLockManager` 监听 SwiftUI `ScenePhase` 生命周期，在进入 `.inactive`/`.background` 时即时展示模糊遮罩，并在回切前台时要求 `LocalAuthentication` 鉴权。

---

## 核心工作流

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/scanvault-workflow.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/scanvault-workflow.light.png">
  <img alt="ScanVault 核心工作流" src="docs/architecture/scanvault-workflow.light.png" width="100%">
</picture>

> 交互浏览：[交互式 HTML](docs/architecture/scanvault-workflow.html) · [亮色 SVG](docs/architecture/scanvault-workflow.light.svg) · [暗色 SVG](docs/architecture/scanvault-workflow.dark.svg)

1. **采集与原子落盘**：通过 `DocumentCameraView`（`VNDocumentCameraViewController`）连续扫描纸质文档，或使用 `PhotosPicker` 一次导入最多 20 张照片；`VaultStore` 将原始 JPEG 原子写入本地沙盒目录。
2. **四角透视与 CoreImage 增强**：`PerspectiveDetector`（`VNDetectRectanglesRequest`）检测纸张边界，`PerspectiveQuad` 校验凸四边形合法性后，由 `DocumentEnhancer` 依次执行 `CIPerspectiveCorrection`、归一化 `CropRect` 裁剪、90° 顺时针旋转与文档滤镜增强。
3. **离线 Vision OCR 识别**：`OCRService` 在后台线程（`Task.detached`）调用 `.accurate` 精度与语言纠错的 `VNRecognizeTextRequest`，离线识别 `zh-Hans`、`zh-Hant` 与 `en-US`，输出全文与带归一化坐标的 `OCRTextBlock` 列表。
4. **本地索引与全文检索**：`VaultStore` 将 OCR 文本、文字块坐标与文件夹、标签、备注一起持久化；`SearchIndex` 执行大小写/变音符/全半角归一化，按权重排序返回命中页码与上下文摘要。
5. **无水印可检索 PDF 导出**：`PDFGenerator` 在 `autoreleasepool` 中逐页渲染图像，利用 `CoreText` 在图像对应位置绘制不可见 OCR 文字层，经 `PDFKit` 校验有效页数后通过 `ShareSheetView`（`UIActivityViewController`）导出分享。

---

## 核心能力

### CoreImage 文档增强预设（`DocumentEnhancer`）

| 预设名称 | 枚举值 | 处理管线 | 适用场景 |
| --- | --- | --- | --- |
| **原图（Original）** | `.original` | 仅执行透视矫正、裁剪与旋转 | 证件原件、彩色印章、原始归档 |
| **锐利黑白（Crisp B&W）** | `.crispBW` | 去色、高对比、`+0.35 EV` 曝光、S 曲线 `CIToneCurve`、`CIUnsharpMask` 锐化 | 黑白合同、印刷正文、笔记纸张 |
| **清晰灰度（Grayscale）** | `.grayscale` | 均衡去色灰度（对比度 `1.18`、亮度 `0.03`）+ `CIUnsharpMask` 锐化 | 灰度表格、带浅色底纹的单据 |
| **增强对比（Contrast Boost）** | `.contrastBoost` | `CIHighlightShadowAdjust` 阴影提亮 + 保色对比度增强 + `CIUnsharpMask` 锐化 | 彩色发票、白板、彩印表单（新扫描默认） |

### 导出、OCR、检索与安全能力一览

| 能力维度 | 核心组件 | 关键规格 |
| --- | --- | --- |
| **PDF 页面规格** | `PDFGenerator`（`PDFPageSize`） | 支持 `.a4`（595.28 × 841.89 pt）、`.usLetter`（612 × 792 pt）、`.fitToImage`，自动适配横竖屏媒体框 |
| **可检索 PDF 文字层** | `CoreText` + `CGContext` | 采用 PDF 不可见文字渲染模式（`3 Tr`）按自然阅读顺序排版，支持「文件」/ 预览 / 聚焦检索与复制 |
| **离线 OCR 语言** | `OCRService`（`VNRecognizeTextRequest`） | 默认支持 `["zh-Hans", "zh-Hant", "en-US"]`，自动与当前系统支持语言取交集 |
| **全文检索权重** | `SearchIndex` | 标题精确匹配（`10.0`）> 标签精确匹配（`8.0`）> 标题子串（`6.0`）> 标签子串（`4.5`）> OCR 正文（`3.5`）> 文件夹（`3.0`）> 备注（`2.5`） |
| **保险箱安全** | `VaultLockManager` | 支持 Face ID / Touch ID / Optic ID 与设备密码兜底；支持冷启动锁定、切后台自动上锁与多任务切换模糊防窥 |

---

## 快速开始

### 环境要求

- **macOS** 与 **Xcode 16+**（Swift 6.0 工具链与 iOS 17+ SDK）
- **iOS 17.0+** 真机（或使用 iOS 模拟器体验相册导入、编辑、OCR 与 PDF 导出）

### 构建与测试命令

```bash
# 运行 ScanVaultCore Swift 6 单元测试（存储、透视矫正、CoreImage 滤镜、OCR、检索、PDF、生物识别锁）
make test

# 编译 ScanVault iOS 模拟器目标（免签名，且将编译告警视为错误）
make build-sim

# 清理本地构建产物（.build 与 Packages/ScanVaultCore/.build）
make clean
```

### 在真机上运行

1. 使用 Xcode 打开 `ScanVault.xcodeproj`。
2. 选中 **ScanVault** Target，在 **Signing & Capabilities** 中选择你的 Apple Developer Team。
3. 连接 iPhone 或 iPad，按下 **Run**（`⌘R`）即可安装运行。

### iOS 权限说明（`ScanVaultApp/Info.plist`）

| 权限键 | 用途说明 | 离线与回退行为 |
| --- | --- | --- |
| `NSCameraUsageDescription` | 调用 `VNDocumentCameraViewController` 进行纸张边缘检测与多页扫描 | 模拟器无相机时自动提示并回退至相册导入 |
| `NSPhotoLibraryUsageDescription` | 通过 `PhotosPicker` 导入已有图片进行增强、OCR 与 PDF 生成 | 仅读取用户主动勾选的图片 |
| `NSFaceIDUsageDescription` | 通过 `LocalAuthentication` 启用可选的生物识别保险箱锁 | 自动支持设备密码兜底，所有校验仅在设备端完成 |

---

## 项目结构

```text
openScanvault/
├── Makefile                              # test、build-sim、clean 构建与测试入口
├── ScanVault.xcodeproj/                  # 原生 iOS 17+ Xcode 工程
├── Packages/
│   └── ScanVaultCore/                    # 跨平台 Swift 6 核心包（iOS 17+ / macOS 14+）
│       ├── Package.swift
│       ├── Sources/ScanVaultCore/
│       │   ├── Imaging/                  # DocumentEnhancer、PerspectiveDetector、ImageCodec
│       │   ├── Models/                   # ScannedDocument、ScannedPage、PerspectiveQuad、CropRect、OCRTextBlock、VaultFolder
│       │   ├── OCR/                      # OCRService（Apple Vision 离线识别）
│       │   ├── PDF/                      # PDFGenerator（CoreGraphics + CoreText + PDFKit）
│       │   ├── Search/                   # SearchIndex（多词加权全文检索与摘要）
│       │   ├── Security/                 # VaultLockManager（LocalAuthentication + 防窥模糊）
│       │   └── Storage/                  # VaultStore actor（vault.json 与页图原子读写）
│       └── Tests/ScanVaultCoreTests/     # 可通过 swift test 独立运行的单元测试集
├── ScanVaultApp/                         # 原生 iOS 17+ SwiftUI 应用层
│   ├── Info.plist                        # 相机、相册与 Face ID 权限声明
│   ├── ScanVaultApp.swift                # 应用入口、场景切换锁定与隐私模糊层
│   ├── ViewModels/VaultViewModel.swift   # @MainActor @Observable 状态与业务协调器
│   ├── Views/                            # VaultHomeView、DocumentCameraView、DocumentDetailView、PageEditorView、PerspectiveQuadOverlayView、OCRTextSheetView、FolderListView、ShareSheetView、VaultLockOverlayView
│   └── Utilities/UIImage+ScanVault.swift
├── docs/
│   ├── SPEC.md                           # 详细技术架构说明
│   └── architecture/                     # Archify 交互式 HTML 与亮/暗色 PNG、SVG 架构图
├── .github/                              # Issue 表单与 Pull Request 模板
├── CONTRIBUTING.md
├── SECURITY.md
└── LICENSE
```

---

## 文档、贡献与安全

- **[技术架构说明](docs/SPEC.md)** — 模块边界、磁盘目录结构、CoreImage 滤镜参数、PDF 排版与检索归一化细节。
- **[贡献指南](CONTRIBUTING.md)** — Swift 6 并发约定、本地测试构建流程与 PR 检查清单。
- **[安全策略](SECURITY.md)** — 离线隐私威胁模型、存储与生物识别锁边界说明及漏洞反馈方式。
- **[开源许可证](LICENSE)** — 基于 MIT 许可证开源。
