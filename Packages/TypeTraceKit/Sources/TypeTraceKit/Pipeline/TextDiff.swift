import Foundation

/// The single contiguous edit that turns `old` into `new`: everything between
/// the common prefix and the common suffix. Typing, deleting and replacing a
/// selection are all one contiguous edit, which is all the pipeline needs.
public struct TextDiff: Sendable, Equatable {
    public var deleted: String
    public var inserted: String
    /// Number of characters shared at the start (where the edit begins).
    public var prefixLength: Int

    public var isEmpty: Bool { deleted.isEmpty && inserted.isEmpty }

    public init(old: String, new: String) {
        let a = Array(old), b = Array(new)
        var prefix = 0
        let maxPrefix = min(a.count, b.count)
        while prefix < maxPrefix && a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        let maxSuffix = maxPrefix - prefix
        while suffix < maxSuffix && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        deleted = String(a[prefix..<(a.count - suffix)])
        inserted = String(b[prefix..<(b.count - suffix)])
        prefixLength = prefix
    }
}
