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

    /// Output reports are synchronous (a full light frame is ~10 reports, each waiting for the link over
    /// Bluetooth), so they go out on this queue, never on the main thread. `outbox` coalesces light messages.
    private let sendQueue = DispatchQueue(label: "space-micro.hid-out", qos: .userInitiated)
    private let outLock = NSLock()
    private var outbox = DeviceOutbox()
    private var draining = false
    /// The device the send queue writes to (set on the main thread, read on the send queue).
    private var sendDevice: IOHIDDevice?
    /// How long each message took to write (ms), reported on the send queue.
    var onSent: ((Double) -> Void)?

    /// Messages waiting and messages replaced by newer ones so far.
    var outboxStats: (pending: Int, coalesced: Int) {
        outLock.lock(); defer { outLock.unlock() }
        return (outbox.count, outbox.coalesced)
    }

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

    /// Queues a JSON message (split into 63-byte reports on the send queue). Returns false without a device.
    @discardableResult
    func send(_ json: String) -> Bool {
        guard current != nil else { return false }
        outLock.lock()
        outbox.enqueue(json)
        let startDrain = !draining
        draining = true
        outLock.unlock()
        if startDrain { sendQueue.async { [weak self] in self?.drain() } }
        return true
    }

    /// Send queue: writes pending messages one by one until the outbox is empty.
    private func drain() {
        while true {
            outLock.lock()
            guard let device = sendDevice, let json = outbox.pop() else {
                draining = false
                outLock.unlock()
                return
            }
            outLock.unlock()
            let started = DispatchTime.now().uptimeNanoseconds
            Self.write(json, to: device)
            onSent?(Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
        }
    }

    @discardableResult
    private static func write(_ json: String, to device: IOHIDDevice) -> Bool {
        for fragment in Wire.fragments(json) {
            var report = [Wire.reportID] + fragment  // macOS: report ID no 1º byte
            let r = report.withUnsafeMutableBufferPointer { ptr in
                IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(Wire.reportID), ptr.baseAddress!, ptr.count)
            }
            if r != kIOReturnSuccess { return false }
        }
        return true
    }

    /// The send queue writes to `device` from now on; pending messages of another device are dropped.
    private func setSendDevice(_ device: IOHIDDevice?) {
        outLock.lock()
        if sendDevice !== device { outbox.removeAll() }
        sendDevice = device
        outLock.unlock()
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
        if current === device {
            current = nil
            setSendDevice(nil)
        }
        choose()
    }

    /// USB tem prioridade sobre Bluetooth (o firmware desliga o BLE com USB ligado).
    private func choose() {
        let best = devices.first { transport($0) == "USB" } ?? devices.first
        guard best !== current else { return }
        if let old = current { IOHIDDeviceClose(old, IOOptionBits(kIOHIDOptionsTypeNone)) }
        current = nil
        setSendDevice(nil)
        deframer = Deframer()
        guard let device = best else { info = nil; onChange?(nil); return }
        let r = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if r != kIOReturnSuccess {
            // Teclados exigem "Monitoramento de Entrada" em Privacidade e Segurança.
            if r == kIOReturnNotPermitted { onPermissionProblem?() }
            info = nil; onChange?(nil); return
        }
        current = device
        setSendDevice(device)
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
