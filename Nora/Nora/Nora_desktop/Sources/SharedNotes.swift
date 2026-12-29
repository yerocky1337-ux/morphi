import Foundation

// MARK: - L13: Shared Notes Desktop Client & Conflict-Preserving Merge

struct SharedNoteMergeResult: Equatable, Sendable {
    let text: String
    let hasConflict: Bool
}

enum SharedNoteMerger {
    static func merge(base: String, local: String, remote: String) -> SharedNoteMergeResult {
        if local == remote { return SharedNoteMergeResult(text: local, hasConflict: false) }
        if local == base { return SharedNoteMergeResult(text: remote, hasConflict: false) }
        if remote == base { return SharedNoteMergeResult(text: local, hasConflict: false) }

        let bLines = base.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let lLines = local.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let rLines = remote.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let count = max(bLines.count, max(lLines.count, rLines.count))

        var out: [String] = []
        var conflict = false
        for i in 0..<count {
            let b = i < bLines.count ? bLines[i] : nil
            let l = i < lLines.count ? lLines[i] : nil
            let r = i < rLines.count ? rLines[i] : nil
            if l == r {
                if let l { out.append(l) }
            } else if l == b {
                if let r { out.append(r) }
            } else if r == b {
                if let l { out.append(l) }
            } else {
                conflict = true
                out.append("<<<<<<< LOCAL")
                if let l { out.append(l) }
                out.append("=======")
                if let r { out.append(r) }
                out.append(">>>>>>> REMOTE")
            }
        }
        return SharedNoteMergeResult(text: out.joined(separator: "\n"), hasConflict: conflict)
    }
}
