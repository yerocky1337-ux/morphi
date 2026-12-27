import Foundation
import CoreGraphics

let visible = CGRect(x: 0, y: 25, width: 1440, height: 845)
precondition(WorkspaceLayout.savedWindowFrame(nil) == nil)
precondition(WorkspaceLayout.savedWindowFrame("120 865 0 0 0 0 1440 870 ") == nil)
precondition(WorkspaceLayout.savedWindowFrame("120 865 -100 700") == nil)
precondition(WorkspaceLayout.savedWindowFrame("0 25 inf 700") == nil)
precondition(WorkspaceLayout.savedWindowFrame("0 error 1200 790 1 2") == nil)
let saved = WorkspaceLayout.savedWindowFrame("120 80 1200 790 0 0 1440 870 ")!
precondition(WorkspaceLayout.fitWindowFrame(saved, in: visible) == saved)
let offscreen = CGRect(x: 2600, y: -500, width: 2000, height: 1000)
precondition(WorkspaceLayout.fitWindowFrame(offscreen, in: visible) == visible)
print("PASS: zero-sized saved frames are rejected and valid frames fit the display")

let sizes = WorkspaceLayout.WidgetSize.allCases
precondition(sizes.count == 3)
for size in sizes {
    precondition(WorkspaceLayout.WidgetSize.closest(
        widthInColumns: CGFloat(size.columns), height: size.height) == size)
}
for columns in [2, 3] {
    let rows = WorkspaceLayout.packWidgets(sizes.map { (value: $0, span: $0.columns) }, columns: columns)
    precondition(rows.flatMap { $0 }.map { $0.span } == [1, 2, 2])
    precondition(rows.allSatisfy { $0.reduce(0) { $0 + $1.span } <= columns })
}
print("PASS: all widget presets snap and fit in both grid widths")
