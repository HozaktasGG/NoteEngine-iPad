import NoteEngineCore
import PhotosUI
import SwiftUI

struct EditorToolbar: View {
    let session: NotebookSession
    @Binding var tools: ToolSettings
    @Binding var isShowingPages: Bool
    @Environment(AppModel.self) private var model
    @State private var isEditingPaper = false
    @State private var isShowingLayers = false
    @State private var isShowingContents = false
    @State private var isShowingHistory = false
    @State private var isChoosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var importing: Insertion?

    private enum Insertion { case picture, pdf }

    var body: some View {
        HStack(spacing: 2) {
            if model.settings.toolbar.edge == .top {
                ScrollView(.horizontal, showsIndicators: false) {
                    WritingTools(session: session, tools: $tools, axis: .horizontal).padding(.vertical, 2)
                }
                ToolbarDivider()
            } else {
                Spacer(minLength: 0)
            }
            IconButton(title: "Undo", systemImage: "arrow.uturn.backward") { session.undo() }
                .disabled(!session.canUndo)
                .keyboardShortcut("z", modifiers: .command)
            IconButton(title: "Redo", systemImage: "arrow.uturn.forward") { session.redo() }
                .disabled(!session.canRedo)
                .keyboardShortcut("z", modifiers: [.command, .shift])
            ToolbarDivider()
            IconButton(title: "Layers", systemImage: "square.3.layers.3d", isSelected: isShowingLayers) { isShowingLayers = true }
                .popover(isPresented: $isShowingLayers) { LayersPanel(session: session) }
            IconButton(title: "Contents and bookmarks", systemImage: "list.bullet.indent", isSelected: isShowingContents) {
                isShowingContents = true
            }
            .popover(isPresented: $isShowingContents) { ContentsPanel(session: session) }
            .keyboardShortcut("f", modifiers: .command)
            if session.document.sourcePDF != nil {
                IconButton(title: "Cut out question", systemImage: "crop", isSelected: session.isSelectingRegion) {
                    session.isSelectingRegion.toggle()
                }
                .disabled(session.currentPage.background.pdfAssetID == nil && !session.isSelectingRegion)
            }
            insertMenu
            Menu { ExportButtons(notebook: session.manifest, pageID: session.currentPage.id) } label: { MenuIcon(systemImage: "square.and.arrow.up") }
                .accessibilityLabel("Export")
            moreMenu
        }
        .padding(.horizontal, 8)
        .frame(height: 50)
        .background(Theme.elevated)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    // MARK: Inserting

    private var insertMenu: some View {
        Menu {
            Button("Photo library…", systemImage: "photo.on.rectangle") { isChoosingPhoto = true }
            Button("Picture from Files…", systemImage: "photo.badge.plus") { importing = .picture }
            if !session.document.isBoard {
                Button("PDF pages after this page…", systemImage: "doc.badge.plus") { importing = .pdf }
            }
            Divider()
            Button("Paste selection", systemImage: "doc.on.clipboard") { Task { await model.paste(into: session) } }
                .disabled(model.clipboard == nil)
                .keyboardShortcut("v", modifiers: .command)
        } label: { MenuIcon(systemImage: "plus.square") }
        .accessibilityLabel("Insert")
        .photosPicker(isPresented: $isChoosingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw NoteEngineError.unreadable("The photo") }
                    await model.insertPicture(data, named: "Photo", into: session)
                } catch {
                    model.show(error, title: "The photo could not be loaded")
                }
            }
        }
        .fileImporter(
            isPresented: Binding(get: { importing != nil }, set: { if !$0 { importing = nil } }),
            allowedContentTypes: importing == .pdf ? [.pdf] : [.image]
        ) { result in
            guard case .success(let url) = result else { return }
            Task {
                if url.pathExtension.lowercased() == "pdf" { return await model.insertPDF(url, into: session) }
                do {
                    let data = try await url.withSecurityScope { try Data(contentsOf: url) }
                    await model.insertPicture(data, named: url.deletingPathExtension().lastPathComponent, into: session)
                } catch {
                    model.show(error, title: "The picture could not be read")
                }
            }
        }
    }

    // MARK: Page and view actions

    private var moreMenu: some View {
        @Bindable var model = model
        let page = session.currentPage
        return Menu {
            Section("Page \(session.currentPageIndex + 1)") {
                Button("Paper…", systemImage: "squareshape.split.3x3") { isEditingPaper = true }
                Button("Rotate", systemImage: "rotate.right") { Task { await session.rotatePage(page.id) } }
                Button("Duplicate", systemImage: "plus.square.on.square") { Task { await session.duplicatePage(page.id) } }
                Button("Delete", systemImage: "trash", role: .destructive) { session.deletePages([page.id]) }
            }
            Section {
                Button("All pages", systemImage: "square.grid.3x3") { isShowingPages = true }
                Button("Version history", systemImage: "clock.arrow.circlepath") { isShowingHistory = true }
                Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { model.isFullScreen = true }
                Toggle("Page strip", systemImage: "rectangle.bottomthird.inset.filled", isOn: $model.settings.showsPageStrip)
                Toggle("Draw with finger", systemImage: "hand.draw", isOn: $model.settings.allowsFingerDrawing)
            }
        } label: { MenuIcon(systemImage: "ellipsis") }
        .accessibilityLabel("More")
        .popover(isPresented: $isEditingPaper) { PaperEditor(session: session) }
        .sheet(isPresented: $isShowingHistory) { VersionHistoryView(session: session) }
    }
}

