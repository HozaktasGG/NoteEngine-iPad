# Original specification

The product owner's specification from the start of the project, unchanged apart from formatting. It is the reference for vision and scope. What exists today is in [FEATURE_STATUS.md](FEATURE_STATUS.md); where the implementation deliberately differs, [ARCHITECTURE.md](ARCHITECTURE.md) and [DECISIONS.md](DECISIONS.md) say why. The "attached UI reference image" is not in this repository; [DESIGN_SYSTEM.md](DESIGN_SYSTEM.md) describes it.

---

## 1. Project Overview

Build a premium, modern, fully native iPadOS note-taking application called NoteEngine.

The application should combine the best aspects of Notability, Goodnotes, GeoGebra, Wolfram Mathematica, and lightweight engineering CAD software into a single, unified digital notebook.

The primary target audience is university students, particularly mechanical engineering, electrical engineering, mathematics, physics, and other STEM students.

NoteEngine must not simply be another handwriting application. It should be a complete engineering and academic workspace where users can take handwritten notes, annotate PDFs, solve mathematical equations, create interactive graphs, draw technical diagrams, organize academic material, and prepare for exams.

The attached UI reference image represents the intended visual direction. Use it as the primary design reference throughout development.

## 2. Non-Negotiable Requirements

* Build a real native iPadOS application.
* Do not build a web application, PWA, Electron application, or WebView-based interface.
* Use Swift and SwiftUI as the primary development technologies.
* Integrate UIKit where necessary for advanced functionality and performance.
* Use Apple Pencil as the primary handwriting and drawing input.
* All essential functionality must work without an internet connection.
* No mandatory user registration.
* No authentication server.
* No Supabase, Firebase, or external database dependency.
* No subscription system.
* No mandatory cloud synchronization.
* Store all notebooks, PDFs, drawings, settings, and other user-generated content locally on the iPad.
* The application must be installable on a personal iPad through development signing or sideloading without publishing it on the App Store.
* Support both portrait and landscape orientations, with landscape as the primary productivity layout.
* Prioritize performance, reliability, data integrity, and handwriting responsiveness.

The development computer runs Windows. Therefore, maintain a workflow that allows source code editing on Windows and compilation through a compatible macOS build environment with Xcode.

Do not assume that native iPadOS compilation can be performed directly on Windows.

## 3. Technology Stack

Use the following Apple technologies where appropriate:

* Swift: Main programming language.
* SwiftUI: Application interface and navigation.
* UIKit: Advanced interface components and native integrations.
* PencilKit: Apple Pencil drawing, handwriting, and stroke management.
* PDFKit: PDF rendering, navigation, annotation, and export.
* SwiftData: Local structured metadata storage.
* FileManager: Notebook documents, PDF files, drawings, recordings, and backups.
* Core Graphics: Vector graphics, geometry, and custom drawing.
* Core Text: Advanced text rendering.
* Metal: High-performance graphics where necessary.
* Swift Charts: Suitable two-dimensional charts.
* RealityKit or Metal-based rendering: Interactive three-dimensional mathematical visualization.
* Vision: Supported handwriting and text recognition.
* Core ML: Optional on-device machine learning.
* AVFoundation: Audio recording and playback.
* Accelerate: Numerical calculations and mathematical operations.
* UniformTypeIdentifiers: Document import and export.
* OSLog: Local debugging and diagnostics.

Use modern Swift concurrency, including async/await and actors where appropriate.

Select a minimum iPadOS deployment target based on the actual device compatibility requirements. Use availability checks for newer Apple APIs.

Avoid unnecessary third-party dependencies. Any third-party mathematical library must support offline execution and have a compatible license.

## 4. Visual Design and Design System

Create a visually exceptional, premium productivity application.

The interface should feel like a combination of:

* Native Apple professional applications.
* Notability.
* Linear.
* Figma.
* Modern engineering software.

Avoid generic dashboard templates, excessive gradients, oversized buttons, unnecessary decorative elements, and interfaces that resemble websites.

