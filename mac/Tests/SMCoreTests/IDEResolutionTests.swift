import XCTest
@testable import SMCore

final class IDEProductInfoTests: XCTestCase {
    private func product(_ json: String) throws -> IDEProductInfo {
        try XCTUnwrap(IDEProductInfo.parse(Data(json.utf8)))
    }

    func testParsesTheFieldsAVSCodeBuildShips() throws {
        let p = try product("""
        {"nameShort":"Cursor","nameLong":"Cursor","applicationName":"cursor","dataFolderName":".cursor",
         "darwinBundleIdentifier":"com.todesktop.230313mzl4w4u92","urlProtocol":"cursor","updateUrl":"https://api2.cursor.sh/updates"}
        """)
        XCTAssertEqual(p.nameShort, "Cursor")
        XCTAssertEqual(p.dataFolderName, ".cursor")
        XCTAssertEqual(p.applicationName, "cursor")
        XCTAssertTrue(p.isCursorFamily)
    }

    func testARenamedCursorBuildIsCursorFamily() throws {
        let p = try product("""
        {"nameShort":"Grok Build","nameLong":"Grok Build","applicationName":"grok-build","dataFolderName":".cursor",
         "darwinBundleIdentifier":"ai.x.grokbuild"}
        """)
        XCTAssertTrue(p.isCursorFamily)
        XCTAssertEqual(p.userDataFolderCandidates, ["Grok Build", "grok-build", "cursor"])
    }

