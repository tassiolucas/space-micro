import XCTest
@testable import SMCore

private func row(_ id: String, name: String? = nil, updated: Double? = nil, archived: Bool? = nil,
                 subagent: Bool? = nil, extra: String = "") -> HeaderRow {
    var json = "{\"composerId\":\"\(id)\""
    if let name { json += ",\"name\":\"\(name)\"" }
    json += extra + "}"
    return HeaderRow(composerID: id, lastUpdatedAt: updated, isArchived: archived, isSubagent: subagent, valueJSON: json)
}

final class HeaderParsingTests: XCTestCase {
    func testParsesNameSubtitleAndFlagsFromJSON() {
        let json = """
        {"composerId":"a1","name":"  Fix login  ","subtitle":"Edited AuthView","lastUpdatedAt":1700000000123,
         "isDraft":true,"hasUnreadMessages":true,"hasBlockingPendingActions":false,"unifiedMode":"agent"}
        """
        let h = ConversationHeaderParser.parse(HeaderRow(composerID: "a1", valueJSON: json))
        XCTAssertEqual(h?.name, "Fix login")
        XCTAssertEqual(h?.subtitle, "Edited AuthView")
        XCTAssertEqual(h?.lastUpdatedAt, 1700000000123)
        XCTAssertEqual(h?.isDraft, true)
        XCTAssertEqual(h?.hasUnreadMessages, true)
        XCTAssertEqual(h?.hasBlockingPendingActions, false)
        XCTAssertEqual(h?.isListable, true)
    }

    func testColumnsOverrideJSONAndIntegerFlagsWork() {
        let r = row("a", name: "X", updated: 50, archived: true, subagent: false,
                    extra: ",\"lastUpdatedAt\":10,\"isArchived\":false,\"isDraft\":1")
        let h = ConversationHeaderParser.parse(r)
        XCTAssertEqual(h?.lastUpdatedAt, 50)
        XCTAssertEqual(h?.isArchived, true)
        XCTAssertEqual(h?.isListable, false)
        XCTAssertEqual(h?.isDraft, true)
    }

    func testBrokenOrMissingJSONKeepsIdWithEmptyName() {
        XCTAssertEqual(ConversationHeaderParser.parse(HeaderRow(composerID: "a", valueJSON: "{not json"))?.name, "")
        let h = ConversationHeaderParser.parse(HeaderRow(composerID: "b", valueJSON: nil))
        XCTAssertEqual(h?.id, "b")
        XCTAssertNil(h?.displayTitle)
        XCTAssertNil(ConversationHeaderParser.parse(HeaderRow(composerID: "   ")))
    }

    func testListSortedNewestFirstAndDeduplicated() {
        let list = ConversationHeaderParser.parse([
            row("old", name: "Old", updated: 1), row("new", name: "New", updated: 9),
            row("dup", name: "Stale", updated: 2), row("dup", name: "Fresh", updated: 5),
            HeaderRow(composerID: ""),
        ])
        XCTAssertEqual(list.map(\.id), ["new", "dup", "old"])
        XCTAssertEqual(list[1].name, "Fresh")
    }

    func testTitleFallbackAndPlaceholder() {
        XCTAssertEqual(ConversationTitle.resolve(headerName: "Header", composerDataName: "Data"), "Header")
        XCTAssertEqual(ConversationTitle.resolve(headerName: "  ", composerDataName: " Data "), "Data")
        XCTAssertEqual(ConversationTitle.resolve(headerName: "", composerDataName: nil), nil)
        XCTAssertEqual(ConversationTitle.placeholder, "Sem título")
    }

    func testSelectedAgentNormalize() {
        XCTAssertEqual(SelectedAgentValue.normalize(" bc-123 \n"), "bc-123")
        XCTAssertEqual(SelectedAgentValue.normalize("\"abc\""), "abc")
        XCTAssertNil(SelectedAgentValue.normalize("  "))
        XCTAssertNil(SelectedAgentValue.normalize(nil))
    }
}

final class FocusResolverTests: XCTestCase {
    private let headers = [
        ConversationHeader(id: "new", name: "Newest", lastUpdatedAt: 90),
        ConversationHeader(id: "mid", name: "Middle", lastUpdatedAt: 50),
        ConversationHeader(id: "arch", name: "Archived", lastUpdatedAt: 99, isArchived: true),
        ConversationHeader(id: "sub", name: "Sub", lastUpdatedAt: 98, isSubagent: true),
        ConversationHeader(id: "blank", name: "", lastUpdatedAt: 10),
    ]

