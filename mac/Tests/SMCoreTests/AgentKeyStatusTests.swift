import XCTest
@testable import SMCore

/// Field bugs (16/12/2026): the second agent key stayed on an old status, and keys only turned blue once the
/// model started using tools.
final class AgentKeyStatusTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func hook(_ event: String, _ id: String = "c2", status: String? = nil, tool: String? = nil,
                      generation: String? = nil) -> HookEvent {
        HookEvent(event: event, conversationID: id, status: status, toolName: tool, generationID: generation)
    }

    /// AG00, AG01, AG02 bound to c1, c2, c3.
    private func threeKeys() -> SlotManager {
        var s = SlotManager()
        for (i, id) in ["c1", "c2", "c3"].enumerated() {
            s.toggle(i, with: ResolvedConversation(id: id, title: id, source: .selectedAgent))
        }
        return s
    }

    // MARK: Bug 3: a key stuck on an old status

    func testStalePendingQuestionDoesNotPinTheKeyOverNewerHooks() {
        var s = threeKeys()
        // c2 has an answered ask_question that Cursor still stores as "pending".
        s.applyPendingQuestions(["c2"], now: at(0))
        XCTAssertEqual(s.slots[1].status, .question)
        s.apply(hook("beforeSubmitPrompt"), focusedID: nil, now: at(5))
        s.applyPendingQuestions(["c2"], now: at(6))
        XCTAssertEqual(s.slots[1].status, .running, "the newer hook wins over the stale flag")
        s.apply(hook("stop", status: "completed"), focusedID: nil, now: at(20))
        s.applyPendingQuestions(["c2"], now: at(21))
        XCTAssertEqual(s.slots[1].status, .done)
        XCTAssertEqual(s.slots[0].status, .idle)
        XCTAssertEqual(s.slots[2].status, .idle)
    }

    func testQuestionAskedWithoutAHookStillShowsFromTheDatabase() {
        var s = threeKeys()
        s.apply(hook("preToolUse", tool: "Shell"), focusedID: nil, now: at(0))
        s.applyPendingQuestions([], now: at(1))
        s.applyPendingQuestions(["c2"], now: at(2))
        XCTAssertEqual(s.slots[1].status, .question)
        s.apply(hook("postToolUse", tool: "AskQuestion"), focusedID: nil, now: at(9))
        s.applyPendingQuestions(["c2"], now: at(10))
        XCTAssertEqual(s.slots[1].status, .running, "answered: the flag is older than the hook")
        s.applyPendingQuestions([], now: at(11))
        XCTAssertEqual(s.slots[1].status, .running)
    }

    func testLateToolEventOfAFinishedRunDoesNotTurnTheKeyBlueAgain() {
        var s = threeKeys()
        s.apply(hook("beforeSubmitPrompt", generation: "g1"), focusedID: nil, now: at(0))
        s.apply(hook("stop", status: "completed", generation: "g1"), focusedID: nil, now: at(10))
        // The hook script sends in the background: the last postToolUse can arrive after stop.
        XCTAssertNotNil(s.apply(hook("postToolUse", generation: "g1"), focusedID: nil, now: at(10.1)))
        XCTAssertEqual(s.slots[1].status, .done)
        s.apply(hook("beforeSubmitPrompt", generation: "g2"), focusedID: nil, now: at(30))
        XCTAssertEqual(s.slots[1].status, .running, "the next prompt starts a new run")
    }

    func testSameGenerationReusedByANewPromptStillRuns() {
        var s = threeKeys()
        s.apply(hook("stop", status: "completed", generation: "g"), focusedID: nil, now: at(0))
        s.apply(hook("beforeSubmitPrompt", generation: "g"), focusedID: nil, now: at(5))
        XCTAssertEqual(s.slots[1].status, .running)
        s.apply(hook("preToolUse", generation: "g"), focusedID: nil, now: at(6))
        XCTAssertEqual(s.slots[1].status, .running)
    }

    func testRebindingAKeyFollowsTheNewConversation() {
        var s = threeKeys()
        s.apply(hook("beforeSubmitPrompt", "c2"), focusedID: nil, now: at(0))
        XCTAssertEqual(s.slots[1].status, .running)
        s.toggle(1, with: ResolvedConversation(id: "c9", title: "nova", source: .selectedAgent))
        XCTAssertEqual(s.slots[1].conversationID, "c9")
        XCTAssertEqual(s.slots[1].status, .idle)
        s.apply(hook("stop", "c2", status: "completed"), focusedID: nil, now: at(5))
        XCTAssertEqual(s.slots[1].status, .idle, "the old conversation no longer drives the key")
        s.apply(hook("beforeSubmitPrompt", "c9"), focusedID: nil, now: at(6))
        XCTAssertEqual(s.slots[1].status, .running)
    }

    func testHookParsesTheGenerationID() {
        let parsed = HookEvent.parse(["event": "stop", "data": ["conversation_id": "c2", "generation_id": "g7", "status": "completed"]])
        XCTAssertEqual(parsed?.generationID, "g7")
    }

    // MARK: Bug 4: blue from the moment the prompt is sent

    func testSubmittedPromptTurnsTheKeyBlueAtOnce() {
        var s = threeKeys()
        s.apply(hook("stop", status: "completed"), focusedID: nil, now: at(0))
        s.apply(hook("beforeSubmitPrompt"), focusedID: nil, now: at(10))
        XCTAssertEqual(s.slots[1].status, .running)
        XCTAssertEqual(s.lights()[1].rgb, AgentStatusColors.default.running)
        XCTAssertTrue(s.lights()[1].pulses)
    }

    func testThinkingKeepsTheKeyBlueBeforeAnyTool() {
        var s = threeKeys()
        s.applyPlansReady([])
        s.apply(hook("afterAgentThought"), focusedID: nil, now: at(1))
        XCTAssertEqual(s.slots[1].status, .running)
    }

    func testThinkingRefreshesTheQuietClockOfTheMissedStopSafetyNet() {
        var s = threeKeys()
        s.apply(hook("beforeSubmitPrompt"), focusedID: nil, now: at(0))
        s.apply(hook("afterAgentThought"), focusedID: nil, now: at(25))
        XCTAssertFalse(s.applyCompleted(["c2"], focusedID: nil, now: at(40)), "still thinking: not done yet")
        XCTAssertEqual(s.slots[1].status, .running)
    }

    func testPromptSentBeforeTheLongPressShowsBlueWhenBound() {
        var s = SlotManager()
        s.apply(hook("beforeSubmitPrompt", "c5"), focusedID: nil, now: at(0))
        s.toggle(3, with: ResolvedConversation(id: "c5", title: "t", source: .recentHook))
        XCTAssertEqual(s.slots[3].status, .running)
        var finished = SlotManager()
        finished.apply(hook("beforeSubmitPrompt", "c6"), focusedID: nil, now: at(0))
        finished.apply(hook("stop", "c6", status: "completed"), focusedID: nil, now: at(3))
        finished.toggle(0, with: ResolvedConversation(id: "c6", title: "t", source: .recentHook))
        XCTAssertEqual(finished.slots[0].status, .idle)
    }

    func testInstalledHooksIncludeThinkingAndAreAllHandled() {
        let installed = CursorHookEvents.installed
        XCTAssertTrue(installed.contains("beforeSubmitPrompt"))
        XCTAssertTrue(installed.contains("afterAgentThought"))
        XCTAssertEqual(Set(installed).count, installed.count)
        let handled = SlotManager.activityEvents.union(["stop", "sessionEnd", "afterAgentResponse"])
        XCTAssertTrue(Set(installed).isSubset(of: handled))
        XCTAssertTrue(SlotManager.activityEvents.isSubset(of: Set(installed)))
    }

    func testActivityMemoryIsBounded() {
        var s = threeKeys()
        for n in 0..<(SlotManager.activityLimit + 20) {
            s.apply(hook("beforeSubmitPrompt", "x\(n)"), focusedID: nil, now: at(Double(n)))
        }
        s.apply(hook("beforeSubmitPrompt", "c2"), focusedID: nil, now: at(1000))
        XCTAssertEqual(s.slots[1].status, .running)
        XCTAssertLessThanOrEqual(s.activity.count, SlotManager.activityLimit)
    }
}
