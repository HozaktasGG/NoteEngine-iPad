import NoteEngineCore
import UIKit
import XCTest
@testable import NoteEngine

@MainActor
final class TileDiagnosis: AppTestCase {
    private var lines: [String] = []

    private func watch(_ name: String, _ views: [UIView], seconds: Double, _ action: () -> Void) async throws {
        tileLog.withLock { $0 = [] }
        let start = CACurrentMediaTime()
        action()
        var blank: [String] = []
        while CACurrentMediaTime() - start < seconds {
            try await Task.sleep(for: .milliseconds(100))
            let window = (views[0] as? UIWindow) ?? views[0].window!
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            }
            // The top left quarter of every page is red.
            let missing = try views.filter { view in
                let point = view.convert(CGPoint(x: 40, y: 40), to: window)
                let c = try color(in: image, x: point.x / window.bounds.width, y: point.y / window.bounds.height)
                return !(c.red > 200 && c.green < 90)
            }.count
            if missing > 0 { blank.append(String(format: "%.1f:%d", CACurrentMediaTime() - start, missing)) }
        }
        let draws = tileLog.withLock { $0 }
        lines.append("DIAG \(name): \(draws.count) draws, \(draws.prefix(12).map { String(format: "%.2f (%.0f,%.0f %.0fx%.0f)", $0.0 - start, $0.1.minX, $0.1.minY, $0.1.width, $0.1.height) }) missing \(blank.prefix(30))")
    }

    func testTiles() async throws {
        let url = try makePDF(size: CGSize(width: 400, height: 600), pages: 3)
        func content(_ index: Int, objects: [CanvasObject] = []) -> PageBackgroundContent {
            var page = Page(size: PageSize(width: 400, height: 600), background: .pdf(assetID: UUID(), pageIndex: index, rotation: 0))
            page.layers[0].objects = objects
            return PageBackgroundContent(page: page) { _ in url }
        }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.isHidden = false
        let left = PageBackgroundView(frame: CGRect(x: 0, y: 40, width: 600, height: 900))
        let right = PageBackgroundView(frame: CGRect(x: 620, y: 40, width: 600, height: 900))
        try await watch("first", [window], seconds: 0.1) {}
        try await watch("show", [left, right], seconds: 5) {
            for (index, view) in [left, right].enumerated() {
                window.addSubview(view)
                view.show(content(index), scale: 1.5)
            }
        }
        try await watch("idle", [left, right], seconds: 5) {}
        let object = CanvasObject(type: "unknown", x: 20, y: 300, width: 100, height: 40)
        try await watch("object right", [left, right], seconds: 4) { right.show(content(1, objects: [object]), scale: 1.5) }
        try await watch("dimmed", [left, right], seconds: 3) { window.tintAdjustmentMode = .dimmed }
        try await watch("memory warning", [left, right], seconds: 8) {
            UIApplication.shared.perform(NSSelectorFromString("_performMemoryWarning"))
        }
        var many: [PageBackgroundView] = []
        try await watch("many views", [left, right], seconds: 8) {
            for index in 0..<12 {
                let view = PageBackgroundView(frame: CGRect(x: 0, y: 950 + index * 1, width: 1200, height: 1800))
                window.insertSubview(view, at: 0)
                view.show(content(2), scale: 3)
                many.append(view)
            }
        }
        XCTFail(lines.joined(separator: "\n"))
        for line in lines { print(line) }
    }
}
