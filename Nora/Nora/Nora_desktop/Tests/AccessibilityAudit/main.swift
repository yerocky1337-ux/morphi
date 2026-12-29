import AppKit
import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

@MainActor
func runTests() {
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))

    // 1. Unlabeled icon-only button should be flagged.
    let badButton = NSButton(frame: NSRect(x: 10, y: 10, width: 44, height: 44))
    badButton.title = ""
    badButton.image = NSImage(size: NSSize(width: 16, height: 16))
    badButton.setAccessibilityLabel("")
    badButton.setAccessibilityTitle("")
    badButton.toolTip = nil
    badButton.refusesFirstResponder = true
    container.addSubview(badButton)

    let initialIssues = AccessibilityAudit.audit(root: container)
    check(initialIssues.contains { $0.kind == .missingLabel }, "Unlabeled button must be flagged")
    check(initialIssues.contains { $0.kind == .notKeyboardFocusable }, "Non-focusable button without shortcut must be flagged")

    // 2. Fixing label + focusability clears issues.
    AccessibilityAudit.applyLabel("Спросить Нору", to: badButton)
    badButton.refusesFirstResponder = false
    let fixedIssues = AccessibilityAudit.audit(root: container)
    check(fixedIssues.isEmpty, "Fixed button should have 0 issues, got \(fixedIssues)")

    print("PASS: AccessibilityAudit tests passed")
}

MainActor.assumeIsolated {
    runTests()
}