Color palette

Use the following dark-mode palette as the initial design system:

* Main background: #101117
* Secondary background: #171923
* Sidebar background: #1B1D28
* Elevated surfaces: #222532
* Primary accent: #8B75FF
* Secondary accent: #648DFF
* Primary text: #F5F5F7
* Secondary text: #A0A3B1
* Subtle borders: #303342
* Success and offline-ready indicator: #48D597
* Warning: #F5B942
* Error: #F06470

Support a carefully designed light theme as well.

The notebook paper color must be independently configurable from the application theme. A user should be able to use white notebook paper while the surrounding interface remains dark.

Typography

* Use Apple’s native SF Pro typography.
* Maintain a clear visual hierarchy.
* Use SF Mono for numerical and engineering data when appropriate.
* Use compact but readable labels.
* Support accessibility text sizes.

Interface styling

* Subtle translucent surfaces.
* Carefully controlled shadows.
* Rounded corners between 8 and 14 points.
* Thin separators.
* SF Symbols or consistent custom vector icons.
* Smooth native animations.
* Responsive layout transitions.
* Contextual menus.
* Apple Pencil hover interactions on supported devices.
* Pointer interactions for trackpad and mouse users.

The interface must feel professional rather than playful.

## 5. Main Application Layout

Design the primary workspace around five configurable regions.

A. Primary navigation sidebar

The far-left sidebar should contain:

* NoteEngine logo.
* Home.
* My Notes.
* PDF Library.
* Flashcards.
* Study Mode.
* Formula Vault.
* Engineering Tools.
* Audio Recordings.
* Favorites.
* Recently Deleted.
* Settings.

Below the main navigation, display the user’s academic folders and courses.

Example courses:

* Mathematics II.
* Electrical Machines.
* Fluid Mechanics.
* Thermodynamics.
* Machine Design.
* Manufacturing Processes.
* Thesis.

Allow users to:

* Create folders and nested folders.
* Rename folders.
* Assign folder colors and icons.
* Reorder folders using drag and drop.
* Collapse folder groups.
* Move notebooks between folders.
* Pin important courses.

Display an unobtrusive offline-ready indicator at the bottom.

The sidebar must be collapsible and resizable.

B. Notebook browser

The second panel displays the notebooks belonging to the selected folder.

Include:

* Search bar.
* New notebook button.
* All, Recent, and Favorites filters.
* Sorting by name, creation date, and modification date.
* Grid and list layouts.
* Notebook cover previews.
* Last modification date.
* Page count.
* Favorite indicator.
* Context menus.
* Multi-selection.

Users must be able to duplicate, rename, move, export, archive, and delete notebooks.

C. Main notebook canvas

The central workspace is the most important part of the application.

It should display:

* Handwritten notes.
* PDF pages.
* Typed text.
* Images.
* Mathematical equations.
* Engineering diagrams.
* Interactive graphs.
* Embedded study cards.
* Other editable notebook objects.

The canvas must support smooth zooming, panning, scrolling, page navigation, and Apple Pencil input.

When both sidebars are collapsed, the canvas should occupy almost the entire screen.

D. Engineering tools sidebar

Create a compact right-side toolbar containing:

* Math.
* Graph.
* CAD.
* Circuit.
* Free Body Diagram.
* Units.
* Convert.
* Calculator.
* Layers.
* Formula Library.
* AI Assistant.

Selecting a tool should open a contextual floating panel or expandable sidebar.

Do not permanently cover large areas of the writing canvas.

E. Bottom navigation

Include:

* Page thumbnails.
* Current page number.
* Add page button.
* Page overview.
* Zoom percentage.
* Zoom controls.
* Fit-to-page button.
* Full-screen mode.

Allow the entire bottom panel to be hidden.

## 6. Multi-Notebook Workspace

Implement a browser-style tab system at the top of the editor.

Users should be able to:

