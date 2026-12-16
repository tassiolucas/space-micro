import Foundation

/// A thread with its own run loop for Accessibility observer sources, so AX notifications are delivered
/// even while the main thread is busy (and never cost the main thread anything).
final class ObserverRunLoop {
    private final class Box { var runLoop: CFRunLoop? }
    private let box = Box()

    init() {
        let box = self.box
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            box.runLoop = CFRunLoopGetCurrent()
            // A port keeps the run loop alive while no observer source is attached yet.
            RunLoop.current.add(NSMachPort(), forMode: .default)
            ready.signal()
            while true { _ = RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        thread.name = "space-micro.ax-observer"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    func add(_ source: CFRunLoopSource) {
        guard let runLoop = box.runLoop else { return }
        CFRunLoopAddSource(runLoop, source, .defaultMode)
        CFRunLoopWakeUp(runLoop)
    }

    func remove(_ source: CFRunLoopSource) {
        guard let runLoop = box.runLoop else { return }
        CFRunLoopRemoveSource(runLoop, source, .defaultMode)
    }
}