/// Pens, eraser, lasso, object tool and colours, in the user's order. Horizontal in the toolbar,
/// vertical beside the page.
struct WritingTools: View {
    let session: NotebookSession
    @Binding var tools: ToolSettings
    @Environment(AppModel.self) private var model
    @State private var isShowingOptions = false
    @State private var pageColors: [HexColor] = []
    let axis: Axis
    @State private var styledPen: PenKind?
    @State private var isEditingEraser = false

    var body: some View {
        let stack = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 6))
        stack {
            ForEach(model.settings.toolbar.visible, id: \.self) { button($0) }
            if axis == .horizontal {
                ToolbarDivider()
            } else {
                Rectangle().fill(Theme.border).frame(width: 26, height: 1).padding(.vertical, 4)
            }
            swatches
        }
    }

    @ViewBuilder private func button(_ item: ToolbarTool) -> some View {
        switch item.tool {
        case .pen(let kind): penButton(kind)
        case .eraser: eraserButton
        case .lasso:
            IconButton(title: item.displayName, systemImage: item.systemImage, isSelected: tools.selected == .lasso) { tools.select(.lasso) }
                .accessibilityIdentifier("tool-\(item.rawValue)")
        case .objects: selectionButton(item)
        }
    }

    /// Like the pens: a second tap opens the options. A dot shows that a filter is on.
    private func selectionButton(_ item: ToolbarTool) -> some View {
        @Bindable var model = model
        return IconButton(title: item.displayName, systemImage: item.systemImage, isSelected: tools.selected == .objects) {
            guard tools.selected == .objects else { return tools.select(.objects) }
            isShowingOptions = true
            Task { pageColors = SelectionEngine.colors(in: await session.visibleInk(of: session.currentPage).values) }
        }
        .overlay(alignment: .topTrailing) {
            if !model.settings.selectionFilter.isDefault {
                Circle().fill(Theme.warning).frame(width: 8, height: 8).padding(5).allowsHitTesting(false)
            }
        }
        .popover(isPresented: $isShowingOptions) { SelectionOptions(filter: $model.settings.selectionFilter, colors: pageColors) }
        .accessibilityIdentifier("tool-\(item.rawValue)")
    }

    /// Tapping a pen selects it; tapping the selected pen opens its settings.
    private func penButton(_ kind: PenKind) -> some View {
        let isSelected = tools.selected == .pen(kind)
        return IconButton(title: kind.displayName, systemImage: kind.systemImage, isSelected: isSelected) {
            if isSelected { styledPen = kind } else { tools.select(.pen(kind)) }
        }
        .overlay(alignment: .bottom) {
            Capsule().fill(Color(tools.style(for: kind).color)).frame(width: 16, height: 3).padding(.bottom, 1).allowsHitTesting(false)
        }
        .popover(isPresented: Binding(get: { styledPen == kind }, set: { if !$0 { styledPen = nil } })) {
            PenStyleEditor(kind: kind, tools: $tools)
        }
        .accessibilityHint(isSelected ? "Opens thickness, opacity and color" : "")
        .accessibilityIdentifier("tool-\(kind.rawValue)")
    }

    private var eraserButton: some View {
        IconButton(title: "Eraser", systemImage: "eraser", isSelected: tools.selected == .eraser) {
            if tools.selected == .eraser { isEditingEraser = true } else { tools.select(.eraser) }
        }
        .popover(isPresented: $isEditingEraser) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Eraser", selection: $tools.eraserMode) {
                    Text("Whole stroke").tag(EraserMode.object)
                    Text("Partial").tag(EraserMode.partial)
                }
                .pickerStyle(.segmented)
                if tools.eraserMode == .partial {
                    LabeledSlider(title: "Size", value: $tools.eraserWidth, range: 4...60, unit: "pt")
                }
            }
            .padding(18)
            .frame(width: 280)
        }
        .accessibilityIdentifier("tool-eraser")
    }

    @ViewBuilder private var swatches: some View {
        let kind: PenKind? = if case .pen(let kind) = tools.selected { kind } else { nil }
        ForEach(Array(tools.swatches.enumerated()), id: \.offset) { _, color in
            ColorDot(color: color, isSelected: kind.map { tools.style(for: $0).color == color } ?? false, size: 20) {
                // With eraser or lasso active, picking a colour means "write with it".
                if kind == nil { tools.switchToPrevious() }
                guard case .pen(let pen) = tools.selected else { return }
                var style = tools.style(for: pen)
                style.color = color
                tools.setStyle(style, for: pen)
            }
        }
    }
}

