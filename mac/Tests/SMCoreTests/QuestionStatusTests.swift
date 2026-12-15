import XCTest
@testable import SMCore

final class QuestionStatusTests: XCTestCase {
    private func bound() -> SlotManager {
        var s = SlotManager()
        s.toggle(0, with: ResolvedConversation(id: "c1", title: "Conversa", source: .selectedAgent))
        return s
    }

    private func hook(_ event: String, tool: String? = nil) -> HookEvent {
        HookEvent(event: event, conversationID: "c1", status: nil, toolName: tool)
    }

    func testAskQuestionTurnsTheSlotYellow() {
        var s = bound()
        s.apply(hook("preToolUse", tool: "AskQuestion"), focusedID: nil)
        XCTAssertEqual(s.slots[0].status, .question)
        XCTAssertEqual(s.lights()[0].rgb, AgentStatusColors.yellow)
        XCTAssertEqual(s.lights()[0].effect, 4)
        XCTAssertEqual(ConfigStrings.slotStatusRGB(.question), AgentStatusColors.yellow)
    }

    func testAnswerReturnsToRunning() {
        var s = bound()
        s.apply(hook("preToolUse", tool: "AskQuestion"), focusedID: nil)
        s.apply(hook("postToolUse", tool: "AskQuestion"), focusedID: nil)
        XCTAssertEqual(s.slots[0].status, .running)
    }

    func testOtherToolsDoNotTurnYellow() {
        var s = bound()
        s.apply(hook("preToolUse", tool: "Shell"), focusedID: nil)
        XCTAssertEqual(s.slots[0].status, .running)
    }

    func testStopEndsTheQuestion() {
        var s = bound()
        s.apply(hook("preToolUse", tool: "AskQuestion"), focusedID: nil)
        s.apply(HookEvent(event: "stop", conversationID: "c1", status: "completed"), focusedID: nil)
        XCTAssertEqual(s.slots[0].status, .done)
    }

    func testHookParsesToolName() {
        let parsed = HookEvent.parse(["event": "preToolUse", "data": ["conversation_id": "c1", "tool_name": "AskQuestion"]])
        XCTAssertEqual(parsed?.toolName, "AskQuestion")
    }

    func testPendingQuestionsFromDatabaseTurnSlotYellowAndRestoreRunning() {
        var s = bound()
        XCTAssertTrue(s.applyPendingQuestions(["c1"]))
        XCTAssertEqual(s.slots[0].status, .question)
        XCTAssertEqual(s.lights()[0].rgb, AgentStatusColors.yellow)
        XCTAssertEqual(s.lights()[0].effect, 4)

        XCTAssertFalse(s.applyPendingQuestions(["c1"]))
        XCTAssertTrue(s.applyPendingQuestions([]))
        XCTAssertEqual(s.slots[0].status, .running)
    }

    func testPendingQuestionsDoNotAlterIdleOrSeenSlots() {
        var s = bound()
        s.apply(HookEvent(event: "stop", conversationID: "c1", status: "completed"), focusedID: "c1")
        XCTAssertEqual(s.slots[0].status, .seen)
        XCTAssertFalse(s.applyPendingQuestions([]))
        XCTAssertEqual(s.slots[0].status, .seen)
    }
}
