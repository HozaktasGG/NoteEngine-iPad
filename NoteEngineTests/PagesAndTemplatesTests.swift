import ImageIO
import NoteEngineCore
import PDFKit
import PencilKit
import UniformTypeIdentifiers
import XCTest
@testable import NoteEngine

@MainActor
final class PagesAndTemplatesTests: AppTestCase {
    private func openLecture() async throws -> (AppModel, NotebookSession) {
        let model = AppModel(store: store, index: EmptyIndex())
        await model.importFiles([try makePDF(pages: 2)])
        return (model, try XCTUnwrap(model.activeSession))
    }

    func testMergePDFs() async throws {
        let (model, session) = try await openLecture()
        await model.insertPDF(try makePDF(size: CGSize(width: 380, height: 500), pages: 3), into: session)
        XCTAssertNil(model.alert)
        XCTAssertEqual(session.document.pages.map(\.size.width), [400, 380, 380, 380, 400])
        XCTAssertEqual(session.document.sourcePDFs.count, 2)
        let url = try await NotebookExporter(store: store).annotatedPDF(of: session.manifest) { _ in }
        let merged = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(merged.pageCount, 5)
        XCTAssertTrue(merged.page(at: 3)?.string?.contains("page 3") ?? false)
        session.undo()
        XCTAssertEqual(session.document.pages.count, 2)
    }

    func testCopyAndExportSelectedPages() async throws {
        let (model, session) = try await openLecture()
        let second = session.document.pages[1]
        _ = await session.drawing(for: second.activeLayerID)
        session.commit(stroke(from: .zero, to: CGPoint(x: 50, y: 50)), for: second.activeLayerID, replacing: PKDrawing())
        await model.copyPages([second.id], of: session, into: .newNotebook(title: "Extract"))
        let toast = try XCTUnwrap(model.toast)
        await model.open(toast.notebookID)
        let extract = try XCTUnwrap(model.activeSession)
        XCTAssertEqual(extract.document.pages.count, 1)
        let ink = await extract.drawing(for: extract.currentPage.activeLayerID)
        XCTAssertEqual(ink?.strokes.count, 1)

        // Into a notebook that is open: undoable, and the ink is there without reopening.
        await model.copyPages([second.id], of: session, into: .notebook(extract.id))
        XCTAssertEqual(extract.document.pages.count, 2)
        let copied = await extract.drawing(for: extract.document.pages[1].activeLayerID)
        XCTAssertEqual(copied?.strokes.count, 1)

        let url = try await NotebookExporter(store: store).annotatedPDF(of: session.manifest, pages: [second.id]) { _ in }
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 1)
    }

    func testPictureIsUprightWithoutLocation() throws {
        // A picture stored sideways with orientation 6: its left edge is the top.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let raw = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        }
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(raw.cgImage), [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 41.0, kCGImagePropertyGPSLatitudeRef: "N"],
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let picture = try AssetImporter.preparePicture(data as Data, named: "photo")
        XCTAssertEqual(picture.size, CGSize(width: 100, height: 200))
        let image = try XCTUnwrap(UIImage(contentsOfFile: picture.url.path))
        try assertRed(image, x: 0.5, y: 0.25)
        try assertWhite(image, x: 0.5, y: 0.75)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(picture.url as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertNil(properties?[kCGImagePropertyGPSDictionary])
        XCTAssertThrowsError(try AssetImporter.preparePicture(Data("no picture".utf8), named: "x"))
    }

    func testInsertAndPastePicture() async throws {
        let (model, session) = try await openLecture()
        let red = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        }
        await model.insertPicture(try XCTUnwrap(red.pngData()), named: "Red", into: session)
        XCTAssertNil(model.alert)
        let object = try XCTUnwrap(session.currentPage.layers[0].objects.first)
        XCTAssertNotNil(ImageObject(object))

        let notebook = try await store.createNotebook(title: "Target", folderID: nil, paper: Paper(template: .blank), pageSize: .a4)
        model.library.add(notebook)
        await model.open(notebook.id)
        let target = try XCTUnwrap(model.activeSession)
        model.copy(SelectionClipboard(
            ink: PKDrawing(), objects: [object], assets: session.document.assets.filter { object.assetIDs.contains($0.id) },
            notebookID: session.id, pageID: session.currentPage.id, frame: object.boundingBox))
        await model.paste(into: target)
        XCTAssertNil(model.alert)
        let page = target.currentPage
        let pasted = try XCTUnwrap(page.layers[0].objects.first)
        let image = PageRenderer.image(
            of: target.backgroundContent(of: page), layers: page.layers, drawings: [:], width: page.size.width, scale: 1)
        try assertRed(image, x: pasted.boundingBox.midX / page.size.width, y: pasted.boundingBox.midY / page.size.height)
    }

    func testTemplateFromPDF() async throws {
        let model = AppModel(store: store, index: EmptyIndex())
        let added = await model.addTemplate(from: try makePDF(size: CGSize(width: 400, height: 600)))
        let template = try XCTUnwrap(added)
        XCTAssertEqual(template.size, PageSize(width: 400, height: 600))
        XCTAssertEqual(model.templates, [template])
        let created = await model.library.create(title: "Lab", folderID: nil, paper: Paper(), pageSize: .a4, template: template)
        await model.open(try XCTUnwrap(created).id)
        let session = try XCTUnwrap(model.activeSession)
        session.addPage(after: 0)
        for page in session.document.pages {
            let image = PageRenderer.image(of: session.backgroundContent(of: page), layers: page.layers, drawings: [:], width: 400, scale: 1)
            try assertRed(image, x: 0.25, y: 0.25)
        }
        session.setPaper(Paper(), forAllPages: true)
        XCTAssertTrue(session.document.pages.allSatisfy { $0.background == .paper(Paper()) })
        await model.applyTemplate(template, to: session, allPages: false)
        XCTAssertNotNil(session.currentPage.background.pdfAssetID)
        XCTAssertNil(session.document.sourcePDF)
    }
}
