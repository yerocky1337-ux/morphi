import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

// 1. All 5 required actions exist and round-trip through nora://intent URLs.
check(NoraShortcutAction.allCases.count == 5, "Expected exactly 5 shortcut actions")
for action in NoraShortcutAction.allCases {
    let url = action.url(argument: "тестовый аргумент")
    check(url != nil, "URL generation failed for \(action.rawValue)")
    let parsed = NoraShortcutRouter.parse(url: url!)
    check(parsed?.action == action, "Action mismatch for \(action.rawValue)")
    check(parsed?.argument == "тестовый аргумент", "Argument mismatch for \(action.rawValue)")
    check(parsed?.source == "url", "Expected source=url")
}

// 2. Reject invalid schemes/hosts/actions.
check(NoraShortcutRouter.parse(url: URL(string: "https://example.com/intent/quick_ask")!) == nil, "Must reject non-nora scheme")
check(NoraShortcutRouter.parse(url: URL(string: "nora://music/next")!) == nil, "Must reject non-intent host")
check(NoraShortcutRouter.parse(url: URL(string: "nora://intent/unknown_action")!) == nil, "Must reject unknown action")

// 3. Respect AppLock.
var locked = true
var received: [NoraShortcutRequest] = []
let router = NoraShortcutRouter(isLockedProvider: { locked })
router.configure(
    handler: { req in
        received.append(req)
        return NoraShortcutResult(ok: true, message: "OK: \(req.action.rawValue)", action: req.action)
    },
    isLocked: { locked }
)

let blockedResult = router.dispatch(NoraShortcutRequest(action: .createNote, argument: "Секрет"))
check(!blockedResult.ok, "Dispatch must fail when locked")
check(received.isEmpty, "Handler must not be invoked when locked")

// 4. Execute when unlocked.
locked = false
let okResult = router.dispatch(url: URL(string: "nora://intent/add_reminder?text=%D0%9A%D1%83%D0%BF%D0%B8%D1%82%D1%8C%20%D1%85%D0%BB%D0%B5%D0%B1")!)
check(okResult?.ok == true, "Expected success when unlocked")
check(received.count == 1 && received[0].action == .addReminder && received[0].argument == "Купить хлеб", "Expected decoded Russian argument")

print("PASS: NoraAppIntents tests passed")
