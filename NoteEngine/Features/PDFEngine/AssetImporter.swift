import CoreGraphics
import Foundation
import ImageIO
import NoteEngineCore
import UIKit
import UniformTypeIdentifiers

/// Turns pictures and PDFs from outside into files a notebook can keep.
enum AssetImporter {
    struct Picture {
        let url: URL
        let size: CGSize
    }

    /// Re-encodes a picture upright and with at most 4096 pixels per side. That also removes its
    /// metadata, such as the place a photo was taken, which should not travel with shared notebooks.
    static func preparePicture(_ data: Data, named name: String) throws -> Picture {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw NoteEngineError.unreadable(name)
        }
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let type = isOpaque ? UTType.jpeg : .png
        let url = try TemporaryFiles.url(named: name, extension: isOpaque ? "jpg" : "png")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw NoteEngineError.fileOperation("cannot store the picture")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw NoteEngineError.fileOperation("cannot store the picture") }
        return Picture(url: url, size: CGSize(width: image.width, height: image.height))
    }

    /// The first page of a PDF, or a picture on a page as wide as A4, as a one-page PDF.
    static func makeTemplate(from url: URL) async throws -> (url: URL, size: PageSize) {
        let name = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "pdf" {
            guard let source = PDFSource(url: url), let size = source.pageSizes.first else { throw NoteEngineError.invalidPDF }
            let page = Page(size: size, background: .pdf(assetID: UUID(), pageIndex: 0, rotation: 0))
            return try await PDFClipper.makeClip(
                of: page, area: CGRect(x: 0, y: 0, width: size.width, height: size.height), named: name) { _ in url }
        }
        let picture = try preparePicture(Data(contentsOf: url), named: name)
        defer { try? FileManager.default.removeItem(at: picture.url) }
        guard let image = UIImage(contentsOfFile: picture.url.path) else { throw NoteEngineError.unreadable(name) }
        let isLandscape = picture.size.width > picture.size.height
        let width = isLandscape ? PageSize.a4.height : PageSize.a4.width
        let bounds = CGRect(x: 0, y: 0, width: width, height: width * picture.size.height / picture.size.width)
        let result = try TemporaryFiles.url(named: name, extension: "pdf")
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: result) { context in
            context.beginPage()
            image.draw(in: bounds)
        }
        return (result, PageSize(width: bounds.width, height: bounds.height))
    }
}
