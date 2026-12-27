import NoteEngineCore
import PencilKit
import UIKit
import XCTest
@testable import NoteEngine

@MainActor
class AppTestCase: XCTestCase {
    var directory: URL!
    var store: WorkspaceStore!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ne-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = try WorkspaceStore(root: directory.appendingPathComponent("Workspace"))
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    /// A drawing with one straight stroke.
    func stroke(from start: CGPoint, to end: CGPoint, color: UIColor = .black, width: CGFloat = 12) -> PKDrawing {
        let points = (0...20).map { step -> PKStrokePoint in
            let t = CGFloat(step) / 20
            return PKStrokePoint(
                location: CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t),
                timeOffset: Double(t), size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0,
                altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        return PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: color), path: path)])
    }

    /// A PDF whose top-left quarter is red, so that orientation mistakes are visible.
    func makePDF(size: CGSize = CGSize(width: 400, height: 600), pages: Int = 1) throws -> URL {
        let url = directory.appendingPathComponent("source-\(UUID().uuidString).pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).writePDF(to: url) { context in
            for number in 1...pages {
                context.beginPage()
                UIColor.red.setFill()
                UIRectFill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height / 2))
                ("Bernoulli page \(number)" as NSString).draw(
                    at: CGPoint(x: 220, y: 400), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            }
        }
        return url
    }

    /// Colour of a pixel, given in unit coordinates from the top left.
    func color(in image: UIImage, x: CGFloat, y: CGFloat) throws -> (red: Int, green: Int, blue: Int) {
        let cgImage = try XCTUnwrap(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let width = CGFloat(cgImage.width), height = CGFloat(cgImage.height)
        context.draw(cgImage, in: CGRect(x: -(x * width).rounded(), y: -((1 - y) * height).rounded(), width: width, height: height))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    func assertRed(_ image: UIImage, x: CGFloat, y: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        let color = try color(in: image, x: x, y: y)
        XCTAssertTrue(color.red > 200 && color.green < 80, "expected red at \(x), \(y), got \(color)", file: file, line: line)
    }

    func assertWhite(_ image: UIImage, x: CGFloat, y: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        let color = try color(in: image, x: x, y: y)
        XCTAssertTrue(color.red > 230 && color.green > 230, "expected white at \(x), \(y), got \(color)", file: file, line: line)
    }
}
