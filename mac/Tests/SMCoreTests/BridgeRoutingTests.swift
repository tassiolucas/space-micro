import XCTest
@testable import SMCore

final class BridgeRoutingTests: XCTestCase {
    private let classic = BridgeClientInfo(capabilities: ["cycleN", "classicWindow", "setModelParams"], windowKind: .classic)
    private let agents = BridgeClientInfo(capabilities: ["cycleN"], windowKind: .agents)

    func testTheClassicWindowsClientIsUsedWhenThatIsWhatIsFrontmost() {
        XCTAssertEqual(BridgeRouting.pick([agents, classic], front: .classic), 1)
        XCTAssertEqual(BridgeRouting.pick([classic, agents], front: .agents), 1)
    }

    func testAnAgentsWindowWithoutAnExtensionGetsNoClientSoTheCallerUsesKeystrokes() {
        XCTAssertNil(BridgeRouting.pick([classic], front: .agents))
        XCTAssertNil(BridgeRouting.pick([], front: .classic))
    }

    func testCapabilitiesBelongToTheRoutedClientNotToAnyClient() {
        XCTAssertTrue(BridgeRouting.supports("setModelParams", clients: [agents, classic], front: .classic))
        XCTAssertFalse(BridgeRouting.supports("setModelParams", clients: [agents, classic], front: .agents))
        XCTAssertFalse(BridgeRouting.supports("setModelParams", clients: [classic], front: .agents))
    }

    func testUnknownFrontPrefersANonAgentsClientAndAClientOfUnknownKindServesEitherWindow() {
        XCTAssertEqual(BridgeRouting.pick([agents, classic], front: .unknown), 1)
        let legacy = BridgeClientInfo(capabilities: ["cycleN"], windowKind: .unknown)
        XCTAssertEqual(BridgeRouting.pick([legacy], front: .classic), 0)
        XCTAssertEqual(BridgeRouting.pick([legacy], front: .agents), 0)
    }

    func testHelloFieldsBecomeAWindowKind() {
        XCTAssertEqual(BridgeRouting.kind(windowKind: "agents", isGlass: nil), .agents)
        XCTAssertEqual(BridgeRouting.kind(windowKind: nil, isGlass: true), .agents)
        XCTAssertEqual(BridgeRouting.kind(windowKind: nil, isGlass: false), .classic)
        XCTAssertEqual(BridgeRouting.kind(windowKind: nil, isGlass: nil), .unknown)
        XCTAssertEqual(BridgeRouting.kind(windowKind: "nonsense", isGlass: nil), .unknown)
    }
}
