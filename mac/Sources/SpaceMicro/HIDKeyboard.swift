import Foundation
import IOKit
import IOKit.hid
import SMCore

/// Conversa com o teclado pelo canal HID vendor (usage page 0xFF00, report 6).
/// Funciona igual por USB e por Bluetooth: o macOS expõe os dois como IOHIDDevice.
final class HIDKeyboard {
    struct Info: Equatable { var transport: String; var product: String; var productID: Int }

    var onMessage: ((String) -> Void)?
    var onChange: ((Info?) -> Void)?
    var onPermissionProblem: (() -> Void)?

    /// PIDs aceitos: 0x8362 = Space Micro; 0x8360 = identidade de compatibilidade.
    var productIDs: [Int] = [0x8362, 0x8360]
    let vendorID = 0x303A

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var devices: [IOHIDDevice] = []
    private var current: IOHIDDevice?
    private var deframer = Deframer()
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 128)

    private(set) var info: Info?

    deinit { buffer.deallocate() }

    func start() {
        let matches = productIDs.map { [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: $0] as [String: Any] }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            Unmanaged<HIDKeyboard>.fromOpaque(ctx!).takeUnretainedValue().added(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, device in
            Unmanaged<HIDKeyboard>.fromOpaque(ctx!).takeUnretainedValue().removed(device)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)  // keeps input alive during menus and modal alerts
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if result == kIOReturnNotPermitted { onPermissionProblem?() }
    }

    /// Envia uma mensagem JSON (quebrada em reports de 63 bytes).
    @discardableResult
    func send(_ json: String) -> Bool {
        guard let device = current else { return false }
        for fragment in Wire.fragments(json) {
            var report = [Wire.reportID] + fragment  // macOS: report ID no 1º byte
            let r = report.withUnsafeMutableBufferPointer { ptr in
                IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(Wire.reportID), ptr.baseAddress!, ptr.count)
            }
            if r != kIOReturnSuccess { return false }
        }
        return true
    }

    // MARK: - Dispositivos

    private func property(_ d: IOHIDDevice, _ key: String) -> Any? { IOHIDDeviceGetProperty(d, key as CFString) }

    private func hasVendorCollection(_ d: IOHIDDevice) -> Bool {
        guard let pairs = property(d, kIOHIDDeviceUsagePairsKey) as? [[String: Any]] else { return true }
        return pairs.contains { ($0[kIOHIDDeviceUsagePageKey] as? Int) == 0xFF00 }
    }

    private func transport(_ d: IOHIDDevice) -> String {
        let t = (property(d, kIOHIDTransportKey) as? String ?? "?").lowercased()
        return t.contains("bluetooth") ? "Bluetooth" : t.contains("usb") ? "USB" : t
    }

    private func added(_ device: IOHIDDevice) {
        guard hasVendorCollection(device), !devices.contains(where: { $0 === device }) else { return }
        devices.append(device)
        choose()
    }

    private func removed(_ device: IOHIDDevice) {
        devices.removeAll { $0 === device }
        if current === device { current = nil }
        choose()
    }

    /// USB tem prioridade sobre Bluetooth (o firmware desliga o BLE com USB ligado).
    private func choose() {
        let best = devices.first { transport($0) == "USB" } ?? devices.first
        guard best !== current else { return }
        if let old = current { IOHIDDeviceClose(old, IOOptionBits(kIOHIDOptionsTypeNone)) }
        current = nil
        deframer = Deframer()
        guard let device = best else { info = nil; onChange?(nil); return }
        let r = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if r != kIOReturnSuccess {
            // Teclados exigem "Monitoramento de Entrada" em Privacidade e Segurança.
            if r == kIOReturnNotPermitted { onPermissionProblem?() }
            info = nil; onChange?(nil); return
        }
        current = device
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 128, { ctx, _, _, _, reportID, report, length in
            guard reportID == UInt32(Wire.reportID) else { return }
            let me = Unmanaged<HIDKeyboard>.fromOpaque(ctx!).takeUnretainedValue()
            me.received(Array(UnsafeBufferPointer(start: report, count: length)))
        }, ctx)
        info = Info(transport: transport(device), product: property(device, kIOHIDProductKey) as? String ?? "?",
                    productID: property(device, kIOHIDProductIDKey) as? Int ?? 0)
        onChange?(info)
    }

    private func received(_ bytes: [UInt8]) {
        for message in deframer.feed(bytes) { onMessage?(message) }
    }
}
