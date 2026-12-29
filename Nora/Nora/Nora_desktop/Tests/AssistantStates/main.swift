import Foundation

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

// 1. Все 5 состояний: empty, noKey, noNetwork, modelError, waiting
do {
    let emptyState = AssistantStateResolver.resolve(
        hasMessages: false,
        hasKey: true,
        providerName: "Gemini",
        isWaiting: false,
        elapsedSeconds: 0,
        lastFailure: nil,
        lastVerdict: nil,
        lastErrorText: nil
    )
    check(emptyState == .empty(examples: AssistantStateResolver.defaultExamples), "Expected .empty when history is empty and healthy")
    if let emptyState {
        let card = AssistantStateResolver.cardModel(for: emptyState)
        check(card.title == "Начните диалог", "Unexpected empty title: \(card.title)")
        check(card.primaryAction == .focusComposer, "Expected .focusComposer for empty state")
        check(card.primaryAction.title == "Написать", "Unexpected empty primary title")
        check(!card.examples.isEmpty, "Expected non-empty examples for empty state")
        check(!card.isBusy, "Empty state must not be busy")
    }

    let noKeyState = AssistantStateResolver.resolve(
        hasMessages: true,
        hasKey: false,
        providerName: "OpenAI",
        isWaiting: false,
        elapsedSeconds: 0,
        lastFailure: nil,
        lastVerdict: nil,
        lastErrorText: nil
    )
    check(noKeyState == .noKey(providerName: "OpenAI"), "Expected .noKey when key is missing")
    if let noKeyState {
        let card = AssistantStateResolver.cardModel(for: noKeyState)
        check(card.title == "Нет ключа для OpenAI", "Unexpected noKey title: \(card.title)")
        check(card.primaryAction == .openKeys, "Expected .openKeys for noKey state")
        check(card.primaryAction.title == "Открыть настройки", "Unexpected noKey primary title")
    }

    let noNetworkState = AssistantStateResolver.resolve(
        hasMessages: true,
        hasKey: true,
        providerName: "Claude",
        isWaiting: false,
        elapsedSeconds: 0,
        lastFailure: .network(-1009),
        lastVerdict: nil,
        lastErrorText: nil
    )
    check(noNetworkState == .noNetwork(detail: "Код сети -1009"), "Expected .noNetwork from AITextStream.Failure.network")
    if let noNetworkState {
        let card = AssistantStateResolver.cardModel(for: noNetworkState)
        check(card.title == "Нет связи с сервисом", "Unexpected noNetwork title: \(card.title)")
        check(card.primaryAction == .retry, "Expected .retry for noNetwork")
        check(card.primaryAction.title == "Повторить", "Unexpected noNetwork primary title")
        check(card.detail == "Код сети -1009", "Expected detail preserved on noNetwork")
    }

    let modelErrorState = AssistantStateResolver.resolve(
        hasMessages: true,
        hasKey: true,
        providerName: "Claude",
        isWaiting: false,
        elapsedSeconds: 0,
        lastFailure: .rateLimit(15),
        lastVerdict: nil,
        lastErrorText: nil
    )
    check(modelErrorState == .modelError(verdict: .quota(detail: "Повторить через 15 с")), "Expected .modelError for rateLimit")
    if let modelErrorState {
        let card = AssistantStateResolver.cardModel(for: modelErrorState)
        check(card.title == "Закончилась квота", "Unexpected modelError title: \(card.title)")
        check(card.primaryAction == .retry, "Expected .retry for modelError")
        check(card.secondaryAction == .switchModel, "Expected .switchModel for modelError")
        check(card.secondaryAction?.title == "Сменить модель", "Unexpected modelError secondary title")
    }

    let waitingState = AssistantStateResolver.resolve(
        hasMessages: true,
        hasKey: true,
        providerName: "Gemini",
        isWaiting: true,
        elapsedSeconds: 5,
        lastFailure: nil,
        lastVerdict: nil,
        lastErrorText: nil
    )
    check(waitingState == .waiting(elapsedSeconds: 5), "Expected .waiting when waiting below timeout")
    if let waitingState {
        let card = AssistantStateResolver.cardModel(for: waitingState)
        check(card.title == "Нора отвечает…", "Unexpected waiting title: \(card.title)")
        check(card.primaryAction == .stop, "Expected .stop for waiting")
        check(card.primaryAction.title == "Остановить", "Unexpected waiting primary title")
        check(card.isBusy, "Waiting state must be busy")
    }
}

