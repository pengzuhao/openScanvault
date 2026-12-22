import CoreGraphics
import CoreText
import Foundation
import ScanVaultCore

enum TestImageFactory {
    /// Creates a synthetic document image with off-white paper, colored header band, and dark ink bars.
    static func makeColoredDocumentImage(width: Int = 320, height: Int = 440) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )!

        // Slightly warm off-white paper background.
        ctx.setFillColor(CGColor(red: 0.92, green: 0.90, blue: 0.85, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Vivid blue-red header blocks to make color saturation clearly measurable.
        ctx.setFillColor(CGColor(red: 0.10, green: 0.35, blue: 0.88, alpha: 1.0))
        ctx.fill(CGRect(x: 20, y: height - 90, width: width / 2 - 20, height: 60))

        ctx.setFillColor(CGColor(red: 0.88, green: 0.22, blue: 0.16, alpha: 1.0))
        ctx.fill(CGRect(x: width / 2 + 10, y: height - 90, width: width / 2 - 30, height: 60))

        // Dark charcoal "text" rows.
        ctx.setFillColor(CGColor(red: 0.18, green: 0.18, blue: 0.20, alpha: 1.0))
        for row in 0..<8 {
            let y = 40 + row * 36
            ctx.fill(CGRect(x: 24, y: y, width: width - 48, height: 12))
        }

        return ctx.makeImage()!
    }

    static func makeColoredDocumentJPEG(width: Int = 320, height: Int = 440) throws -> Data {
        try ImageCodec.encodeJPEG(makeColoredDocumentImage(width: width, height: height), quality: 0.9)
    }

    /// Renders crisp black text on a white canvas using CoreText for offline Vision OCR tests.
    static func makeTextDocumentImage(lines: [String], width: Int = 900, height: Int = 420) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )!

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 56, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        ]

        for (idx, line) in lines.enumerated() {
            let attrString = CFAttributedStringCreate(nil, line as CFString, attrs as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attrString)
            let y = CGFloat(height) - 110.0 - CGFloat(idx) * 90.0
            ctx.textPosition = CGPoint(x: 60, y: y)
            CTLineDraw(ctLine, ctx)
        }

        return ctx.makeImage()!
    }

    /// Computes average RGB channel spread `mean(max(R,G,B) - min(R,G,B))` in `[0, 255]`.
    /// Grayscale / B&W images have chroma spread close to 0; colorful images have large spread.
    static func averageChromaSpread(of image: CGImage) -> Double {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var spreadSum: Double = 0
        let total = width * height
        for i in 0..<total {
            let r = Double(pixels[i * 4])
            let g = Double(pixels[i * 4 + 1])
            let b = Double(pixels[i * 4 + 2])
            spreadSum += max(r, g, b) - min(r, g, b)
        }
        return spreadSum / Double(max(1, total))
    }

    /// Computes luminance standard deviation (higher indicates stronger contrast separation).
    static func luminanceStdDev(of image: CGImage) -> Double {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let total = width * height
        var values = [Double]()
        values.reserveCapacity(total)
        var sum = 0.0
        for i in 0..<total {
            let luma = 0.299 * Double(pixels[i * 4]) + 0.587 * Double(pixels[i * 4 + 1]) + 0.114 * Double(pixels[i * 4 + 2])
            values.append(luma)
            sum += luma
        }
        let mean = sum / Double(max(1, total))
        let variance = values.reduce(0.0) { $0 + pow($1 - mean, 2) } / Double(max(1, total))
        return sqrt(variance)
    }
}
