import Foundation
import CoreGraphics

struct VirtualizedChatWindow: Equatable {
    let visible: Range<Int>
    let materialized: Range<Int>
    let topInset: CGFloat
    let bottomInset: CGFloat
}

// One-based Fenwick tree. Appending and measuring a row cost O(log n).
struct VirtualizedRowMetrics {
    private var sums: [CGFloat] = [0]
    private var heights: [CGFloat] = []
    var count: Int { heights.count }
    var totalHeight: CGFloat { offset(count) }

    init(_ values: [CGFloat] = []) {
        heights = values
        sums += values
        for i in values.indices {
            precondition(values[i].isFinite && values[i] > 0)
            let node = i + 1
            let parent = node + (node & -node)
            if parent <= count { sums[parent] += sums[node] }
        }
    }

    func offset(_ index: Int) -> CGFloat {
        precondition((0...count).contains(index))
        var i = index
        var y: CGFloat = 0
        while i > 0 {
            y += sums[i]
            i &= i - 1
        }
        return y
    }

    mutating func append(_ height: CGFloat) {
        precondition(height.isFinite && height > 0)
        let i = count + 1
        let previous = totalHeight - offset(i & (i - 1))
        heights.append(height)
        sums.append(previous + height)
    }

    mutating func update(_ index: Int, height: CGFloat) {
        precondition(height.isFinite && height > 0)
        let delta = height - heights[index]
        heights[index] = height
        var i = index + 1
        while i <= count {
            sums[i] += delta
            i += i & -i
        }
    }

    // Number of complete rows before y. Exclude an exact boundary at rect.maxY.
    func boundary(_ y: CGFloat, inclusive: Bool) -> Int {
        var step = 1
        while step <= count / 2 { step *= 2 }
        var i = 0
        var sum: CGFloat = 0
        while step > 0 {
            let next = i + step
            if next <= count {
                let candidate = sum + sums[next]
                if candidate < y || (inclusive && candidate == y) {
                    sum = candidate
                    i = next
                }
            }
            step /= 2
        }
        return i
    }

    func window(in rect: CGRect, overscan: Int) -> VirtualizedChatWindow {
        let start = boundary(rect.minY, inclusive: true)
        let end = rect.height > 0 && rect.maxY > 0
            ? min(count, boundary(rect.maxY, inclusive: false) + 1) : start
        let visible = start..<end
        let pad = visible.isEmpty ? 0 : min(count, max(0, overscan))
        let rows = max(0, start - pad)..<min(count, end + pad)
        return VirtualizedChatWindow(visible: visible, materialized: rows,
                                     topInset: offset(rows.lowerBound),
                                     bottomInset: totalHeight - offset(rows.upperBound))
    }
}

@MainActor
final class VirtualizedChatController<Row> {
    private(set) var metrics: VirtualizedRowMetrics
    private(set) var rows: [Int: Row] = [:]
    private let overscan: Int
    private let makeRow: (Int) -> Row

    init(heights: [CGFloat], overscan: Int, makeRow: @escaping (Int) -> Row) {
        metrics = VirtualizedRowMetrics(heights)
        self.overscan = overscan
        self.makeRow = makeRow
    }

    @discardableResult
    func layout(in rect: CGRect) -> VirtualizedChatWindow {
        let window = metrics.window(in: rect, overscan: overscan)
        var next: [Int: Row] = [:]
        for index in window.materialized { next[index] = rows[index] ?? makeRow(index) }
        rows = next
        return window
    }

    func append(height: CGFloat) { metrics.append(height) }

    // Return the new scroll origin preserving the first visible row and its inset.
    func update(_ index: Int, height: CGFloat, preserving rect: CGRect) -> CGFloat {
        let anchor = metrics.boundary(rect.minY, inclusive: true)
        let inset = rect.minY - metrics.offset(anchor)
        metrics.update(index, height: height)
        let start = metrics.offset(anchor)
        let limit = anchor < metrics.count ? metrics.offset(anchor + 1).nextDown : start
        return max(0, min(start + inset, limit, metrics.totalHeight - rect.height))
    }

    func jump(to index: Int, viewportHeight: CGFloat) -> CGFloat? {
        guard (0..<metrics.count).contains(index) else { return nil }
        let y = max(0, min(metrics.offset(index), metrics.totalHeight - viewportHeight))
        layout(in: CGRect(x: 0, y: y, width: 1, height: viewportHeight))
        return y
    }
}
