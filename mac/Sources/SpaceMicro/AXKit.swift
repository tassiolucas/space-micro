import ApplicationServices
import Foundation

/// Small Accessibility helpers shared by the composer bar observer and the picker route.
/// Everything here is thread-safe to call from any queue (the AX API is).
enum AXKit {
    static let domClassList = "AXDOMClassList"

    static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    /// The result of one batched attribute read.
    struct Batch {
        var error: AXError
        /// One entry per requested name; nil when that attribute could not be read.
        var values: [Any?]

        func string(_ index: Int) -> String? { values.indices.contains(index) ? values[index] as? String : nil }
        func strings(_ index: Int) -> [String]? { values.indices.contains(index) ? values[index] as? [String] : nil }
        func bool(_ index: Int) -> Bool? {
            guard values.indices.contains(index), let number = values[index] as? NSNumber else { return nil }
            return number.boolValue
        }
        /// The element is gone (React replaced the node) or the app is not answering.
        var isDead: Bool { error == .invalidUIElement }
        var isBusy: Bool { error == .cannotComplete }
    }

    /// One IPC round trip for several attributes (AXUIElementCopyMultipleAttributeValues).
    static func batch(_ el: AXUIElement, _ names: [String]) -> Batch {
        var out: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(el, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &out)
        guard error == .success, let array = out as? [AnyObject] else { return Batch(error: error, values: []) }
        let values: [Any?] = array.map { object in
            if CFGetTypeID(object) == AXValueGetTypeID() {
                let value = object as! AXValue
                if AXValueGetType(value) == .axError { return nil }
            }
            return object
        }
        return Batch(error: error, values: values)
    }

    static func role(_ el: AXUIElement) -> String { attr(el, kAXRoleAttribute) ?? "" }
    static func children(_ el: AXUIElement) -> [AXUIElement] { attr(el, kAXChildrenAttribute) ?? [] }
    static func parent(_ el: AXUIElement) -> AXUIElement? { attr(el, kAXParentAttribute) }
    static func isExpanded(_ el: AXUIElement) -> Bool? { (attr(el, kAXExpandedAttribute) as NSNumber?)?.boolValue }

    static func isButtonLike(_ role: String) -> Bool {
        role == kAXButtonRole || role == kAXPopUpButtonRole || role == "AXMenuButton"
    }

    static func topY(_ el: AXUIElement) -> CGFloat {
        guard let position: AXValue = attr(el, kAXPositionAttribute) else { return 0 }
        var point = CGPoint.zero
        AXValueGetValue(position, .cgPoint, &point)
        return point.y
    }

    /// The element's own label: description (aria-label), title, value; else the static texts below it.
    static func text(_ el: AXUIElement, staticDepth: Int = 2) -> String {
        let b = batch(el, [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute])
        for i in 0..<3 {
            if let s = b.string(i)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        }
        return staticTexts(el, depth: staticDepth).joined(separator: " ")
    }

    static func staticTexts(_ el: AXUIElement, depth: Int) -> [String] {
        guard depth > 0 else { return [] }
        var parts: [String] = []
        for child in children(el) {
            if role(child) == kAXStaticTextRole, let v: String = attr(child, kAXValueAttribute), !v.isEmpty {
                parts.append(v)
            }
            parts.append(contentsOf: staticTexts(child, depth: depth - 1))
        }
        return parts
    }

    @discardableResult
    static func press(_ el: AXUIElement) -> Bool {
        AXUIElementPerformAction(el, kAXPressAction as CFString) == .success
    }

    static func same(_ a: AXUIElement, _ b: AXUIElement) -> Bool { CFEqual(a, b) }
}