    private func resolve(selected: String? = nil, hook: String? = nil, ax: String? = nil,
                         exhaustive: Bool = false) -> FocusResolution {
        FocusResolver.resolve(headers: headers, selectedAgent: selected, recentHookID: hook,
                              axTitle: { ax }, exhaustive: exhaustive)
    }

    func testSelectedAgentWinsOverEverything() {
        let r = resolve(selected: "mid", hook: "new", ax: "Newest").conversation
        XCTAssertEqual(r, ResolvedConversation(id: "mid", title: "Middle", source: .selectedAgent))
    }

    func testHookUsedWhenSelectedMissingOrUnknown() {
        XCTAssertEqual(resolve(selected: nil, hook: "mid").conversation?.source, .recentHook)
        XCTAssertEqual(resolve(selected: "ghost", hook: "mid").conversation?.id, "mid")
    }

    func testHookThatIsNotAComposerIdIsSkipped() {
        let r = resolve(hook: "not-a-composer").conversation
        XCTAssertEqual(r?.source, .mostRecentHeader)
    }

    func testMostRecentSkipsArchivedAndSubagents() {
        let r = resolve().conversation
        XCTAssertEqual(r, ResolvedConversation(id: "new", title: "Newest", source: .mostRecentHeader))
    }

    func testAccessibilityOnlyWhenNoHeaderUsable() {
        let onlyArchived = [ConversationHeader(id: "x", name: "Gone", isArchived: true)]
        let r = FocusResolver.resolve(headers: onlyArchived, selectedAgent: nil, recentHookID: nil, axTitle: { "Some tab" })
        XCTAssertEqual(r.conversation, ResolvedConversation(id: nil, title: "Some tab", source: .accessibilityTitle))
    }

    func testAccessibilityTitleMapsToUniqueHeaderId() {
        // Exhaustive mode evaluates the AX source even though an earlier source already won.
        let r = resolve(selected: "mid", ax: "Newest", exhaustive: true)
        XCTAssertEqual(r.conversation?.source, .selectedAgent)
        XCTAssertTrue(r.trace.contains { $0.hasPrefix("4.") && $0.contains("-> new") })
    }

    func testAccessibilityTitleWithAmbiguousNameKeepsNoId() {
        let dup = [ConversationHeader(id: "a", name: "Same", isArchived: true),
                   ConversationHeader(id: "b", name: "Same", isSubagent: true)]
        let r = FocusResolver.resolve(headers: dup, selectedAgent: nil, recentHookID: nil, axTitle: { "Same" })
        XCTAssertEqual(r.conversation, ResolvedConversation(id: nil, title: "Same", source: .accessibilityTitle))
    }

    func testNoSourceYieldsNil() {
        let r = FocusResolver.resolve(headers: [], selectedAgent: nil, recentHookID: nil, axTitle: { nil })
        XCTAssertNil(r.conversation)
        XCTAssertEqual(r.trace.count, 4)
    }

    func testCloudAgentWithoutLocalHeaderIsKeptByItsOwnId() {
        let r = resolve(selected: "bc-abc-123").conversation
        XCTAssertEqual(r, ResolvedConversation(id: "bc-abc-123", title: nil, source: .selectedAgent))
    }

    func testBcPrefixStrippedOnlyWhenThatHeaderExists() {
        let r = resolve(selected: "bc-mid").conversation
        XCTAssertEqual(r?.id, "mid")
        XCTAssertEqual(r?.title, "Middle")
    }

    func testBlankNameYieldsNilTitle() {
        XCTAssertNil(resolve(selected: "blank").conversation?.title)
    }

    func testAxClosureIsLazyUnlessExhaustive() {
        var calls = 0
        _ = FocusResolver.resolve(headers: headers, selectedAgent: "mid", recentHookID: nil, axTitle: { calls += 1; return nil })
        XCTAssertEqual(calls, 0)
        _ = FocusResolver.resolve(headers: headers, selectedAgent: "mid", recentHookID: nil,
                                  axTitle: { calls += 1; return nil }, exhaustive: true)
        XCTAssertEqual(calls, 1)
    }