* Open multiple notebooks simultaneously.
* Switch between notebooks without returning to the library.
* Reorder tabs.
* Close individual tabs.
* Restore recently closed tabs.
* Preserve scroll position and zoom level independently for each notebook.

Implement a split-workspace mode.

Example:

* Left panel: lecture PDF.
* Right panel: handwritten solution notebook.
* Optional third panel: formula reference sheet.

Support resizable horizontal and vertical splits.

Allow drag and drop between open documents.

## 7. Handwriting and Apple Pencil Engine

The handwriting experience is the highest-priority feature.

Use PencilKit as the initial foundation. Extend it with custom rendering and object management when PencilKit alone cannot support advanced requirements.

Support:

* Pressure sensitivity.
* Tilt sensitivity.
* Low-latency stroke rendering.
* Palm rejection.
* Smooth curves.
* Variable stroke widths.
* Apple Pencil double-tap on supported devices.
* Apple Pencil squeeze on supported devices.
* Apple Pencil hover previews on supported devices.
* Configurable finger drawing.
* Left-handed and right-handed interface modes.

Provide the following writing tools:

* Ballpoint pen.
* Fountain pen.
* Pencil.
* Technical pen.
* Brush pen.
* Highlighter.
* Marker.
* Laser pointer.
* Object eraser.
* Partial-stroke eraser.
* Lasso selection.

Each writing tool should support appropriate customization:

* Color.
* Thickness.
* Opacity.
* Pressure response.
* Stroke smoothing.
* Preset configurations.

Allow users to create custom pen presets and pin their favorite pens to the toolbar.

The writing experience should remain responsive even in large notebooks containing hundreds of pages.

Do not render every page simultaneously. Use viewport-based rendering and page virtualization.

## 8. Notebook and Paper System

Support multiple document types:

* Standard paginated notebook.
* Imported PDF notebook.
* Infinite canvas.
* Mixed-content notebook.

Provide paper templates including:

* Blank.
* Lined.
* Squared.
* Engineering grid.
* Dot grid.
* Isometric grid.
* Polar coordinates.
* Logarithmic graph paper.
* Cornell notes.
* Music notation.
* Custom paper templates.

Allow users to customize:

* Page dimensions.
* Paper orientation.
* Background color.
* Grid spacing.
* Line thickness.
* Grid opacity.
* Margins.
* Header and footer.

Support A4, A3, US Letter, and custom dimensions.

Users should be able to insert, duplicate, delete, reorder, and rotate pages.

Support continuous vertical scrolling and individual page navigation.

## 9. Advanced Layer System

Implement a professional layer system inspired by design and CAD applications.

Possible layers include:

* PDF background.
* Paper template.
* Handwriting.
* Highlighting.
* Technical drawings.
* Mathematical objects.
* Images.
* Typed text.
* Personal annotations.

Users should be able to:

* Create layers.
* Rename layers.
* Reorder layers.
* Lock layers.
* Hide layers.
* Change layer opacity.
* Duplicate layers.
* Merge compatible layers.
* Select an active editing layer.

Implement selective erasing.

For example, the user should be able to erase handwritten calculations without deleting the original engineering diagram or PDF background.

The document architecture must support multiple layers from the beginning, even if the full layer-management interface is introduced in a later development phase.

## 10. Advanced Selection and Editing

Create an intelligent lasso system.

Users should be able to select:

* Handwritten strokes.
* Typed text.
* Images.
* Mathematical equations.
* Technical drawings.
* Graphs.
* Entire object groups.

Support:

* Move.
* Resize.
* Rotate.
* Duplicate.
* Copy and paste.
* Cut.
* Group and ungroup.
* Alignment.
* Distribution.
* Color replacement.
* Layer transfer.
* Save selection as reusable component.

Implement selection filters.

For example, select only red handwriting, only mathematical equations, or only objects belonging to a specific layer.

Provide multi-step undo and redo.

## 11. PDF Library and Annotation

PDF handling must be a core feature rather than an optional addition.

Allow users to import PDFs through:

