import XCTest
@testable import NoteEngineCore

final class SerializationTests: XCTestCase {
    private func roundTrip<T: Codable & Equatable>(_ value: T, file: StaticString = #filePath, line: UInt = #line) throws {
        let decoded = try DocumentCoding.decode(T.self, from: DocumentCoding.encode(value))
        XCTAssertEqual(decoded, value, file: file, line: line)
    }

    func testDocumentRoundTrip() throws {
        let asset = AssetRecord(fileExtension: "pdf", originalName: "Ders 1 – Akışkanlar.pdf")
        let object = CanvasObject(type: "text", x: 1, y: 2.5, width: 30, height: 40, payload: .object(["text": .string("ΔP = ½ρv²")]))
        let document = NotebookDocument(
            pages: [
                Page(size: .a4, background: .paper(Paper(template: .isometric, color: PaperColor.dark.color))),
                Page(size: .usLetter, background: .pdf(assetID: asset.id, pageIndex: 3, rotation: 90),
                     layers: [Layer(name: "Notes", objects: [object]), Layer(isVisible: false, isLocked: true, opacity: 0.3)]),
            ],
            assets: [asset], defaultPaper: Paper(), defaultPageSize: .a4)
        try roundTrip(document)
    }

    func testManifestKeepsDatesExactly() throws {
        for offset in stride(from: 0.0, to: 1.0, by: 0.037) {
            let date = Date(timeIntervalSince1970: ((1_798_000_000 + offset) * 1000).rounded() / 1000)
            var manifest = NotebookManifest(title: "T", createdAt: date, pageCount: 1)
            manifest.deletedAt = .documentNow
            try roundTrip(manifest)
        }
    }

    func testUnknownObjectTypesSurvive() throws {
        let json = """
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","type":"graph3d.v9","x":0,"y":0,"width":10,"height":10,"rotation":0,
         "payload":{"expr":"x^2-y^2","range":[-2,2.5],"mesh":true,"note":null,"n":9007199254740993}}
        """
        let object = try DocumentCoding.decode(CanvasObject.self, from: Data(json.utf8))
        XCTAssertEqual(object.type, "graph3d.v9")
        XCTAssertEqual(object.payload["n"], .integer(9_007_199_254_740_993))
        try roundTrip(object)
    }

    func testColors() {
        XCTAssertEqual(HexColor("#8B75FF"), HexColor(rgb: 0x8B75FF))
        XCTAssertEqual(HexColor("8b75ff80")?.alpha, 0x80)
        XCTAssertEqual(HexColor(red: 1, green: 2, blue: 3, alpha: 4).hexString, "#01020304")
        for invalid in ["", "#12345", "#GGGGGG", "#+12345", "#1234567"] { XCTAssertNil(HexColor(invalid), invalid) }
    }

    func testSettingsTolerateMissingAndInvalidValues() throws {
        let settings = try DocumentCoding.decode(
            AppSettings.self, from: Data(#"{"theme":"sepia","allowsFingerDrawing":true}"#.utf8))
        XCTAssertEqual(settings.theme, .dark)
        XCTAssertTrue(settings.allowsFingerDrawing)
        var changed = AppSettings()
        changed.tools.select(.lasso)
        changed.tools.setStyle(PenStyle(color: HexColor(rgb: 0xFF0000), width: 5), for: .fountain)
        changed.lastBackupAt = .documentNow
        try roundTrip(changed)
    }

    // MARK: Migration

    private struct Sample: Codable, Equatable { var schemaVersion: Int; var name: String; var count: Int }

    private let migrator = SchemaMigrator(currentVersion: 3, steps: [
        1: { json in json["name"] = json["title"]; json["title"] = nil },
        2: { json in json["count"] = .integer(7) },
    ])

    func testMigrationRunsEveryStepInOrder() throws {
        let old = Data(#"{"schemaVersion":1,"title":"Gears"}"#.utf8)
        XCTAssertEqual(try migrator.decode(Sample.self, from: old), Sample(schemaVersion: 3, name: "Gears", count: 7))
        let newer = Data(#"{"schemaVersion":2,"name":"Fluid"}"#.utf8)
        XCTAssertEqual(try migrator.decode(Sample.self, from: newer), Sample(schemaVersion: 3, name: "Fluid", count: 7))
    }

    func testNewerAndUnmigratableVersionsAreRefused() {
        XCTAssertThrowsError(try migrator.decode(Sample.self, from: Data(#"{"schemaVersion":4}"#.utf8))) {
            XCTAssertEqual($0 as? NoteEngineError, .newerSchema(found: 4, supported: 3))
        }
        XCTAssertThrowsError(try migrator.decode(Sample.self, from: Data(#"{"schemaVersion":0}"#.utf8))) {
            XCTAssertEqual($0 as? NoteEngineError, .missingMigration(from: 0))
        }
    }

    /// Freezes the version 1 format. If this fails, existing notebooks would stop opening: add a
    /// migration step instead of changing the fixture.
    func testVersion1FixtureStillDecodes() throws {
        let document = """
        {"assets":[{"fileName":"11111111-1111-1111-1111-111111111111.pdf","id":"11111111-1111-1111-1111-111111111111","originalName":"a.pdf"}],
         "defaultPageSize":{"height":841.89,"width":595.28},
         "defaultPaper":{"color":"#FDFDFFFF","lineWidth":0.5,"ruleColor":"#9AA6D873","spacing":14.17,"template":"squared"},
         "pages":[{"activeLayerID":"33333333-3333-3333-3333-333333333333",
           "background":{"assetID":"11111111-1111-1111-1111-111111111111","pageIndex":0,"rotation":90,"type":"pdf"},
           "id":"22222222-2222-2222-2222-222222222222",
           "layers":[{"id":"33333333-3333-3333-3333-333333333333","isLocked":false,"isVisible":true,"name":"Handwriting","objects":[],"opacity":1}],
           "size":{"height":595.28,"width":841.89}}],
         "schemaVersion":1}
        """
        let decoded = try SchemaMigrator.document.decode(NotebookDocument.self, from: Data(document.utf8))
        XCTAssertEqual(decoded.pages.count, 1)
        XCTAssertNoThrow(try NotebookPackage.validate(decoded))
        let manifest = """
        {"createdAt":"2026-12-27T09:20:00.123Z","id":"44444444-4444-4444-4444-444444444444","isArchived":false,"isFavorite":true,
         "kind":"pdf","modifiedAt":"2026-12-27T09:20:00Z","pageCount":1,"schemaVersion":1,"tags":["EM"],"title":"Three Phase"}
        """
        XCTAssertEqual(try SchemaMigrator.manifest.decode(NotebookManifest.self, from: Data(manifest.utf8)).title, "Three Phase")
    }

    // MARK: Ink container

    func testInkFileDetectsDamage() throws {
        let payload = Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let file = InkFile.wrap(payload)
        XCTAssertEqual(try InkFile.unwrap(file), payload)
        XCTAssertEqual(try InkFile.unwrap(InkFile.wrap(Data())), Data())
        var flipped = file
        flipped[2500] ^= 1
        for damaged in [flipped, file.dropLast(), file + [0], Data(), Data("PKDrawing".utf8)] {
            XCTAssertThrowsError(try InkFile.unwrap(Data(damaged)))
        }
    }

    func testCRC32MatchesReferenceValue() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF4_3926)
    }
}
