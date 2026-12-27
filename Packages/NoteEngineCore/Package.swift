// swift-tools-version: 6.0
import PackageDescription

// Platform-independent heart of NoteEngine: document format, persistence, backup and
// editor geometry. It depends on Foundation only, so it builds and tests on Windows/Linux
// as well as on macOS. Never import UIKit, SwiftUI, PencilKit or PDFKit here.
let package = Package(
    name: "NoteEngineCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "NoteEngineCore", targets: ["NoteEngineCore"])],
    targets: [
        .target(name: "NoteEngineCore"),
        .testTarget(name: "NoteEngineCoreTests", dependencies: ["NoteEngineCore"]),
    ]
)