* Files application.
* Native share sheet.
* Drag and drop.
* Local device storage.
* Document picker.

Support:

* PDF navigation.
* Search within searchable PDFs.
* Bookmarks.
* Table of contents.
* Page thumbnails.
* Highlighting.
* Handwritten annotation.
* Text comments.
* Images and stickers.
* Custom bookmarks.
* Page rotation.
* Page extraction.
* PDF merging.
* Blank page insertion.
* Page reordering.
* Side-by-side document comparison.

Preserve the original PDF independently from editable annotations.

Users should be able to export either the original PDF or a flattened annotated PDF.

Exercise extraction

Create a dedicated feature that allows users to select a question or diagram from a lecture PDF and insert it into another notebook.

Preserve the source document and page reference.

Allow users to automatically insert a blank solution area below the extracted question.

## 12. Mathematics Engine

Create a dedicated offline mathematics engine.

Support numerical calculations first, followed by more advanced symbolic mathematics.

The eventual feature set should include:

* Basic arithmetic.
* Fractions.
* Powers and roots.
* Trigonometry.
* Logarithms.
* Complex numbers.
* Matrices.
* Determinants.
* Vector operations.
* Linear equation systems.
* Polynomial equations.
* Numerical differentiation.
* Numerical integration.
* Symbolic differentiation.
* Symbolic integration where supported.
* Limits.
* Partial derivatives.
* Gradients.
* Jacobian matrices.
* Hessian matrices.
* Eigenvalues and eigenvectors.
* Taylor series.
* Unit conversions.

Allow users to enter mathematical expressions using:

* A dedicated mathematical keyboard.
* LaTeX.
* Typed expressions.
* Recognized handwriting where supported.

Create editable equation objects inside notebooks.

Example:

The user writes or enters:

f(x,y) = x² − y²

The application can calculate the gradient, identify critical points, and generate an interactive surface plot when the relevant solver supports those operations.

Never present an unsupported or unverified mathematical result as correct.

Clearly distinguish exact symbolic results from numerical approximations.

Do not assume that Apple’s handwriting recognition APIs provide a complete mathematical equation recognition engine. Implement mathematical handwriting recognition as a separate, progressively developed subsystem.

## 13. Interactive 2D and 3D Graphs

Develop an offline graphing engine.

2D graphing

Support:

* Cartesian functions.
* Parametric curves.
* Polar functions.
* Implicit curves where supported.
* Multiple functions on one graph.
* Coordinate axes.
* Grid configuration.
* Adjustable domains.
* Intersections.
* Roots.
* Tangent lines.
* Derivative visualization.
* Integral area visualization.
* Data point plotting.

3D graphing

Support:

* Surfaces defined by z = f(x,y).
* Parametric surfaces.
* Three-dimensional curves.
* Vector fields.
* Gradient visualization.
* Tangent planes.
* Contour plots.
* Surface meshes.

Users should be able to:

* Rotate graphs.
* Pan.
* Zoom.
* Change viewing angles.
* Adjust mathematical parameters.
* Toggle mesh and surface rendering.
* Change colors.
* Display axis labels.
* Inspect coordinate values.

Graphs must be embedded as interactive notebook objects, not merely static screenshots.

The user should be able to reopen a notebook and continue interacting with previously created graphs.

Support static graph export when exporting a notebook to PDF.

## 14. Lightweight CAD and Technical Drawing Toolkit

Create a simplified two-dimensional engineering sketch environment.

This is not intended to replace full CAD software such as SolidWorks.

Provide:

* Straight lines.
* Polylines.
* Circles.
* Arcs.
* Ellipses.
* Rectangles.
* Polygons.
* Splines.
* Construction lines.
* Centerlines.
* Hatching.
* Dimension lines.
* Angle measurements.

Implement:

* Grid snapping.
* Endpoint snapping.
* Midpoint snapping.
* Center snapping.
* Intersection snapping.
* Horizontal and vertical alignment.
* Parallel constraints.
* Perpendicular constraints.
* Tangency constraints.
* Equal-length constraints.
* Coincident constraints.

