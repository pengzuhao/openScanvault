# ScanVault

**100% 离线、开源（MIT）的原生 iOS 17+ 文档扫描、文字识别与无水印 PDF 文档库。**

面向隐私保护、零订阅费的 CamScanner（扫描全能王）/ Scanner Pro 替代方案，完全基于苹果原生框架（`VisionKit`、`Vision`、`CoreImage`、`PDFKit`、`SwiftUI`）构建。无需注册账号、不上传云端、无广告、无水印。

[English README](README.md) · [技术架构说明](docs/SPEC.md)

## 核心特性

- **原生边缘检测扫描**：封装 `VNDocumentCameraViewController`，实现实时纸张边缘检测、自动透视矫正与多页连续扫描；同时内置 `PhotosPicker` 相册导入回退，方便导入已有照片或在模拟器中体验。
- **CoreImage 文档增强管线**：
  - **原图（Original）** — 保留原始画面。
  - **锐利黑白（Crisp B&W）** — 去色 + S 曲线色调映射 + 锐化，提亮纸面底色并加深文字笔迹。
  - **清晰灰度（Grayscale）** — 均衡灰度与适度对比度增强。
  - **增强对比（Contrast Boost）** — 保留色彩，提升阴影/高光细节与清晰度，适合彩色单据与白板。
  - 支持无损归一化裁剪（`CropRect`）和 90° 顺时针旋转。
- **100% 离线多语言 OCR**：基于 Apple `Vision`（`VNRecognizeTextRequest`），默认支持简体中文（`zh-Hans`）、繁体中文（`zh-Hant`）与英文（`en-US`），支持单页或整份文档一键复制。
- **无水印多页 PDF 导出**：完全本地生成干净的多页 PDF（支持 A4、US Letter、按原图尺寸自适应），自动匹配横竖屏方向，零水印，支持通过系统分享面板保存至「文件」或隔空投送。
- **文件夹分类与全文检索**：支持文件夹与标签管理、多页拖拽排序，以及跨标题、标签、文件夹、备注与每页 OCR 正文的离线全文检索与摘要预览。

## 项目结构

- **`Packages/ScanVaultCore`**：纯 Swift 6 核心包（支持 iOS 17+ / macOS 14+），包含数据模型、`VaultStore`（JSON + FileManager 持久化）、`DocumentEnhancer`（CoreImage）、`PDFGenerator`（CoreGraphics + PDFKit）、`OCRService`（Vision）和 `SearchIndex`（全文搜索索引），可通过 `swift test` 独立测试。
- **`ScanVaultApp`**：原生 iOS 17+ SwiftUI 应用（`ScanVault.xcodeproj`），依赖 `ScanVaultCore`，提供扫描、编辑、OCR、目录管理与 PDF 分享界面。

## 快速开始

```bash
# 运行 ScanVaultCore Swift 6 单元测试（存储、检索、CoreImage 滤镜、PDF 生成、Vision OCR）
make test

# 编译 iOS Simulator 应用目标（免签名）
make build-sim

# 清理构建产物
make clean
```

如需在真机上运行，请在 Xcode 中打开 `ScanVault.xcodeproj`，在 **Signing & Capabilities** 中选择你的开发团队后运行即可。

## 许可证

采用 MIT 许可证开源，详见 [LICENSE](LICENSE)。