// 2. Классификация всех основных ошибок AITextStream.Failure
do {
    let failures: [(AITextStream.Failure, AssistantState)] = [
        (.address, .modelError(verdict: .badAddress(detail: nil))),
        (.key, .modelError(verdict: .badKey(detail: nil))),
        (.forbidden, .modelError(verdict: .noAccess(detail: nil))),
        (.model("gpt-4o"), .modelError(verdict: .modelMissing(detail: "gpt-4o"))),
        (.server(503), .modelError(verdict: .serviceError(detail: "HTTP 503"))),
        (.timeout(receiving: false), .noNetwork(detail: "Нет ответа за 30 с")),
        (.empty, .modelError(verdict: .badAnswer(detail: "Пустой ответ")))
    ]
    for (failure, expected) in failures {
        let resolved = AssistantStateResolver.resolve(
            hasMessages: true,
            hasKey: true,
            providerName: "Provider",
            isWaiting: false,
            elapsedSeconds: 0,
            lastFailure: failure,
            lastVerdict: nil,
            lastErrorText: nil
        )
        check(resolved == expected, "Failure \(failure) resolved to \(String(describing: resolved)) instead of \(expected)")
    }
}

// 3. Переход по таймауту (нет бесконечной загрузки)
do {
    let timedOut = AssistantStateResolver.resolve(
        hasMessages: true,
        hasKey: true,
        providerName: "Gemini",
        isWaiting: true,
        elapsedSeconds: AssistantStateResolver.waitTimeout,
        lastFailure: nil,
        lastVerdict: nil,
        lastErrorText: nil
    )
    check(timedOut == .noNetwork(detail: "Ответ не пришёл вовремя"), "Expected timeout transition to .noNetwork")
}

// 4. Непустой здоровый чат -> nil
do {
    let healthy = AssistantStateResolver.resolve(
        hasMessages: true,
        hasKey: true,
        providerName: "Gemini",
        isWaiting: false,
        elapsedSeconds: 0,
        lastFailure: nil,
        lastVerdict: .works(milliseconds: 250, withoutKey: false),
        lastErrorText: nil
    )
    check(healthy == nil, "Expected nil for non-empty healthy chat")
}

// 5. Отсутствие дублирования строк между title / message / detail
do {
    let dupNetwork = AssistantStateResolver.cardModel(for: .noNetwork(detail: "Нет связи с сервисом"))
    check(dupNetwork.detail == nil, "Duplicate detail matching title should be suppressed")

    let dupModel = AssistantStateResolver.cardModel(for: .modelError(verdict: .serviceError(detail: "Сервис ответил ошибкой")))
    check(dupModel.detail == nil, "Duplicate detail matching verdict title should be suppressed")

    let states: [AssistantState] = [
        .empty(examples: AssistantStateResolver.defaultExamples),
        .noKey(providerName: "Claude"),
        .noNetwork(detail: "Код сети -1009"),
        .modelError(verdict: .badKey(detail: "Invalid API key")),
        .waiting(elapsedSeconds: 12)
    ]
    for state in states {
        let card = AssistantStateResolver.cardModel(for: state)
        check(!card.title.isEmpty && !card.message.isEmpty, "Title and message must be non-empty")
        check(card.title != card.message, "Title and message must not duplicate")
        if let detail = card.detail {
            check(detail != card.title && detail != card.message, "Detail must not duplicate title or message")
        }
    }
}

// 6. VoiceOver accessibilityLabel и symbol на всех действиях
do {
    let actions: [AssistantStateAction] = [.focusComposer, .openKeys, .retry, .switchModel, .stop]
    for action in actions {
        check(!action.title.isEmpty, "Action title must not be empty")
        check(!action.symbol.isEmpty, "Action symbol must not be empty")
        check(!action.accessibilityLabel.isEmpty, "Action accessibilityLabel must not be empty")
    }
}

print("PASS: AssistantStates (all checks passed)")