Provide an interactive ruler, compass, and protractor.

Allow users to convert approximate handwritten shapes into precise geometric objects.

Store technical drawings as editable vector objects.

Develop the geometric constraint solver progressively. Do not claim that advanced parametric CAD constraints are supported until they are actually implemented and tested.

## 15. Free Body Diagram Toolkit

Create a dedicated mechanical engineering diagram editor.

Include reusable elements such as:

* Force vectors.
* Moments.
* Torque arrows.
* Distributed loads.
* Point loads.
* Beams.
* Pin supports.
* Roller supports.
* Fixed supports.
* Springs.
* Dampers.
* Mass blocks.
* Pulleys.
* Gears.
* Shafts.
* Bearings.
* Coordinate systems.

Users should be able to modify:

* Force magnitude.
* Direction.
* Angle.
* Labels.
* Units.
* Attachment points.
* Scale.

Automatically display force components where requested.

In later development phases, support basic static equilibrium calculations for appropriately defined systems.

## 16. Electrical Engineering Toolkit

Provide an editable electrical schematic library.

Include:

* Resistors.
* Capacitors.
* Inductors.
* Voltage sources.
* Current sources.
* Ground symbols.
* Switches.
* Transformers.
* Diodes.
* Motors.
* Generators.
* Three-phase sources.
* Star connections.
* Delta connections.

Support wire snapping and connection points.

Provide dedicated tools for:

* Phasor diagrams.
* Power triangles.
* Complex impedance calculations.
* Star-delta transformations.
* Basic AC circuit calculations.
* Three-phase power calculations.

An advanced circuit solver may be introduced later, but the first version should prioritize reliable schematic drawing.

## 17. Engineering Calculator and Unit Converter

Build a floating calculator that can be opened without leaving the notebook.

Support:

* Scientific calculations.
* Calculation history.
* Variables.
* Engineering notation.
* Complex numbers.
* Degrees and radians.
* Significant figures.
* Copying results directly into notebooks.

Create an offline unit conversion engine.

Include:

* Length.
* Area.
* Volume.
* Mass.
* Time.
* Velocity.
* Acceleration.
* Force.
* Pressure.
* Torque.
* Energy.
* Power.
* Temperature.
* Electrical units.
* Angular velocity.
* Flow rate.
* Density.
* Dynamic and kinematic viscosity.

Support compound engineering units and dimensional consistency checks where implemented.

## 18. Formula Vault

Create a personal engineering formula library.

Users should be able to save formulas from notebooks and organize them by subject.

Each formula can contain:

* Name.
* Mathematical expression.
* Variable definitions.
* Units.
* Explanation.
* Example calculation.
* Source notebook.
* Source page.
* Tags.

Allow users to search, favorite, edit, and reuse formulas.

Provide the ability to insert a saved formula directly into the active notebook.

Allow users to generate a personalized formula sheet and export it as a PDF.

## 19. Study Mode and Exam Preparation

Create a dedicated academic study system.

Active recall

Allow users to hide selected regions of their notes.

For example, hide the solution of an exercise while keeping the original question visible.

Reveal the answer when requested.

Flashcards

Support:

* Text flashcards.
* Handwritten flashcards.
* Image flashcards.
* Mathematical flashcards.
* Diagram-based flashcards.
* PDF-region flashcards.

Implement a local spaced repetition system.

Exam mode

Allow users to create practice exams using selected questions from their notebooks and PDFs.

Include:

* Countdown timer.
* Optional per-question time limits.
* Hidden solutions.
* Question navigation.
* Manual correctness marking.
* Exam history.
* Performance statistics.
* Frequently missed questions.

All study history must be stored locally.

## 20. Audio Recording and Lecture Synchronization

Allow users to record lectures directly inside notebooks.

Support:

* Start, pause, resume, and stop.
* Recording waveform.
* Playback speed.
* Audio timeline.
* Recording bookmarks.
* Local audio storage.

