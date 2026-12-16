import Foundation

/// Where the mirrored values come from right now.
public enum LiveSource: String, Equatable, Sendable {
    /// The composer bar read through Accessibility: what the screen shows, event driven.
    case bar
    /// Cursor's database: persisted on a slow idle scheduler, so it can lag by tens of seconds.
    case database
    case none
}

/// What the database knows about the selected agent (low confidence, slow).
public struct DatabaseMirrorReading: Equatable, Sendable {
    public var modelID: String?
    public var modeID: String?
    public var effort: BarEffort?

    public init(modelID: String? = nil, modeID: String? = nil, effort: BarEffort? = nil) {
        self.modelID = modelID
        self.modeID = modeID
        self.effort = effort
    }
}

extension DatabaseMirrorReading {
    /// Builds a reading from what `composerData:<id>` holds: the model id is normalised to the catalog id
    /// (variant suffixes such as `-thinking` are dropped) and the effort is read with THAT model's parameter.
    public static func make(modeID: String?, modelID: String?, parameters: [String: String],
                            catalog: [CursorModel]) -> DatabaseMirrorReading {
        guard let modelID, !modelID.isEmpty else { return DatabaseMirrorReading(modelID: nil, modeID: modeID, effort: nil) }
        guard let index = ModelIDMatcher.index(of: modelID, in: catalog.map(\.id)) else {
            return DatabaseMirrorReading(modelID: modelID, modeID: modeID, effort: nil)
        }
        let model = catalog[index]
        guard let parameter = model.effort else {
            return DatabaseMirrorReading(modelID: model.id, modeID: modeID, effort: .notApplicable)
        }
        let effort: BarEffort
        if let value = parameters[parameter.id] {
            effort = parameter.index(of: value).map { BarEffort.level($0) } ?? .unreadable
        } else {
            effort = .unset
        }
        return DatabaseMirrorReading(modelID: model.id, modeID: modeID, effort: effort)
    }
}

/// The agent, model, mode and effort the app mirrors from Cursor. Pure: readings come in with a
/// monotonic `now` (ms) and the result says what changed. The bar always wins; the database is only
/// used while no bar reading is fresh, and it never overrides one.
public struct LiveMirror: Equatable, Sendable {
    public static let barFreshMs: Int64 = 1500
    /// After an agent switch the old values stay until the new reading arrives (no blank flash);
    /// if none arrives within this time they are dropped.
    public static let staleClearMs: Int64 = 400

    public struct Change: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let agent = Change(rawValue: 1)
        public static let model = Change(rawValue: 2)
        public static let mode = Change(rawValue: 4)
        public static let effort = Change(rawValue: 8)
        public static let windowKind = Change(rawValue: 16)
    }

    public private(set) var agentID: String?
    public private(set) var modelID: String?
    public private(set) var modeID: String?
    public private(set) var effort: BarEffort?
    public private(set) var windowKind = BridgeWindowKind.unknown
    public private(set) var lastBarAt: Int64 = -1_000_000
    public private(set) var lastDatabaseAt: Int64 = -1_000_000
    private var staleSince: Int64?

    public init() {}

    public func isBarFresh(now: Int64) -> Bool { now - lastBarAt <= Self.barFreshMs }

    public func source(now: Int64) -> LiveSource {
        if isBarFresh(now: now) { return .bar }
        return lastDatabaseAt >= 0 ? .database : .none
    }

    /// The effort level as the controller wants it.
    public var effortLevel: Int? { effort?.controllerLevel }

    /// The selected agent changed (fast read of `glass.selectedAgent`). Values are kept until the new
    /// bar reading arrives in the same pass, or dropped after `staleClearMs`.
    public mutating func agentChanged(_ id: String?, now: Int64) -> Change {
        guard id != agentID else { return [] }
        agentID = id
        staleSince = now
        return .agent
    }

    /// Drops the previous agent's values when no reading replaced them in time.
    public mutating func expireStale(now: Int64) -> Change {
        guard let since = staleSince, now - since >= Self.staleClearMs else { return [] }
        staleSince = nil
        var change: Change = []
        if modelID != nil { modelID = nil; change.insert(.model) }
        if modeID != nil { modeID = nil; change.insert(.mode) }
        if effort != nil { effort = nil; change.insert(.effort) }
        return change
    }

    /// A reading of the composer bar: adopted at once (it is what the screen shows).
    public mutating func apply(bar reading: ComposerBarReading, catalog: [CursorModel], now: Int64) -> Change {
        lastBarAt = now
        staleSince = nil
        var change: Change = []
        if reading.windowKind != .unknown, reading.windowKind != windowKind {
            windowKind = reading.windowKind
            change.insert(.windowKind)
        }
        let previousModel = modelID
        switch reading.model {
        case .known(let id, _): modelID = id
        case .auto: modelID = ComposerBarParser.autoModelID
        case .unknown: modelID = nil
        case .compact, .loading, .none: break
        }
        if modelID != previousModel { change.insert(.model) }
        if modeID != reading.modeID {
            modeID = reading.modeID
            change.insert(.mode)
        }
        let newEffort = resolveEffort(reading, catalog: catalog, modelChanged: modelID != previousModel)
        if newEffort != effort {
            effort = newEffort
            change.insert(.effort)
        }
        return change
    }

    private func resolveEffort(_ reading: ComposerBarReading, catalog: [CursorModel], modelChanged: Bool) -> BarEffort? {
        switch reading.model {
        case .compact:
            let model = catalog.first { $0.id == modelID }
            let resolved = ComposerBarParser.compactLevel(reading.compactEffortText, model: model)
            return resolved == .unreadable ? (modelChanged ? nil : effort) : resolved
        case .loading, .none:
            return modelChanged ? nil : effort
        case .unknown:
            return nil
        case .auto:
            return BarEffort.notApplicable
        case .known:
            if reading.effort == .unreadable { return modelChanged ? nil : effort }
            return reading.effort
        }
    }

    /// A database reading: ignored while the bar is fresh, otherwise adopted as low confidence.
    public mutating func apply(database reading: DatabaseMirrorReading, now: Int64) -> Change {
        guard !isBarFresh(now: now) else { return [] }
        lastDatabaseAt = now
        var change: Change = []
        if let id = reading.modelID, id != modelID { modelID = id; change.insert(.model) }
        if let mode = reading.modeID, mode != modeID { modeID = mode; change.insert(.mode) }
        if let e = reading.effort, e != effort { effort = e; change.insert(.effort) }
        return change
    }
}
