import Foundation
import CoreGraphics

@MainActor func testWindows() {
    let rect = CGRect(x: 0, y: 205, width: 300, height: 45)
    var metrics = VirtualizedRowMetrics()
    precondition(metrics.window(in: rect, overscan: 3).materialized.isEmpty)
    for h in [100, 105, 45, 50] { metrics.append(CGFloat(h)) }
    let exact = metrics.window(in: rect, overscan: 0)
    precondition(exact.visible == 2..<3 && exact.topInset == 205 && exact.bottomInset == 50)
    precondition(metrics.window(in: rect.offsetBy(dx: 0, dy: -1), overscan: 0).visible == 1..<3)
    precondition(metrics.window(in: rect.offsetBy(dx: 0, dy: 100), overscan: 3).materialized.isEmpty)
    for size in [200, 1000, 5000] {
        let start = ProcessInfo.processInfo.systemUptime
        var builds = 0
        let list = VirtualizedChatController(heights: (0..<size).map { CGFloat(20 + $0 % 5) },
                                             overscan: 4) { builds += 1; return $0 }
        let viewport = CGRect(x: 0, y: 1107, width: 600, height: 440)
        let window = list.layout(in: viewport)
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        precondition(size != 1000 || ms < 50)
        precondition(window.visible == 50..<71 && builds == 29)
        list.layout(in: viewport)
        precondition(builds == list.rows.count && builds <= window.visible.count + 8)
        precondition(list.update(1, height: 31, preserving: viewport) == 1117)
        list.append(height: 40)
        precondition(list.metrics.totalHeight == CGFloat(size * 22 + 50))
        precondition(list.jump(to: size, viewportHeight: 440) == list.metrics.totalHeight - 440)
        precondition(list.rows[size] == size && list.rows[50] == nil)
        precondition(list.jump(to: -1, viewportHeight: 440) == nil)
        print(size, "initial layout ms", ms)
    }
}
MainActor.assumeIsolated { testWindows() }
