import Foundation

/// Eventos que o firmware manda no modo ligado: {"method":"sm.in","params":{...}}.
public enum DeviceInput: Equatable, Sendable {
    case key(index: Int, down: Bool)          // 0...5 agentes (AG00..AG05), 6...12 comandos (ACT06..ACT12)
    case encoder(clockwiseSteps: Int)
    case knob(down: Bool)
    case joystick(JoyDirection, down: Bool)
    case touch(down: Bool)
    case power(down: Bool)
}

public enum JoyDirection: String, Codable, Sendable, CaseIterable {
    case up, down, left, right, center
}

/// Mensagens recebidas do teclado.
public enum DeviceMessage: Equatable, Sendable {
    case input(DeviceInput)
    /// The firmware switched profile (touch held 1.5 s): {"method":"sm.profile","params":{"n":N}}, N = 1...3.
    case profile(Int)
    case reply(id: Int, result: [String: AnyCodableValue]?, error: String?)
    case other(String)
}

public enum DeviceCodec {
    public static func decode(_ json: String) -> DeviceMessage {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .other(json) }
        // The envelope is method/params; the firmware also duplicates it as m/p, accepted too.
        if ((obj["m"] ?? obj["method"]) as? String) == "sm.profile" {
            let p = (obj["p"] ?? obj["params"]) as? [String: Any]
            if let n = (p?["n"] as? NSNumber)?.intValue, (1...ProfileSet.profileCount).contains(n) { return .profile(n) }
            return .other(json)
        }
        if let method = obj["method"] as? String, method == "sm.in", let p = obj["params"] as? [String: Any],
           let t = p["t"] as? String {
            let down = (p["d"] as? NSNumber)?.intValue == 1
            switch t {
            case "key": if let i = (p["i"] as? NSNumber)?.intValue, (0...12).contains(i) { return .input(.key(index: i, down: down)) }
            case "enc": if let v = (p["v"] as? NSNumber)?.intValue { return .input(.encoder(clockwiseSteps: v)) }
            case "knob": return .input(.knob(down: down))
            case "touch": return .input(.touch(down: down))
            case "power": return .input(.power(down: down))
            case "joy":
                if let raw = p["dir"] as? String, let dir = JoyDirection(rawValue: raw) { return .input(.joystick(dir, down: down)) }
            default: break
            }
            return .other(json)
        }
        if let id = (obj["id"] as? NSNumber)?.intValue {
            var result: [String: AnyCodableValue]?
            if let r = obj["result"] as? [String: Any] { result = r.compactMapValues(AnyCodableValue.init) }
            let error = (obj["error"] as? [String: Any])?["message"] as? String
            return .reply(id: id, result: result, error: error)
        }
        return .other(json)
    }

    public static func request(_ method: String, id: Int?, params: Any? = nil) -> String {
        var obj: [String: Any] = ["method": method]
        if let id { obj["id"] = id }
        if let params { obj["params"] = params }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    public static func hello(id: Int, appVersion: String) -> String {
        request("sm.hello", id: id, params: ["app": appVersion])
    }

    /// `keys` (optional, newer firmware): one entry per ACT06...ACT12 (⚡ ✓ ⊗ ↗ 🎤 ✎ ↵); a non-nil entry
    /// overrides `commands` for that key, nil keeps it. Older firmware ignores the field.
    public static func lights(agents: [LightSpec?], ambient: LightSpec? = nil, commands: LightSpec? = nil,
                              keys: [LightSpec?]? = nil) -> String {
        var p: [String: Any] = ["agents": agents.map { spec -> Any in spec?.json ?? NSNull() }]
        if let ambient { p["ambient"] = ambient.json }
        if let commands { p["commands"] = commands.json }
        if let keys { p["keys"] = keys.map { spec -> Any in spec?.json ?? NSNull() } }
        return request("sm.lights", id: nil, params: p)
    }

    public static func ring(level: Int, count: Int, rgb: UInt32, ms: Int = 1500) -> String {
        request("sm.ring", id: nil, params: ["level": level, "count": count, "c": Int(LEDColor.calibrate(rgb)), "ms": ms])
    }

    /// Asks the firmware to switch to profile `n` (1...3).
    public static func profileSet(id: Int, n: Int) -> String { request("sm.profile.set", id: id, params: ["n": n]) }

    public static func beep(hz: Int, ms: Int) -> String {
        request("sm.beep", id: nil, params: ["hz": hz, "ms": ms])
    }
}

/// Uma luz do teclado. Efeitos iguais aos da base: 0 off, 1 sólido, 2 cobra, 3 arco-íris,
/// 4 respiração, 5 gradiente, 6 respiração suave.
public struct LightSpec: Equatable, Codable, Sendable {
    public var rgb: UInt32
    public var brightness: Double
    public var effect: Int
    public var speed: Double
    public init(rgb: UInt32, brightness: Double = 0.15, effect: Int = 1, speed: Double = 0.5) {
        self.rgb = rgb; self.brightness = brightness; self.effect = effect; self.speed = speed
    }
    public static let off = LightSpec(rgb: 0, brightness: 0, effect: 0)
    var json: [String: Any] { ["c": Int(LEDColor.calibrate(rgb)), "b": brightness, "e": effect, "s": speed] }
}

/// The WS2812B channels are linear while screen colours are not: without a gamma curve the
/// blue and red channels look far too strong (a green turns teal, a yellow turns pale).
public enum LEDColor {
    public static let gamma = 2.2

    public static func calibrate(_ rgb: UInt32) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let value = Double((rgb >> shift) & 0xFF) / 255
            return UInt32((pow(value, gamma) * 255).rounded()) & 0xFF
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }
}

/// Valor JSON simples para respostas do aparelho.
public enum AnyCodableValue: Equatable, Sendable {
    case string(String), number(Double), bool(Bool)
    init?(_ any: Any) {
        if let b = any as? Bool, type(of: any) == type(of: true) { self = .bool(b) }
        else if let n = any as? NSNumber { self = .number(n.doubleValue) }
        else if let s = any as? String { self = .string(s) }
        else { return nil }
    }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var number: Double? { if case .number(let n) = self { return n }; return nil }
}