    func testAVendorKeyIsEnough() throws {
        XCTAssertTrue(try product(#"{"nameShort":"Grok Build","cursorWebsite":"x"}"#).isCursorFamily)
    }

    func testVSCodeIsNotCursorFamily() throws {
        let p = try product("""
        {"nameShort":"Code","nameLong":"Visual Studio Code","applicationName":"code","dataFolderName":".vscode",
         "darwinBundleIdentifier":"com.microsoft.VSCode","urlProtocol":"vscode"}
        """)
        XCTAssertFalse(p.isCursorFamily)
    }

    func testInvalidJSONIsNil() {
        XCTAssertNil(IDEProductInfo.parse(Data("[]".utf8)))
        XCTAssertNil(IDEProductInfo.parse(Data("not json".utf8)))
    }

    func testDetectMakesACursorBuildCursorType() {
        let grok = IDEProductInfo(nameShort: "Grok Build", dataFolderName: ".cursor")
        XCTAssertEqual(IDETarget.detect(bundleID: "ai.x.grokbuild", name: "Grok Build", product: grok).driver, .cursor)
        XCTAssertEqual(IDETarget.detect(bundleID: "ai.x.grokbuild", name: "Grok Build").driver, .generic)
        XCTAssertEqual(IDETarget.detect(bundleID: "com.microsoft.VSCode", name: "Code",
                                        product: IDEProductInfo(nameShort: "Code")).driver, .vscodeFamily)
    }
}

final class IDEStatePathTests: XCTestCase {
    private let support = "/Users/me/Library/Application Support"

    func testCandidatesFollowTheProductThenTheAppThenCursor() {
        let p = IDEProductInfo(nameShort: "Grok Build", nameLong: "Grok Build", dataFolderName: ".grok")
        XCTAssertEqual(IDEStatePath.candidates(product: p, appName: "Grok Build", applicationSupport: support), [
            "\(support)/Grok Build/User/globalStorage/state.vscdb",
            "\(support)/grok/User/globalStorage/state.vscdb",
            "\(support)/Cursor/User/globalStorage/state.vscdb",
        ])
    }

    func testResolvePicksTheFirstThatExists() {
        let p = IDEProductInfo(nameShort: "Grok Build")
        let hit = IDEStatePath.resolve(product: p, appName: nil, applicationSupport: support) {
            $0 == "\(self.support)/Grok Build/User/globalStorage/state.vscdb"
        }
        XCTAssertEqual(hit.path, "\(support)/Grok Build/User/globalStorage/state.vscdb")
        XCTAssertTrue(hit.found)
    }

    func testResolveFallsBackToCursorsPath() {
        let r = IDEStatePath.resolve(product: IDEProductInfo(nameShort: "Grok Build"), appName: nil,
                                     applicationSupport: support + "/") { $0.contains("/Cursor/") }
        XCTAssertEqual(r.path, "\(support)/Cursor/User/globalStorage/state.vscdb")
        XCTAssertTrue(r.found)
        let none = IDEStatePath.resolve(product: nil, appName: nil, applicationSupport: support) { _ in false }
        XCTAssertEqual(none.path, "\(support)/Cursor/User/globalStorage/state.vscdb")
        XCTAssertFalse(none.found)
    }

    func testNamesWithSlashesOrDuplicatesAreSkipped() {
        let p = IDEProductInfo(nameShort: "Cursor", nameLong: "cursor", applicationName: "a/b")
        XCTAssertEqual(IDEStatePath.candidates(product: p, appName: "Cursor", applicationSupport: support).count, 1)
    }
}

final class CursorFamilyResolverTests: XCTestCase {
    private let grokID = "ai.x.grokbuild"
    private var grok: RunningIDEApp {
        RunningIDEApp(bundleID: grokID, name: "Grok Build", pid: 42,
                      product: IDEProductInfo(nameShort: "Grok Build", dataFolderName: ".cursor"))
    }
    private let cursor = RunningIDEApp(bundleID: IDETarget.cursorBundleID, name: "Cursor", pid: 7)
    private let finder = RunningIDEApp(bundleID: "com.apple.finder", name: "Finder", pid: 1)
    private let configured = [IDETarget.cursorBundleID]

    func testTheProfilesCursorTypeIDEWins() {
        let ide = IDETarget(name: "Grok Build", bundleID: grokID, driver: .cursor)
        let r = CursorFamilyResolver.resolve(profileIDE: ide, configuredBundleIDs: configured, running: [cursor, grok, finder])
        XCTAssertEqual(r.bundleID, grokID)
        XCTAssertEqual(r.name, "Grok Build")
        XCTAssertEqual(r.pid, 42)
        XCTAssertEqual(r.reason, .profile)
        XCTAssertTrue(r.matches(bundleID: grokID))
        XCTAssertFalse(r.matches(bundleID: IDETarget.cursorBundleID))
    }

    func testTheProfilesIDENotRunningStaysTheTarget() {
        let ide = IDETarget(name: "Grok Build", bundleID: grokID, driver: .cursor)
        let r = CursorFamilyResolver.resolve(profileIDE: ide, configuredBundleIDs: configured, running: [cursor])
        XCTAssertEqual(r.bundleID, grokID)
        XCTAssertFalse(r.isRunning)
        XCTAssertNil(r.pid)
    }

    func testTheFactoryCursorProfileFindsARenamedBuildWhenCursorIsClosed() {
        let r = CursorFamilyResolver.resolve(profileIDE: IDETarget.cursor, configuredBundleIDs: configured, running: [finder, grok])
        XCTAssertEqual(r.bundleID, grokID)
        XCTAssertEqual(r.reason, .product)
        XCTAssertEqual(r.pid, 42)
    }

    func testTheFactoryCursorProfileKeepsCursorWhileItRuns() {
        let r = CursorFamilyResolver.resolve(profileIDE: IDETarget.cursor, configuredBundleIDs: configured, running: [grok, cursor])
        XCTAssertEqual(r.bundleID, IDETarget.cursorBundleID)
        XCTAssertEqual(r.reason, .profile)
        XCTAssertEqual(r.pid, 7)
    }

    func testTheFactoryCursorProfileWithNothingRunningStaysOnCursor() {
        let r = CursorFamilyResolver.resolve(profileIDE: IDETarget.cursor, configuredBundleIDs: configured, running: [finder])
        XCTAssertEqual(r.bundleID, IDETarget.cursorBundleID)
        XCTAssertEqual(r.reason, .profile)
        XCTAssertFalse(r.isRunning)
    }

    func testAProfileWithoutCursorControlFallsBackToConfiguredIDs() {
        let vscode = IDETarget(name: "Code", bundleID: "com.microsoft.VSCode", driver: .vscodeFamily)
        let r = CursorFamilyResolver.resolve(profileIDE: vscode, configuredBundleIDs: configured, running: [grok, cursor])
        XCTAssertEqual(r.bundleID, IDETarget.cursorBundleID)
        XCTAssertEqual(r.reason, .configured)
    }

    func testARenamedBuildIsFoundByItsProduct() {
        let r = CursorFamilyResolver.resolve(profileIDE: nil, configuredBundleIDs: configured, running: [finder, grok])
        XCTAssertEqual(r.bundleID, grokID)
        XCTAssertEqual(r.reason, .product)
        XCTAssertEqual(r.pid, 42)
    }

    func testFrontmostInstanceWins() {
        var front = cursor
        front.pid = 9
        front.isFrontmost = true
        let r = CursorFamilyResolver.resolve(profileIDE: nil, configuredBundleIDs: configured, running: [cursor, front])
        XCTAssertEqual(r.pid, 9)
    }

    func testNothingRunningPointsAtCursor() {
        let r = CursorFamilyResolver.resolve(profileIDE: nil, configuredBundleIDs: [], running: [finder])
        XCTAssertEqual(r.bundleID, IDETarget.cursorBundleID)
        XCTAssertEqual(r.name, "Cursor")
        XCTAssertFalse(r.isRunning)
    }
}
