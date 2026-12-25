import CoreGraphics
import CoreText
import Foundation
import PDFKit

public enum PDFPageSize: Equatable, Sendable {
    /// Each PDF page matches the exact pixel aspect ratio scaled to 72 DPI points (capped for readability).
    case fitToImage
    /// ISO A4 (595.28 × 841.89 pt).
    case a4
    /// US Letter (612 × 792 pt).
    case usLetter

    public var fixedSize: CGSize? {
        switch self {
        case .fitToImage: return nil
        case .a4: return CGSize(width: 595.28, height: 841.89)
        case .usLetter: return CGSize(width: 612, height: 792)
        }
    }
}

public struct PDFExportOptions: Sendable {
    public var pageSize: PDFPageSize
    public var marginPoints: CGFloat
    public var jpegQuality: Double
    public var title: String
    public var subject: String
    public var keywords: [String]
    /// When true and a page provides `OCRTextBlock` observations, embeds an invisible searchable/selectable text layer.
    public var embedSearchableOCRText: Bool

    public init(
        pageSize: PDFPageSize = .a4,
        marginPoints: CGFloat = 18,
        jpegQuality: Double = 0.85,
        title: String = "Scanned Document",
        subject: String = "",
        keywords: [String] = [],
        embedSearchableOCRText: Bool = true
    ) {
        self.pageSize = pageSize
        let safeMargin = marginPoints.isFinite ? marginPoints : 18
        let safeQuality = jpegQuality.isFinite ? jpegQuality : 0.85
        self.marginPoints = max(0, safeMargin)
        self.jpegQuality = min(max(safeQuality, 0.2), 1.0)
        self.title = title
        self.subject = subject
        self.keywords = keywords
        self.embedSearchableOCRText = embedSearchableOCRText
    }
}

public struct PDFPageInput: Sendable {
    public let imageData: Data
    /// Optional on-disk image URL allowing streaming page reads inside `autoreleasepool` without
    /// pre-loading every page into memory simultaneously.
    public let imageURL: URL?
    public let filter: DocumentFilter
    public let cropRect: CropRect
    public let perspectiveQuad: PerspectiveQuad?
    public let rotationQuarterTurns: Int
    public let ocrBlocks: [OCRTextBlock]

    public init(
        imageData: Data,
        filter: DocumentFilter = .original,
        cropRect: CropRect = .full,
        perspectiveQuad: PerspectiveQuad? = nil,
        rotationQuarterTurns: Int = 0,
        ocrBlocks: [OCRTextBlock] = []
    ) {
        self.imageData = imageData
        self.imageURL = nil
        self.filter = filter
        self.cropRect = cropRect
        self.perspectiveQuad = perspectiveQuad
        self.rotationQuarterTurns = rotationQuarterTurns
        self.ocrBlocks = ocrBlocks
    }

    public init(
        imageURL: URL,
        filter: DocumentFilter = .original,
        cropRect: CropRect = .full,
        perspectiveQuad: PerspectiveQuad? = nil,
        rotationQuarterTurns: Int = 0,
        ocrBlocks: [OCRTextBlock] = []
    ) {
        self.imageData = Data()
        self.imageURL = imageURL
        self.filter = filter
        self.cropRect = cropRect
        self.perspectiveQuad = perspectiveQuad
        self.rotationQuarterTurns = rotationQuarterTurns
        self.ocrBlocks = ocrBlocks
    }

    func resolveImageData() throws -> Data {
        if let imageURL {
            return try Data(contentsOf: imageURL)
        }
        return imageData
    }
}

public enum PDFGeneratorError: Error, LocalizedError, Sendable {
    case noPages
    case contextCreationFailed
    case invalidOutputDocument

    public var errorDescription: String? {
        switch self {
        case .noPages: return "Cannot generate a PDF with zero pages."
        case .contextCreationFailed: return "Failed to initialize CoreGraphics PDF context."
        case .invalidOutputDocument: return "Generated PDF could not be verified by PDFKit."
        }
    }
}

/// Generates watermark-free, searchable multi-page PDF files completely offline using CoreGraphics + CoreText + PDFKit.
public final class PDFGenerator: @unchecked Sendable {
    private let enhancer: DocumentEnhancer

    public init(enhancer: DocumentEnhancer = DocumentEnhancer()) {
        self.enhancer = enhancer
    }