Associate handwriting events with recording timestamps.

When the user selects a handwritten stroke or note region, allow playback from the corresponding lecture moment.

Support optional offline speech transcription when available on the target device.

Request microphone permissions only when needed.

## 21. Connected Notes and Knowledge Graph

Allow users to create internal links between:

* Notebooks.
* Pages.
* Formulas.
* Selected handwriting regions.
* PDF sections.
* Flashcards.

Support backlinks.

Example:

A formula in a Fluid Mechanics notebook can link directly to the corresponding derivation in a Mathematics notebook.

Provide an optional knowledge graph visualization showing relationships between academic concepts and documents.

All links must remain functional offline.

## 22. Offline Intelligence and AI

Implement AI functionality as an optional advanced module.

The core application must never depend on an AI model.

Potential features include:

* Handwriting recognition.
* Handwritten note search.
* Mathematical expression recognition.
* LaTeX conversion.
* Note summarization.
* Automatic flashcard generation.
* Automatic practice question generation.
* Local speech transcription.
* Semantic search.
* Question answering based on local notes.
* Handwriting cleanup.
* Automatic topic classification.

Use supported on-device Apple frameworks or compatible local models.

Do not send user notes, PDFs, recordings, or handwriting to external AI services.

Check hardware compatibility, memory availability, model size, and performance before enabling advanced local AI features.

Provide clear fallback behavior when a feature is unavailable on the current iPad.

Never simulate AI functionality using hardcoded fake results.

## 23. Search System

Implement a unified local search engine.

Search across:

* Notebook titles.
* Folder names.
* Tags.
* Typed text.
* PDF text.
* Recognized handwriting.
* Saved formulas.
* Flashcards.
* Audio transcripts when available.

Search results should display:

* Document name.
* Matching content.
* Page number.
* Content type.
* Relevant preview.

Selecting a result should navigate directly to the corresponding location.

Use incremental background indexing to avoid blocking the writing experience.

## 24. Local Data Architecture

Design a modular, versioned document format.

Use SwiftData for structured metadata where appropriate and file-based storage for large binary assets.

Suggested data entities:

* Workspace.
* Folder.
* Notebook.
* Page.
* Layer.
* CanvasObject.
* DrawingObject.
* TextObject.
* ImageObject.
* PDFObject.
* EquationObject.
* GraphObject.
* CADObject.
* AudioRecording.
* Formula.
* Flashcard.
* StudySession.
* DocumentLink.
* UserSettings.

Use stable UUIDs for all persistent entities.

Each notebook should contain or reference:

* Notebook metadata.
* Page definitions.
* Layer definitions.
* PencilKit drawing data.
* Vector objects.
* Imported PDF assets.
* Images.
* Graph definitions.
* Mathematical expressions.
* Audio references.
* Document links.
* Version information.

Create a custom notebook package format, such as .noteengine.

Include a manifest with a schema version.

Implement migration support so future application updates do not make existing notebooks unreadable.

Avoid storing large binary files directly inside the metadata database.

## 25. Data Safety, Autosave, and Backup

Data integrity is a critical requirement.

Implement:

* Automatic saving.
* Atomic file writes.
* Debounced background saving.
* Save operations when the application enters the background.
* Recovery after unexpected termination.
* Document integrity validation.
* Recently Deleted folder.
* Notebook version history.
* Manual backups.
* Full workspace backups.
* Backup restoration.

Allow users to export their entire workspace as a portable backup file through the Files application.

Backups must include the actual documents and assets, not only database metadata.

The user must be able to restore notebooks after reinstalling the application.

Do not rely exclusively on the application’s sandbox for permanent data safety.

Because the application may be sideloaded, expired development signatures must not be treated as a reason to delete the application or its local data.

## 26. Import and Export

Support appropriate import formats:

* PDF.
* PNG.
* JPEG.
* HEIC.
* Plain text.
* NoteEngine documents.

Support appropriate export formats:

* Annotated PDF.
* PNG.
* JPEG.
* SVG for compatible vector objects.
* Plain text.
* LaTeX.
* CSV for suitable mathematical datasets.
* Native NoteEngine document.
* Complete workspace backup.

Use native iPadOS sharing and document picker interfaces.

Preserve editable objects in the native document format.

Do not claim that PDF export preserves interactive graph behavior or editable CAD constraints.

## 27. Performance Requirements

Prioritize the following:

* Minimal perceived Apple Pencil latency.
* Smooth canvas interaction.
* Responsive zooming and panning.
* Efficient rendering of large PDF documents.
* Efficient memory usage.
* Fast notebook opening.
* Background thumbnail generation.
* Page virtualization.
* Lazy loading.
* Incremental indexing.
* Cancellation of unnecessary background tasks.

Never load all notebook pages and assets into memory simultaneously.

Separate the document model from the rendering system.

Use profiling and real-device testing to identify performance bottlenecks.

Do not make unsupported performance guarantees before testing on the target iPad.

## 28. Accessibility and Native iPad Experience

Support:

* VoiceOver where applicable.
* Dynamic Type.
* Keyboard shortcuts.
* External keyboards.
* Trackpad and mouse input.
* Left-handed writing mode.
* Right-handed writing mode.
* Configurable toolbar positioning.
* High-contrast options.
* Reduced-motion preferences.
* Native drag and drop.
* Native context menus.
* Supported iPadOS multitasking and windowing capabilities.

The user should be able to place writing tools on either side of the screen.

## 29. Settings

Create a comprehensive settings area containing:

* Appearance.
* Light and dark themes.
* Accent color.
* Default paper template.
* Default pen settings.
* Apple Pencil settings.
* Handedness.
* Gesture customization.
* Toolbar customization.
* Autosave preferences.
* Storage management.
* Backup and restore.
* Mathematical preferences.
* Default units.
* Degree and radian settings.
* Local AI model management.
* Accessibility.
* Application information.

Display local storage usage by category.

## 30. Software Architecture

Use a modular, maintainable architecture.

Suggested project structure:

```
NoteEngine/
    App/
    Core/
        Models/
        Persistence/
        DocumentEngine/
        Rendering/
        Utilities/
        DesignSystem/
    Features/
        Library/
        NotebookEditor/
        PencilEngine/
        PDFEngine/
        LayerManager/
        MathEngine/
        GraphEngine/
        CADEngine/
        CircuitEngine/
        EngineeringTools/
        FormulaVault/
        StudyMode/
        Flashcards/
        Audio/
        KnowledgeGraph/
        OfflineAI/
        Search/
        Settings/
    Shared/
        Components/
        Extensions/
        Resources/
    Tests/
    UITests/
```

Use MVVM or an equivalent clearly structured architecture.

Keep business logic independent from SwiftUI views.

Use protocols and dependency injection where useful.

Avoid massive view files and tightly coupled feature implementations.

The canvas engine should support an extensible object model so future tools can be added without rewriting the entire notebook editor.

## 31. Development Roadmap

Do not attempt to implement the entire application in a single development step.

Phase 1 — Native foundation

Implement:

* Xcode project.
* Design system.
* Main navigation.
* Folder management.
* Notebook library.
* Notebook editor.
* PencilKit integration.
* Basic writing tools.
* Page management.
* Local persistence.
* Autosave.
* PDF import.
* Basic PDF annotation.
* Native document export.
* Backup and restore.

At the end of Phase 1, the application must be a genuinely usable offline notebook.

Phase 2 — Advanced notebook editor

Implement:

* Custom toolbars.
* Layer system.
* Advanced selection.
* Multi-notebook tabs.
* Split workspace.
* Advanced PDF tools.
* Infinite canvas.
* Custom paper templates.
* Version history.
* Improved rendering performance.

Phase 3 — Engineering toolkit

Implement:

