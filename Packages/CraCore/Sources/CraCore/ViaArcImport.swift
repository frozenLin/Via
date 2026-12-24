public extension ImportProfileMap {
    /// Via always passes an explicit allowlist, even for a Default-only import.
    /// Missing mappings invalidate the choice and never fall back to Default.
    func viaExtensionProfiles(sources: Set<String>) -> Set<String> {
        guard sources.isSubset(of: folders.keys) else { return [] }
        return Set(sources.compactMap { folders[$0] })
    }
}

public extension ImportReports {
    /// Counts skipped rows, including file read errors without a known item count.
    var skippedCount: Int { ImportKind.allCases.reduce(0) { $0 + self[$1].skipped.count } }
}