    /// Builds a watermark-free multi-page PDF from raw page inputs, applying each page's
    /// perspective correction, crop, rotation, and enhancement filter before embedding, and
    /// optionally overlaying an invisible searchable OCR text layer aligned over the page image.
    /// Streams one page at a time inside an autoreleasepool to keep peak memory bounded on iOS devices.
    public func generatePDF(
        pages: [PDFPageInput],
        options: PDFExportOptions = PDFExportOptions()
    ) throws -> Data {
        guard !pages.isEmpty else {
            throw PDFGeneratorError.noPages
        }

        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData) else {
            throw PDFGeneratorError.contextCreationFailed
        }

        let auxiliaryInfo = buildAuxiliaryInfo(options: options)
        let renderedCount = try render(pages: pages, options: options) { initialMediaBox in
            CGContext(
                consumer: consumer,
                mediaBox: &initialMediaBox,
                auxiliaryInfo as CFDictionary
            )
        }

        let result = pdfData as Data
        // Verify with PDFKit that the output is valid and matches page count.
        guard renderedCount == pages.count,
              let verified = PDFDocument(data: result),
              verified.pageCount == pages.count else {
            throw PDFGeneratorError.invalidOutputDocument
        }
        return result
    }

    /// Builds a watermark-free multi-page PDF directly from pre-processed `CGImage` pages.
    public func generatePDF(
        from images: [CGImage],
        ocrBlocksPerPage: [[OCRTextBlock]] = [],
        options: PDFExportOptions = PDFExportOptions()
    ) throws -> Data {
        guard !images.isEmpty else {
            throw PDFGeneratorError.noPages
        }
        guard images.allSatisfy({ $0.width > 0 && $0.height > 0 }) else {
            throw DocumentEnhancerError.emptyImage
        }

        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData) else {
            throw PDFGeneratorError.contextCreationFailed
        }

        let auxiliaryInfo = buildAuxiliaryInfo(options: options)

        var initialMediaBox = mediaBox(for: images[0], pageSize: options.pageSize)
        guard let context = CGContext(
            consumer: consumer,
            mediaBox: &initialMediaBox,
            auxiliaryInfo as CFDictionary
        ) else {
            throw PDFGeneratorError.contextCreationFailed
        }

        for (index, image) in images.enumerated() {
            autoreleasepool {
                var pageBox = mediaBox(for: image, pageSize: options.pageSize)
                let boxData = withUnsafeBytes(of: &pageBox) { Data($0) }
                let boxDict: [CFString: Any] = [
                    kCGPDFContextMediaBox: boxData
                ]
                context.beginPDFPage(boxDict as CFDictionary)

                // Crisp white paper background.
                context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(pageBox)

                let drawRect = fittedRect(
                    imageWidth: CGFloat(image.width),
                    imageHeight: CGFloat(image.height),
                    in: pageBox,
                    margin: options.pageSize == .fitToImage ? 0 : options.marginPoints
                )
                context.interpolationQuality = .high
                context.draw(image, in: drawRect)

                if options.embedSearchableOCRText,
                   index < ocrBlocksPerPage.count,
                   !ocrBlocksPerPage[index].isEmpty {
                    drawInvisibleOCRTextLayer(ocrBlocksPerPage[index], in: drawRect, context: context)
                }

                context.endPDFPage()
            }
        }

        context.closePDF()

        let result = pdfData as Data
        // Verify with PDFKit that the output is valid and matches page count.
        guard let verified = PDFDocument(data: result), verified.pageCount == images.count else {
            throw PDFGeneratorError.invalidOutputDocument
        }
        return result
    }

    /// Generates a watermark-free PDF by streaming directly to a sibling temporary file and atomically
    /// moving it to `destinationURL`, avoiding double-buffering large multi-page PDFs in memory.
    @discardableResult
    public func exportPDF(
        pages: [PDFPageInput],
        to destinationURL: URL,
        options: PDFExportOptions = PDFExportOptions()
    ) throws -> URL {
        guard !pages.isEmpty else {
            throw PDFGeneratorError.noPages
        }
        let fileManager = FileManager.default
        let parent = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)

        let tempURL = parent.appendingPathComponent(".\(UUID().uuidString).pdf.tmp", isDirectory: false)
        defer { try? fileManager.removeItem(at: tempURL) }

        let auxiliaryInfo = buildAuxiliaryInfo(options: options)
        let renderedCount = try render(pages: pages, options: options) { initialMediaBox in
            CGContext(
                tempURL as CFURL,
                mediaBox: &initialMediaBox,
                auxiliaryInfo as CFDictionary
            )
        }

        guard renderedCount == pages.count,
              let verified = PDFDocument(url: tempURL),
              verified.pageCount == pages.count else {
            throw PDFGeneratorError.invalidOutputDocument
        }

        if fileManager.fileExists(atPath: destinationURL.path) {
            _ = try fileManager.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try fileManager.moveItem(at: tempURL, to: destinationURL)
        }
        return destinationURL
    }

    private func buildAuxiliaryInfo(options: PDFExportOptions) -> [CFString: Any] {
        var auxiliaryInfo: [CFString: Any] = [
            kCGPDFContextTitle: options.title,
            kCGPDFContextCreator: "ScanVault"
        ]
        if !options.subject.isEmpty {
            auxiliaryInfo[kCGPDFContextSubject] = options.subject
        }
        if !options.keywords.isEmpty {
            auxiliaryInfo[kCGPDFContextKeywords] = options.keywords.joined(separator: ", ")
        }
        return auxiliaryInfo
    }

    private func render(
        pages: [PDFPageInput],
        options: PDFExportOptions,
        makeContext: (inout CGRect) -> CGContext?
    ) throws -> Int {
        var context: CGContext?
        var renderedCount = 0

        for page in pages {
            try autoreleasepool {
                let rawData = try page.resolveImageData()
                let decoded = try ImageCodec.decodeCGImage(from: rawData)
                let enhanced = try enhancer.process(
                    decoded,
                    filter: page.filter,
                    cropRect: page.cropRect,
                    rotationQuarterTurns: page.rotationQuarterTurns,
                    perspectiveQuad: page.perspectiveQuad
                )
                // Re-encode at target JPEG quality and wrap directly via JPEG CGDataProvider so
                // CoreGraphics embeds the compressed DCT stream without decoding back to an RGBA bitmap.
                let jpegData = try ImageCodec.encodeJPEG(enhanced, quality: options.jpegQuality)
                let compressedImage: CGImage
                if let provider = CGDataProvider(data: jpegData as CFData),
                   let directJPEG = CGImage(
                       jpegDataProviderSource: provider,
                       decode: nil,
                       shouldInterpolate: true,
                       intent: .defaultIntent
                   ),
                   directJPEG.width > 0,
                   directJPEG.height > 0 {
                    compressedImage = directJPEG
                } else {
                    compressedImage = try ImageCodec.decodeCGImage(from: jpegData)
                }

                var pageBox = mediaBox(for: compressedImage, pageSize: options.pageSize)
                if context == nil {
                    var initialMediaBox = pageBox
                    guard let created = makeContext(&initialMediaBox) else {
                        throw PDFGeneratorError.contextCreationFailed
                    }
                    context = created
                }

                guard let pdfContext = context else {
                    throw PDFGeneratorError.contextCreationFailed
                }

                let boxData = withUnsafeBytes(of: &pageBox) { Data($0) }
                let boxDict: [CFString: Any] = [
                    kCGPDFContextMediaBox: boxData
                ]
                pdfContext.beginPDFPage(boxDict as CFDictionary)
                pdfContext.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                pdfContext.fill(pageBox)

                let drawRect = fittedRect(
                    imageWidth: CGFloat(compressedImage.width),
                    imageHeight: CGFloat(compressedImage.height),
                    in: pageBox,
                    margin: options.pageSize == .fitToImage ? 0 : options.marginPoints
                )
                pdfContext.interpolationQuality = .high
                pdfContext.draw(compressedImage, in: drawRect)

                if options.embedSearchableOCRText && !page.ocrBlocks.isEmpty {
                    drawInvisibleOCRTextLayer(page.ocrBlocks, in: drawRect, context: pdfContext)
                }

                pdfContext.endPDFPage()
                renderedCount += 1
            }
        }

        context?.closePDF()
        return renderedCount
    }

    // MARK: - Searchable Invisible OCR Text Layer

    /// Draws each `OCRTextBlock` using PDF invisible text rendering mode (`3 Tr`) aligned to its
    /// normalized Vision bounding box within `drawRect`, enabling Cmd+F search, Spotlight indexing,
    /// and text selection/copying in Preview, Files, and PDFKit without altering visual pixels.
    private func drawInvisibleOCRTextLayer(
        _ blocks: [OCRTextBlock],
        in drawRect: CGRect,
        context: CGContext
    ) {
        guard drawRect.width > 0, drawRect.height > 0 else { return }

        // Sort blocks in natural reading order (top-to-bottom in bottom-left PDF space, then left-to-right).
        let sortedBlocks = blocks.sorted { lhs, rhs in
            let lhsBand = Int(((1.0 - lhs.boundingBox.midY) * 60.0).rounded())
            let rhsBand = Int(((1.0 - rhs.boundingBox.midY) * 60.0).rounded())
            if lhsBand != rhsBand {
                return lhsBand < rhsBand
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }

        context.saveGState()
        defer { context.restoreGState() }

        context.setTextDrawingMode(.invisible)
        context.setFillColor(CGColor(gray: 0, alpha: 0))

        for block in sortedBlocks {
            let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            let bx = block.boundingBox.origin.x.isFinite ? min(max(block.boundingBox.origin.x, 0), 0.99) : 0
            let by = block.boundingBox.origin.y.isFinite ? min(max(block.boundingBox.origin.y, 0), 0.99) : 0
            let bw = block.boundingBox.size.width.isFinite ? min(max(block.boundingBox.size.width, 0), 1.0 - bx) : 0
            let bh = block.boundingBox.size.height.isFinite ? min(max(block.boundingBox.size.height, 0), 1.0 - by) : 0

            let targetX = drawRect.minX + bx * drawRect.width
            let targetY = drawRect.minY + by * drawRect.height
            let remainingWidth = max(4.0, drawRect.maxX - targetX)
            let desiredWidth = bw > 0 ? bw * drawRect.width : remainingWidth
            let availableWidth = max(4.0, min(desiredWidth, remainingWidth))
            let targetHeight = max(4.0, min(bh > 0 ? bh * drawRect.height : 12.0, drawRect.maxY - targetY))

            // Choose a uniform font size that fits both the box height and width without horizontal
            // text-matrix distortion so PDFKit / Spotlight / Preview extract exact tokens without
            // spurious intra-word spaces or right-edge mediaBox clipping.
            let initialFontSize = max(4.0, targetHeight * 0.80)
            var fontSize = initialFontSize
            var ctLine = makeCTLine(text: text, fontSize: fontSize)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let lineWidth = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading))

            if lineWidth > availableWidth, lineWidth > 0.1 {
                fontSize = max(2.0, initialFontSize * (availableWidth / lineWidth) * 0.98)
                ctLine = makeCTLine(text: text, fontSize: fontSize)
                ascent = 0
                descent = 0
                leading = 0
                _ = CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading)
            }

            let verticalOffset = max(0, (targetHeight - (ascent + descent)) * 0.5)
            let baselineY = min(drawRect.maxY, targetY + verticalOffset + descent)
            guard targetX.isFinite, baselineY.isFinite else { continue }

            context.setTextDrawingMode(.invisible)
            context.textMatrix = CGAffineTransform(translationX: targetX, y: baselineY)
            CTLineDraw(ctLine, context)
        }
    }

    private func makeCTLine(text: String, fontSize: CGFloat) -> CTLine {
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorFromContextAttributeName: true
        ]
        let attrString = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        return CTLineCreateWithAttributedString(attrString)
    }

    // MARK: - Layout Helpers

    private func mediaBox(for image: CGImage, pageSize: PDFPageSize) -> CGRect {
        if let fixed = pageSize.fixedSize {
            // Auto-orient fixed paper sizes to landscape if the scanned page is landscape.
            if image.width > image.height {
                return CGRect(x: 0, y: 0, width: fixed.height, height: fixed.width)
            }
            return CGRect(origin: .zero, size: fixed)
        }
        // Cap fitToImage at the PDF ISO 32000-1 maximum page boundary (14,400 pt) while keeping aspect ratio.
        let maxPDFDimension: CGFloat = 14_400
        let rawWidth = max(1, CGFloat(image.width))
        let rawHeight = max(1, CGFloat(image.height))
        let longest = max(rawWidth, rawHeight)
        if longest > maxPDFDimension {
            let scale = maxPDFDimension / longest
            return CGRect(x: 0, y: 0, width: max(1, rawWidth * scale), height: max(1, rawHeight * scale))
        }
        return CGRect(x: 0, y: 0, width: rawWidth, height: rawHeight)
    }

    private func fittedRect(
        imageWidth: CGFloat,
        imageHeight: CGFloat,
        in pageBox: CGRect,
        margin: CGFloat
    ) -> CGRect {
        let inset = pageBox.insetBy(dx: margin, dy: margin)
        guard inset.width > 0, inset.height > 0, imageWidth > 0, imageHeight > 0 else {
            return pageBox
        }
        let scale = min(inset.width / imageWidth, inset.height / imageHeight)
        let targetWidth = imageWidth * scale
        let targetHeight = imageHeight * scale
        let x = inset.minX + (inset.width - targetWidth) / 2.0
        let y = inset.minY + (inset.height - targetHeight) / 2.0
        return CGRect(x: x, y: y, width: targetWidth, height: targetHeight)
    }
}