    func testExhaustiveKeepsFirstMatchAndReportMentionsSource() {
        let r = resolve(selected: "mid", hook: "new", ax: "Newest", exhaustive: true)
        XCTAssertEqual(r.conversation?.id, "mid")
        XCTAssertEqual(r.trace.count, 4)
        XCTAssertTrue(r.report.contains("mid"))
        XCTAssertTrue(r.report.contains(FocusSource.selectedAgent.label))
    }
}

final class SlotTests: XCTestCase {
    private func conv(_ id: String?, _ title: String? = nil, _ source: FocusSource = .selectedAgent) -> ResolvedConversation {
        ResolvedConversation(id: id, title: title, source: source)
    }

    func testBindUnbindToggleById() {
        var s = SlotManager()
        XCTAssertEqual(s.toggle(0, with: conv("c1", "Refactor")), .bound)
        XCTAssertEqual(s.slots[0].conversationID, "c1")
        XCTAssertEqual(s.slots[0].title, "Refactor")
        XCTAssertEqual(s.slots[0].status, .idle)
        XCTAssertEqual(s.activeSlot, 0)
        // Title changed upstream: still the same conversation, so the same long press unbinds.
        XCTAssertEqual(s.toggle(0, with: conv("c1", "Renamed")), .unbound)
        XCTAssertEqual(s.slots[0].status, .unbound)
        XCTAssertNil(s.activeSlot)
        XCTAssertEqual(s.toggle(9, with: conv("c1")), .ignored)
    }

    func testSameTitleDifferentIdsAreDifferentConversations() {
        var s = SlotManager()
        s.toggle(0, with: conv("c1", "New Chat"))
        XCTAssertEqual(s.toggle(0, with: conv("c2", "New Chat")), .bound)  // rebinds, not unbinds
        XCTAssertEqual(s.slots[0].conversationID, "c2")
    }

    func testConversationNeverInTwoSlots() {
        var s = SlotManager()
        s.toggle(0, with: conv("c1", "A"))
        s.toggle(3, with: conv("c1", "A"))
        XCTAssertEqual(s.slots[0].status, .unbound)
        XCTAssertEqual(s.slots[3].conversationID, "c1")
        XCTAssertEqual(s.activeSlot, 3)
    }

    func testHookStatusFlowMatchedById() {
        var s = SlotManager()
        s.toggle(0, with: conv("c1", "A"))
        XCTAssertEqual(s.apply(HookEvent(event: "beforeSubmitPrompt", conversationID: "c1", status: nil), focusedID: "c1"), 0)
        XCTAssertEqual(s.slots[0].status, .running)
        // Finishes while another conversation is in front: unseen.
        XCTAssertEqual(s.apply(HookEvent(event: "stop", conversationID: "c1", status: "completed"), focusedID: "other"), 0)
        XCTAssertEqual(s.slots[0].status, .done)
        s.selectedConversationChanged(id: "c1")
        XCTAssertEqual(s.slots[0].status, .seen)
        // Finishes while in front: seen straight away.
        _ = s.apply(HookEvent(event: "preToolUse", conversationID: "c1", status: nil), focusedID: "c1")
        _ = s.apply(HookEvent(event: "stop", conversationID: "c1", status: "completed"), focusedID: "c1")
        XCTAssertEqual(s.slots[0].status, .seen)
        _ = s.apply(HookEvent(event: "stop", conversationID: "c1", status: "error"), focusedID: nil)
        XCTAssertEqual(s.slots[0].status, .error)
        _ = s.apply(HookEvent(event: "stop", conversationID: "c1", status: "aborted"), focusedID: nil)
        XCTAssertEqual(s.slots[0].status, .idle)
        XCTAssertNil(s.apply(HookEvent(event: "stop", conversationID: "zzz", status: "completed"), focusedID: nil))
        XCTAssertNil(s.apply(HookEvent(event: "stop", conversationID: nil, status: nil), focusedID: nil))
    }

