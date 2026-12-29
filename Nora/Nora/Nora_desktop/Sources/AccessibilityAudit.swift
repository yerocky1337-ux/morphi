import AppKit
import Foundation

// MARK: - D2 / D8: Runtime & Static Accessibility Audit

struct AccessibilityIssue: Equatable, Sendable {
    enum Kind: String, Sendable {
        case missingLabel
        case missingRole
        case notKeyboardFocusable
    }

    let kind: Kind
    let controlType: String
    let detail: String
}

enum AccessibilityAudit {
    /// Inspects an AppKit view subtree and reports interactive controls lacking labels, roles, or keyboard access.
    @MainActor
    static func audit(root: NSView) -> [AccessibilityIssue] {
        var issues: [AccessibilityIssue] = []
        visit(view: root, issues: &issues)
        return issues
    }

    @MainActor
    private static func visit(view: NSView, issues: inout [AccessibilityIssue]) {
        if let control = view as? NSControl, control.isEnabled, !control.isHidden {
            let label = (control.accessibilityLabel() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (control.accessibilityTitle() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let buttonTitle = ((control as? NSButton)?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let tip = (control.toolTip ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let typeName = String(describing: type(of: control))

            if label.isEmpty && title.isEmpty && buttonTitle.isEmpty && tip.isEmpty {
                issues.append(AccessibilityIssue(
                    kind: .missingLabel,
                    controlType: typeName,
                    detail: "Interactive control has no accessibilityLabel, title, or toolTip"
                ))
            }

            if control.accessibilityRole() == nil {
                issues.append(AccessibilityIssue(
                    kind: .missingRole,
                    controlType: typeName,
                    detail: "Interactive control has nil accessibilityRole"
                ))
            }

            if control.refusesFirstResponder {
                let hasShortcut = ((control as? NSButton)?.keyEquivalent ?? "").isEmpty == false
                if !hasShortcut {
                    issues.append(AccessibilityIssue(
                        kind: .notKeyboardFocusable,
                        controlType: typeName,
                        detail: "Interactive control refuses first responder and has no keyboard equivalent"
                    ))
                }
            }
        }

        for subview in view.subviews {
            visit(view: subview, issues: &issues)
        }
    }

    /// Ensures a button has a non-empty accessibility label, tooltip, and `.button` role.
    @MainActor
    static func applyLabel(_ label: String, to button: NSButton) {
        button.setAccessibilityLabel(label)
        button.setAccessibilityRole(.button)
        if (button.toolTip ?? "").isEmpty {
            button.toolTip = label
        }
    }
}
