import XCTest
@testable import SMCore

final class CursorModelsTests: XCTestCase {
    private let json = """
    {
      "aiSettings": {
        "modelOverrideEnabled": ["claude-opus-5-5", "claude-haiku-5-5", "auto-smart", "gemini-4-neon", "claude-sonnet-5-5", "grok-4.6"],
        "modelOverrideDisabled": ["composer-2.5"]
      },
      "availableDefaultModels2": [
        {"name": "auto-smart", "clientDisplayName": "Auto"},
        {"name": "composer-2.5", "clientDisplayName": "Composer 2.5"},
        {"name": "claude-opus-5-5", "clientDisplayName": "Claude Opus 5.5"},
        {"name": "gemini-4-neon", "clientDisplayName": "Gemini 4 Neon"},
        {"name": "claude-sonnet-5-5", "clientDisplayName": "Claude Sonnet 5.5"},
        {"name": "claude-haiku-5-5", "clientDisplayName": "Claude Haiku 5.5"},
        {"name": "grok-4.6", "clientDisplayName": "Grok 4.6"}
      ]
    }
    """

    func testParseReadsEnabledIdsAndCatalog() throws {
        let settings = try XCTUnwrap(CursorModelSettings.parse(Data(json.utf8)))
        XCTAssertEqual(settings.enabled.count, 6)
        XCTAssertEqual(settings.catalog.count, 7)
        XCTAssertEqual(settings.catalog[1], CursorModel(id: "composer-2.5", displayName: "Composer 2.5"))
    }

    func testParseRejectsNonJSON() {
        XCTAssertNil(CursorModelSettings.parse(Data("não é json".utf8)))
    }

    func testPresetsKeepOnlyEnabledModelsSortedLightestFirst() throws {
        let settings = try XCTUnwrap(CursorModelSettings.parse(Data(json.utf8)))
        let labels = CursorModelMenu.presets(for: settings).map(\.label)
        XCTAssertEqual(labels, ["Auto", "Claude Haiku 5.5", "Claude Sonnet 5.5", "Claude Opus 5.5", "Gemini 4 Neon", "Grok 4.6"])
    }

    func testPresetsSearchTextIsTheDisplayName() throws {
        let settings = try XCTUnwrap(CursorModelSettings.parse(Data(json.utf8)))
        let haiku = try XCTUnwrap(CursorModelMenu.presets(for: settings).first { $0.label == "Claude Haiku 5.5" })
        XCTAssertEqual(haiku.search, "Claude Haiku 5.5")
    }

    func testEnabledIdMissingFromCatalogIsSkipped() {
        let settings = CursorModelSettings(enabled: ["ghost-model"], catalog: [])
        XCTAssertTrue(CursorModelMenu.presets(for: settings).isEmpty)
    }
}
