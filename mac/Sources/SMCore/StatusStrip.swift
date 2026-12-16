import Foundation

public enum StatusTone: Equatable, Sendable { case ok, warn, off }

/// What the status strip and the profile header say, built from raw app state (no UI types).
public struct StatusStripModel: Equatable, Sendable {
    public var deviceName: String?        // nil = not connected
    public var transport: String?
    public var cursorLinked: Bool
    public var modelLabel: String?
    public var modeLabel: String?
    public var modeRGB: UInt32?
    public var effortIndex: Int?
    public var effortCount: Int?
    /// Configured ring colour of each level (index = level), empty = default ramp.
    public var effortLevelColors: [UInt32]
    public var battery: Int?
    /// IDE driven by the profile active on the keyboard.
    public var ideName: String?

    public init(deviceName: String? = nil, transport: String? = nil, cursorLinked: Bool = false,
                modelLabel: String? = nil, modeLabel: String? = nil, modeRGB: UInt32? = nil,
                effortIndex: Int? = nil, effortCount: Int? = nil, effortLevelColors: [UInt32] = [], battery: Int? = nil, ideName: String? = nil) {
        self.deviceName = deviceName; self.transport = transport; self.cursorLinked = cursorLinked
        self.modelLabel = modelLabel; self.modeLabel = modeLabel; self.modeRGB = modeRGB
        self.effortIndex = effortIndex; self.effortCount = effortCount; self.effortLevelColors = effortLevelColors; self.battery = battery
        self.ideName = ideName
    }

    public var deviceConnected: Bool { deviceName != nil }
    public var connectionTone: StatusTone { deviceConnected ? .ok : .off }
    public var connectionText: String {
        guard let name = deviceName else { return "Desconectado" }
        return [transport, name].compactMap { $0 }.joined(separator: " · ")
    }
    public var cursorTone: StatusTone { cursorLinked ? .ok : .off }
    public var cursorText: String { cursorLinked ? "Conectado" : "Abra o Cursor" }
    /// One pill per level of the model (none while the model has no effort).
    public var effortPillCount: Int { max(0, effortCount ?? 0) }
    public func effortPillRGB(_ n: Int) -> UInt32 {
        EffortMeter.pillRGB(n, count: effortPillCount, levelColors: effortLevelColors)
    }
    public var litEffortPills: Int { EffortMeter.litPills(index: effortIndex, count: effortCount) }
    public var batteryText: String? { battery.map { "\($0)%" } }

    /// "Editando Perfil 2 · ativo no teclado".
    public static func editingCaption(editing: Int, activeOnDevice: Int) -> String {
        "Editando Perfil \(editing) · " + (editing == activeOnDevice ? "ativo no teclado" : "não está ativo no teclado")
    }
}