    func testReconcileRefreshesTitles() {
        var s = SlotManager()
        s.toggle(1, with: conv("c1", "New Chat"))
        let changed = s.reconcile(with: [ConversationHeader(id: "c1", name: "Fix login bug")])
        XCTAssertTrue(changed)
        XCTAssertEqual(s.slots[1].title, "Fix login bug")
        // Empty name upstream keeps the last known title.
        XCTAssertFalse(s.reconcile(with: [ConversationHeader(id: "c1", name: "")]))
        XCTAssertEqual(s.slots[1].title, "Fix login bug")
    }

    func testLightsHaveSixEntries() {
        var s = SlotManager()
        s.toggle(2, with: conv("c1", "A"))
        XCTAssertEqual(s.lights().count, 6)
        XCTAssertEqual(s.lights()[0], .off)
        XCTAssertNotEqual(s.lights()[2], .off)
    }

    func testHookParse() {
        let h = HookEvent.parse(["type": "hook", "event": "stop", "data": ["conversation_id": "abc", "status": "completed"]])
        XCTAssertEqual(h, HookEvent(event: "stop", conversationID: "abc", status: "completed"))
    }
}

final class SlotMigrationTests: XCTestCase {
    /// slots.json written by the old title-keyed build.
    private let oldJSON = """
    {"activeSlot":0,"slots":[
      {"title":"Refactor auth","conversationID":"c1","status":"running","updatedAt":700000000},
      {"title":"Fix login bug","status":"idle","updatedAt":700000000},
      {"status":"idle","updatedAt":700000000},
      {"status":"unbound","updatedAt":-63114076800},
      {"title":"Tests","status":"done","updatedAt":700000000},
      {"status":"unbound","updatedAt":-63114076800}]}
    """

    private func decodeOld() throws -> SlotManager {
        try JSONDecoder().decode(SlotManager.self, from: Data(oldJSON.utf8))
    }

    func testOldFormatKeepsIdsAndTitlesButDropsEmptyBoundSlots() throws {
        let s = try decodeOld()
        XCTAssertEqual(s.slots[0].conversationID, "c1")
        XCTAssertEqual(s.slots[0].status, .running)
        XCTAssertEqual(s.slots[1].title, "Fix login bug")
        XCTAssertNil(s.slots[1].conversationID)
        XCTAssertEqual(s.slots[2].status, .unbound)  // old "(aba ainda sem título)" slot
        XCTAssertEqual(s.activeSlot, 0)
    }

    func testLegacyTitleSlotUpgradedToIdWhenHeaderIsUnique() throws {
        var s = try decodeOld()
        let headers = [ConversationHeader(id: "idFix", name: "Fix login bug"),
                       ConversationHeader(id: "idT1", name: "Tests"), ConversationHeader(id: "idT2", name: "Tests")]
        XCTAssertTrue(s.reconcile(with: headers))
        XCTAssertEqual(s.slots[1].conversationID, "idFix")
        XCTAssertNil(s.slots[4].conversationID)  // ambiguous title stays title-only
    }

    func testLegacySlotNotLinkedToConversationAlreadyBoundElsewhere() throws {
        var s = try decodeOld()
        s.reconcile(with: [ConversationHeader(id: "c1", name: "Fix login bug")])
        XCTAssertNil(s.slots[1].conversationID)
    }

    func testRoundTripWritesNewFormatVersion() throws {
        let s = try decodeOld()
        let data = try JSONEncoder().encode(s)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(obj?["version"] as? Int, SlotManager.formatVersion)
        XCTAssertEqual(try JSONDecoder().decode(SlotManager.self, from: data), s)
    }

    func testNewFormatIsNotMigratedAndGarbageIsTolerated() throws {
        var s = SlotManager()
        s.toggle(0, with: ResolvedConversation(id: "c1", title: nil, source: .selectedAgent))
        let back = try JSONDecoder().decode(SlotManager.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.slots[0].conversationID, "c1")  // id without title survives (version 2)
        let empty = try JSONDecoder().decode(SlotManager.self, from: Data("{}".utf8))
        XCTAssertEqual(empty.slots.count, 6)
    }

    func testLegacyTitleOnlyToggle() {
        var s = SlotManager()
        XCTAssertEqual(s.toggle(0, with: ResolvedConversation(id: nil, title: "Tab", source: .accessibilityTitle)), .bound)
        XCTAssertEqual(s.toggle(0, with: ResolvedConversation(id: nil, title: "Tab", source: .accessibilityTitle)), .unbound)
    }
}
