import Foundation

/// Matches the model id Cursor stores in a conversation to the ids of the known models.
/// Cursor may store variant ids (`grok-4.7-low`, `claude-sonnet-5-thinking`, `...-max`) while the
/// catalog lists the base id, so a base id also matches when the rest of the id is only variant words.
public enum ModelIDMatcher {
    static let variantWords: Set<String> = [
        "thinking", "max", "fast", "low", "medium", "high", "xhigh", "extra", "minimal", "none",
        "preview", "latest", "nothinking",
    ]

    /// Index of the best candidate for `id`, or nil. Exact match wins; otherwise the longest base id.
    public static func index(of id: String?, in candidates: [String]) -> Int? {
        guard let id, !id.isEmpty else { return nil }
        let wanted = normalize(id)
        if let exact = candidates.firstIndex(where: { normalize($0) == wanted }) { return exact }
        var best: (index: Int, length: Int)?
        for (i, candidate) in candidates.enumerated() {
            let base = normalize(candidate)
            guard !base.isEmpty, wanted.hasPrefix(base + "-") else { continue }
            let rest = wanted.dropFirst(base.count + 1).split(separator: "-").map(String.init)
            guard !rest.isEmpty, rest.allSatisfy({ variantWords.contains($0) }) else { continue }
            if best == nil || base.count > best!.length { best = (i, base.count) }
        }
        return best?.index
    }

    static func normalize(_ id: String) -> String {
        id.trimmingCharacters(in: .whitespaces).lowercased()
    }
}
