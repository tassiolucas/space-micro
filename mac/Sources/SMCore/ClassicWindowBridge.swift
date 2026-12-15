import Foundation

/// How the app talks to the bridge extension about Cursor's classic editor window.
///
/// In the classic window `composerMode.*` and Cmd+L both run `composer.startComposerPrompt2`, which
/// closes the chat panel when it is already focused. So the extension (0.3.0+) cycles the mode and
/// focuses the chat there with commands that never toggle the panel. In the Agents window it answers
/// "not classic" and the app keeps its usual path.
public enum ClassicWindowBridge {
    /// Capability the extension announces in its hello message.
    public static let capability = "classicWindow"

    public enum Outcome: Equatable, Sendable {
        /// The extension is in the Agents window: use the usual path.
        case useDefaultPath
        /// The classic window handled it.
        case done
        /// The classic window tried and failed: do not also send a keystroke (it could act twice).
        case failed
    }

    public static func outcome(handled: Bool, ok: Bool) -> Outcome {
        guard handled else { return .useDefaultPath }
        return ok ? .done : .failed
    }
}
