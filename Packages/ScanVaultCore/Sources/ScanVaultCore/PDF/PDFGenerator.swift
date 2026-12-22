import CoreGraphics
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

    public init(
        pageSize: PDFPageSize = .a4,
        marginPoints: CGFloat = 18,
        jpegQuality: Double = 0.85,
        title: String = "Scanned Document",
        subject: String = "",
        keywords: [String] = []
    ) {
        self.pageSize = pageSize
        self.marginPoints = max(0, marginPoints)
        self.jpegQuality = min(max(jpegQuality, 0.2), 1.0)
        self.title = title
        self.subject = subject
        self.keywords = keywords
    }
}

public struct PDFPageInput: Sendable {
    public let imageData: Data
    public let filter: DocumentFilter
    public let cropRect: CropRect
    public let rotationQuarterTurns: Int

    public init(
        imageData: Data,
        filter: DocumentFilter = .original,
        cropRect: CropRect = .full,
        rotationQuarterTurns: Int = 0
    ) {
        self.imageData = imageData
        self.filter = filter
        self.cropRect = cropRect
        self.rotationQuarterTurns = rotationQuarterTurns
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

/// Generates watermark-free, multi-page PDF files completely offline using CoreGraphics + PDFKit.
public final class PDFGenerator: @unchecked Sendable {
    private let enhancer: DocumentEnhancer

    public init(enhancer: DocumentEnhancer = DocumentEnhancer()) {
        self.enhancer = enhancer
    }

    /// Builds a watermark-free multi-page PDF from raw page inputs, applying each page's
    /// crop, rotation, and enhancement filter before embedding.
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

        var context: CGContext?
        var renderedCount = 0

        for page in pages {
            try autoreleasepool {
                let decoded = try ImageCodec.decodeCGImage(from: page.imageData)
                let enhanced = try enhancer.process(
                    decoded,
                    filter: page.filter,
                    cropRect: page.cropRect,
                    rotationQuarterTurns: page.rotationQuarterTurns
                )
                // Re-encode at target JPEG quality so PDFs stay compact without watermarks or bloat.
                let jpegData = try ImageCodec.encodeJPEG(enhanced, quality: options.jpegQuality)
                let compressedImage = try ImageCodec.decodeCGImage(from: jpegData)

                var pageBox = mediaBox(for: compressedImage, pageSize: options.pageSize)
                if context == nil {
                    var initialMediaBox = pageBox
                    guard let created = CGContext(
                        consumer: consumer,
                        mediaBox: &initialMediaBox,
                        auxiliaryInfo as CFDictionary
                    ) else {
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
                pdfContext.endPDFPage()
                renderedCount += 1
            }
        }

        context?.closePDF()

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
        options: PDFExportOptions = PDFExportOptions()
    ) throws -> Data {
        guard !images.isEmpty else {
            throw PDFGeneratorError.noPages
        }

        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData) else {
            throw PDFGeneratorError.contextCreationFailed
        }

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

        var initialMediaBox = mediaBox(for: images[0], pageSize: options.pageSize)
        guard let context = CGContext(
            consumer: consumer,
            mediaBox: &initialMediaBox,
            auxiliaryInfo as CFDictionary
        ) else {
            throw PDFGeneratorError.contextCreationFailed
        }

        for image in images {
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
            context.endPDFPage()
        }

        context.closePDF()

        let result = pdfData as Data
        // Verify with PDFKit that the output is valid and matches page count.
        guard let verified = PDFDocument(data: result), verified.pageCount == images.count else {
            throw PDFGeneratorError.invalidOutputDocument
        }
        return result
    }

    /// Generates a watermark-free PDF and writes it atomically to `destinationURL`.
    @discardableResult
    public func exportPDF(
        pages: [PDFPageInput],
        to destinationURL: URL,
        options: PDFExportOptions = PDFExportOptions()
    ) throws -> URL {
        let data = try generatePDF(pages: pages, options: options)
        let parent = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try data.write(to: destinationURL, options: .atomic)
        return destinationURL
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
        return CGRect(x: 0, y: 0, width: max(1, CGFloat(image.width)), height: max(1, CGFloat(image.height)))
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
