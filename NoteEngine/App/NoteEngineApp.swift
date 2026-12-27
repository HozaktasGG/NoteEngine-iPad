import NoteEngineCore
import SwiftUI
import UIKit

@main
struct NoteEngineApp: App {
    @State private var launch = Launch.make()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            switch launch {
            case .ready(let model):
                RootView()
                    .environment(model)
                    .task {
                        await model.start()
                        await Launch.applyTestArguments(to: model)
                    }
                    .onOpenURL { url in Task { await model.importFiles([url]) } }
                    .onChange(of: scenePhase) { _, phase in
                        if phase == .background { model.enterBackground() }
                    }
            case .failed(let message):
                EmptyState(systemImage: "externaldrive.badge.xmark", title: "NoteEngine cannot access its storage", message: message)
            }
        }
    }
}

@MainActor
private enum Launch {
    case ready(AppModel)
    case failed(String)

    static func make() -> Launch {
        do {
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            var root = documents.appendingPathComponent("Workspace", isDirectory: true)
            var indexURL = support.appendingPathComponent("LocalIndex.store")
            #if DEBUG
            if CommandLine.arguments.contains("-uiTesting") {
                // Every UI test starts with an empty workspace and never touches real data.
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("UITest-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                root = directory.appendingPathComponent("Workspace")
                indexURL = directory.appendingPathComponent("LocalIndex.store")
            }
            #endif
            let store = try WorkspaceStore(root: root)
            return .ready(AppModel(store: store, index: openIndex(at: indexURL)))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private static func openIndex(at url: URL) -> any LocalIndexing {
        do {
            return try LocalIndex.open(at: url)
        } catch {
            Log.search.error("Local index unavailable: \(error.localizedDescription, privacy: .public)")
            return EmptyIndex()
        }
    }

    static func applyTestArguments(to model: AppModel) async {
        #if DEBUG
        if CommandLine.arguments.contains("-uiTesting") { KeyboardProbe.start() } // Experiment, to be removed.
        // The system document picker cannot be driven reliably by UI tests, so the test build can
        // feed a generated PDF to the regular import code.
        if CommandLine.arguments.contains("-importSamplePDF"), let url = try? SamplePDF.make(pages: 3) {
            await model.importFiles([url])
        }
        #endif
    }
}

#if DEBUG
@MainActor enum KeyboardProbe {
    static func start() {
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidShowNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                        for window in scene.windows {
                            NSLog("KBDIAG args=%@ window=%@ key=%d first=%@", CommandLine.arguments.dropFirst().joined(separator: ","),
                                  String(describing: type(of: window)), window.isKeyWindow ? 1 : 0, find(window) ?? "none")
                        }
                    }
                }
            }
        }
    }

    private static func find(_ view: UIView) -> String? {
        if view.isFirstResponder { return "\(type(of: view)) keyInput=\(view is UIKeyInput)" }
        if let controller = view.next as? UIViewController, controller.isFirstResponder { return "\(type(of: controller)) (controller)" }
        for child in view.subviews { if let found = find(child) { return found } }
        return nil
    }
}

enum SamplePDF {
    static func make(pages: Int) throws -> URL {
        let url = try TemporaryFiles.url(named: "Sample Lecture", extension: "pdf")
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: url) { context in
            for number in 1...pages {
                context.beginPage()
                ("Lecture page \(number)" as NSString).draw(
                    at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.systemFont(ofSize: 28)])
            }
        }
        return url
    }
}
#endif