* Scientific calculator.
* Unit converter.
* Formula Vault.
* Mathematical expression objects.
* Numerical mathematics.
* 2D graphs.
* 3D graphs.
* Technical drawing.
* Free body diagrams.
* Electrical schematics.
* Progressive geometric constraint support.

Phase 4 — Academic productivity

Implement:

* Flashcards.
* Spaced repetition.
* Active recall.
* Exam mode.
* Audio recording.
* Lecture synchronization.
* Internal document links.
* Knowledge graph.
* Study statistics.

Phase 5 — Offline intelligence

Implement:

* Handwriting recognition.
* Handwritten search.
* Mathematical handwriting recognition.
* Local transcription.
* On-device summarization.
* Automatic flashcard generation.
* Local semantic search.
* Optional local note assistant.

Advanced features must be introduced only after the previous foundation is stable.

## 32. Build and Installation Workflow

The application is intended for personal use and does not need to be published on the App Store.

Prepare a standard Xcode-compatible project.

Document:

* Required Xcode version.
* Minimum supported iPadOS version.
* Dependencies.
* Bundle identifier configuration.
* Development signing.
* Apple Developer account configuration.
* Physical iPad installation.
* Developer Mode requirements where applicable.
* IPA generation.
* Compatible sideloading options.
* Application signature renewal.
* Safe application updates without losing local documents.

Support source code editing on Windows while using a compatible macOS environment for compilation.

Provide a README containing detailed setup and build instructions.

Never attempt to bypass Apple’s code-signing or device-security mechanisms.

## 33. Testing Requirements

Create unit tests for:

* Document serialization.
* Data migration.
* Notebook creation.
* Page management.
* Layer management.
* Mathematical calculations.
* Unit conversions.
* Graph expression evaluation.
* Backup creation.
* Backup restoration.

Create UI tests for:

* Creating a notebook.
* Opening a notebook.
* Navigating between pages.
* Importing a PDF.
* Changing tools.
* Switching tabs.
* Exporting a notebook.
* Restoring a backup.

Perform real-device testing for Apple Pencil behavior, handwriting latency, memory usage, and large PDF performance.

Test the application in airplane mode.

Test unexpected application termination and subsequent document recovery.

## 34. Instructions for the AI Coding Agent

Act as a senior iPadOS software engineer, software architect, UI/UX designer, and computational engineering developer.

Before writing implementation code:

1. Analyze the entire specification.
2. Analyze the attached visual reference.
3. Identify technical dependencies and hardware limitations.
4. Propose a maintainable architecture.
5. Define the initial document format.
6. Establish the visual design system.
7. Create a detailed implementation roadmap.
8. Identify features requiring custom engines rather than existing Apple frameworks.
9. Begin with Phase 1.

Do not reduce the project to a simple demonstration application.

Do not replace native functionality with a website.

Do not create fake buttons that pretend to implement unavailable features.

Features that are not implemented yet must be clearly identified as planned, disabled, or omitted until ready.

Do not introduce unnecessary external services.

Do not compromise local data safety.

After each implementation milestone:

* Explain what was implemented.
* List the files created or modified.
* Identify known limitations.
* Explain how to build and test the current version.
* Report actual test results.
* Identify the next development milestone.

If a compilation environment is unavailable, clearly state that the code has not been compiled or verified.

Maintain the visual quality shown in the reference image throughout development.

## 35. Final Product Vision

NoteEngine should become a premium native iPad application that combines:

* The handwriting experience of Notability.
* The document organization of Goodnotes.
* The mathematical visualization of GeoGebra.
* Selected computational capabilities of mathematical software.
* Lightweight technical drawing tools inspired by CAD applications.
* Engineering formula management.
* An integrated academic study environment.
* Optional private, on-device intelligence.

The final product must feel like a professional engineering notebook designed specifically for the iPad.

It must be beautiful, fast, reliable, modular, and genuinely useful for daily university work.

The user must remain in complete control of their documents and be able to use the application without an internet connection.

Start by designing the architecture and implementing the native application foundation described in Phase 1.
