import AppKit
import Carbon.HIToolbox
import CoreGraphics
import SMCore

/// Injeta atalhos, texto e rolagem no app em primeiro plano (precisa de Acessibilidade).
/// As teclas de caractere são resolvidas pelo layout ATUAL do Mac (ABNT2, US, US Intl...),
/// então "cmd+/" aperta a tecla que produz "/" no seu layout.
enum KeySynth {
    private static let named: [String: CGKeyCode] = [
        "return": CGKeyCode(kVK_Return), "enter": CGKeyCode(kVK_Return), "tab": CGKeyCode(kVK_Tab),
        "space": CGKeyCode(kVK_Space), "delete": CGKeyCode(kVK_Delete), "backspace": CGKeyCode(kVK_Delete),
        "forwarddelete": CGKeyCode(kVK_ForwardDelete), "esc": CGKeyCode(kVK_Escape), "escape": CGKeyCode(kVK_Escape),
        "left": CGKeyCode(kVK_LeftArrow), "right": CGKeyCode(kVK_RightArrow),
        "up": CGKeyCode(kVK_UpArrow), "down": CGKeyCode(kVK_DownArrow),
        "pageup": CGKeyCode(kVK_PageUp), "pagedown": CGKeyCode(kVK_PageDown),
        "home": CGKeyCode(kVK_Home), "end": CGKeyCode(kVK_End),
        "f1": CGKeyCode(kVK_F1), "f2": CGKeyCode(kVK_F2), "f3": CGKeyCode(kVK_F3), "f4": CGKeyCode(kVK_F4),
        "f5": CGKeyCode(kVK_F5), "f6": CGKeyCode(kVK_F6), "f7": CGKeyCode(kVK_F7), "f8": CGKeyCode(kVK_F8),
    ]
    private static var layoutCache: [String: CGKeyCode] = [:]
    private static var layoutID: String?

    static func keyCode(for key: String) -> CGKeyCode? {
        if let k = named[key] { return k }
        guard key.count == 1 else { return nil }
        refreshLayoutIfNeeded()
        return layoutCache[key]
    }

    /// Mapeia caractere -> keycode no layout atual via UCKeyTranslate.
    private static func refreshLayoutIfNeeded() {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return }
        let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        let id = idPtr.map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String }
        if id == layoutID, !layoutCache.isEmpty { return }
        layoutID = id
        layoutCache.removeAll()
        guard let dataPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(dataPtr).takeUnretainedValue() as Data
        data.withUnsafeBytes { raw in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in 0..<128 {
                var dead: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
                guard status == noErr, length > 0 else { continue }
                let s = String(utf16CodeUnits: chars, count: length).lowercased()
                if layoutCache[s] == nil { layoutCache[s] = CGKeyCode(code) }
            }
        }
    }

    static func flags(_ m: Shortcut.Modifiers) -> CGEventFlags {
        var f: CGEventFlags = []
        if m.contains(.cmd) { f.insert(.maskCommand) }
        if m.contains(.shift) { f.insert(.maskShift) }
        if m.contains(.opt) { f.insert(.maskAlternate) }
        if m.contains(.ctrl) { f.insert(.maskControl) }
        return f
    }

    @discardableResult
    static func press(_ text: String) -> Bool {
        guard let s = Shortcut(text), let code = keyCode(for: s.key) else {
            NSLog("[SM] atalho inválido ou tecla não encontrada no layout: \(text)")
            return false
        }
        let src = CGEventSource(stateID: .privateState)
        let f = flags(s.modifiers)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = f
            e?.post(tap: .cghidEventTap)
        }
        return true
    }

    static func type(_ text: String) {
        let src = CGEventSource(stateID: .privateState)
        for ch in text.lowercased() {
            let key = ch == " " ? "space" : String(ch)
            if let code = keyCode(for: key) {
                post(code, via: src)
            } else {
                postUnicode(String(ch), via: src)
            }
        }
    }

    private static func post(_ code: CGKeyCode, via src: CGEventSource?) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = []
            e?.post(tap: .cghidEventTap)
        }
    }

    private static func postUnicode(_ text: String, via src: CGEventSource?) {
        let units = Array(text.utf16)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
            e?.flags = []
            e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            e?.post(tap: .cghidEventTap)
        }
    }

    /// Rola `lines` linhas (positivo = para cima) na posição `at` (coordenadas globais, origem no topo).
    static func scroll(lines: Int32, at point: CGPoint?) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0) else { return }
        if let point { e.location = point }
        e.post(tap: .cghidEventTap)
    }
}