extension ToolbarTool {
    var systemImage: String {
        switch tool {
        case .pen(let kind): kind.systemImage
        case .eraser: "eraser"
        case .lasso: "lasso"
        case .objects: "rectangle.and.hand.point.up.left"
        }
    }
}

extension PenKind {
    var systemImage: String {
        switch self {
        case .ballpoint: "pencil.tip"
        case .fountain: "paintbrush.pointed"
        case .technical: "pencil.line"
        case .pencil: "pencil"
        case .highlighter: "highlighter"
        }
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.footnote.weight(.medium))
                Spacer()
                Text("\(value, format: .number.precision(.fractionLength(0...1))) \(unit)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
            Slider(value: $value, in: range).accessibilityLabel(title)
        }
    }
}

private struct PenStyleEditor: View {
    let kind: PenKind
    @Binding var tools: ToolSettings

    private var style: Binding<PenStyle> {
        Binding(get: { tools.style(for: kind) }, set: { tools.setStyle($0, for: kind) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(kind.displayName).font(.headline)
            // Thickness and opacity as they will look on white paper.
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.small).fill(Color.white)
                Capsule()
                    .fill(Color(style.wrappedValue.color.withOpacity(style.wrappedValue.opacity)))
                    .frame(width: 200, height: max(style.wrappedValue.width, 1))
            }
            .frame(height: 52)
            .accessibilityHidden(true)
            LabeledSlider(title: "Thickness", value: style.width, range: kind.widthRange, unit: "pt")
            LabeledSlider(
                title: "Opacity",
                value: Binding(get: { style.wrappedValue.opacity * 100 }, set: { style.wrappedValue.opacity = $0 / 100 }),
                range: 5...100, unit: "%")
            ColorPicker(
                "Color",
                selection: Binding(get: { Color(style.wrappedValue.color) }, set: { style.wrappedValue.color = HexColor($0) }),
                supportsOpacity: false)
            Button("Add color to toolbar") {
                // Five colours fit; the newest replaces the last one.
                let color = style.wrappedValue.color
                guard !tools.swatches.contains(color) else { return }
                tools.swatches = Array(tools.swatches.prefix(4)) + [color]
            }
            .font(.footnote.weight(.medium))
        }
        .padding(18)
        .frame(width: 290)
    }
}

private struct PaperEditor: View {
    let session: NotebookSession
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var paper = Paper()
    @State private var template: CustomTemplate?

    private var showsSourcePDF: Bool { session.document.sourcePDFs.contains { $0.id == session.currentPage.background.pdfAssetID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Paper").font(.headline)
            if template == nil { PaperPicker(paper: $paper) }
            if !session.document.isBoard {
                Text("Your templates").font(.footnote.weight(.medium))
                TemplatePicker(selected: template) { template = $0 }
            }
            if showsSourcePDF {
                Text("This page comes from a PDF and keeps its background.").font(.footnote).foregroundStyle(Theme.secondaryText)
            }
            HStack {
                Button("This page") { apply(allPages: false) }
                .buttonStyle(SecondaryButtonStyle())
                Spacer()
                Button("All pages") { apply(allPages: true) }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(18)
        .frame(width: 400)
        .onAppear {
            if case .paper(let current) = session.currentPage.background { paper = current } else { paper = session.document.defaultPaper }
        }
    }

    private func apply(allPages: Bool) {
        if let template {
            Task { await model.applyTemplate(template, to: session, allPages: allPages) }
        } else {
            session.setPaper(paper, forAllPages: allPages)
        }
        dismiss()
    }
}
