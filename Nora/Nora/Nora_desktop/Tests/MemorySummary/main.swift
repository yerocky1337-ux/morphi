import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private func makeTurns(count: Int, factualLines: [String]) -> [MemorySummaryTurn] {
    var turns: [MemorySummaryTurn] = factualLines.map { MemorySummaryTurn(said: $0, reply: "Поняла.") }
    while turns.count < count {
        turns.append(MemorySummaryTurn(said: "Окей, спасибо", reply: "Рада помочь."))
    }
    return turns
}

// 1. Settings clamping and Codable round-trip
do {
    let low = MemorySummarySettings(enabled: true, messageThreshold: 1)
    expect(low.messageThreshold == 4, "Threshold should clamp to minimum 4")

    var high = MemorySummarySettings(enabled: false, messageThreshold: 500)
    expect(high.messageThreshold == 200, "Threshold should clamp to maximum 200")
    high.messageThreshold = 2
    expect(high.messageThreshold == 4, "Mutated threshold should clamp to 4")

    let data = try JSONEncoder().encode(MemorySummarySettings(enabled: true, messageThreshold: 12))
    let decoded = try JSONDecoder().decode(MemorySummarySettings.self, from: data)
    expect(decoded == MemorySummarySettings(enabled: true, messageThreshold: 12), "Settings Codable round-trip")
}

// 2. Below threshold returns nil
do {
    let engine = MemorySummaryEngine(settings: MemorySummarySettings(enabled: true, messageThreshold: 6))
    let turns = makeTurns(count: 5, factualLines: [
        "Меня зовут Аня",
        "Работаю над проектом Nora Desktop",
        "Как сделать сборку?"
    ])
    let proposal = engine.propose(chatID: "chat-1", turns: turns, existing: [])
    expect(proposal == nil, "Below threshold must return nil")
}

// 3. At >= N proposes facts, excludes questions/boilerplate, sets source == "сводка"
do {
    let engine = MemorySummaryEngine(settings: MemorySummarySettings(enabled: true, messageThreshold: 6))
    let turns = [
        MemorySummaryTurn(said: "Привет", reply: "Привет!"),
        MemorySummaryTurn(said: "Меня зовут Аня", reply: "Приятно познакомиться!"),
        MemorySummaryTurn(said: "Работаю над проектом Nora Desktop", reply: "Звучит здорово."),
        MemorySummaryTurn(said: "Договорились использовать Swift для клиента", reply: "Зафиксировала."),
        MemorySummaryTurn(said: "Предпочитаю короткие ответы без воды", reply: "Учту."),
        MemorySummaryTurn(said: "Дедлайн по релизу 15 мая", reply: "Пометила дату."),
        MemorySummaryTurn(said: "Когда следующий релиз?", reply: "15 мая."),
        MemorySummaryTurn(said: "Спасибо", reply: "Пожалуйста!")
    ]
    let proposal = engine.propose(chatID: "chat-2", turns: turns, existing: [])
    expect(proposal != nil, "At >= threshold should propose facts")
    if let proposal {
        expect(proposal.chatID == "chat-2", "Proposal chatID matches")
        expect(proposal.candidates.count == 5, "Should extract 5 factual turns and skip questions/boilerplate, got \(proposal.candidates.count)")
        expect(proposal.candidates.allSatisfy { $0.source == "сводка" }, "All candidates must have source == 'сводка'")
        expect(!proposal.candidates.contains { $0.text.contains("?") }, "Questions must be excluded")
        expect(!proposal.candidates.contains { $0.text.lowercased().contains("привет") || $0.text.lowercased().contains("спасибо") }, "Boilerplate must be excluded")
    }
}

// 4. Disabled returns nil
do {
    let engine = MemorySummaryEngine(settings: MemorySummarySettings(enabled: false, messageThreshold: 4))
    let turns = makeTurns(count: 4, factualLines: ["Я люблю зелёный чай", "Дедлайн в пятницу"])
    let proposal = engine.propose(chatID: "chat-disabled", turns: turns, existing: [])
    expect(proposal == nil, "Disabled engine must return nil")
}

// 5. "Не надо" (dismiss) suppresses future proposals for that chat
do {
    let engine = MemorySummaryEngine(settings: MemorySummarySettings(enabled: true, messageThreshold: 4))
    let turns = makeTurns(count: 4, factualLines: ["Я живу в Казани", "Предпочитаю тёмную тему"])
    engine.dismiss(chatID: "chat-dismiss")
    expect(engine.propose(chatID: "chat-dismiss", turns: turns, existing: []) == nil, "Dismissed chat must stay suppressed")
    expect(engine.propose(chatID: "chat-other", turns: turns, existing: []) != nil, "Other chat should still propose")
}

// 6. "Не сейчас" (snooze) suppresses in current session
do {
    let engine = MemorySummaryEngine(settings: MemorySummarySettings(enabled: true, messageThreshold: 4))
    let turns = makeTurns(count: 4, factualLines: ["Я работаю дизайнером", "Договорились созвониться в пятницу"])
    engine.snooze(chatID: "chat-snooze")
    expect(engine.propose(chatID: "chat-snooze", turns: turns, existing: []) == nil, "Snoozed chat must not propose in current session")
}

// 7, 8, 9. apply -> MemoryArchive round-trip, repeat summary deduplication/fingerprint, undo
do {
    let engine = MemorySummaryEngine(settings: MemorySummarySettings(enabled: true, messageThreshold: 4))
    let existingItem = MemoryItem(
        id: "existing-1",
        text: "Зовут Аня",
        category: MemoryCategory.person.rawValue,
        created: Date(timeIntervalSince1970: 1_700_000_000),
        source: "голос"
    )
    let turns = makeTurns(count: 4, factualLines: [
        "Меня зовут Аня",
        "Я люблю кофе",
        "Я люблю кофе",
        "Работаю над проектом Nora Desktop"
    ])

    guard let proposal = engine.propose(chatID: "chat-apply", turns: turns, existing: [existingItem]) else {
        expect(false, "Expected proposal for chat-apply")
        exit(1)
    }

    // Existing "Зовут Аня" and duplicate "Я люблю кофе" must be deduplicated
    expect(proposal.candidates.count == 2, "Expected 2 unique new candidates, got \(proposal.candidates.count)")

    // Repeat summary on another chat with identical candidates must not re-propose same fingerprint
    let repeatProposal = engine.propose(chatID: "chat-apply-repeat", turns: turns, existing: [existingItem])
    expect(repeatProposal == nil, "Identical summary fingerprint must not be proposed twice")

    // Apply
    let applied = engine.apply(proposal, into: [existingItem])
    expect(applied.addedIDs.count == 2, "Expected 2 added IDs")
    expect(applied.updated.count == 3, "Expected 3 total items after apply")

    // MemoryArchive encode/decode round-trip
    let archive = MemoryArchive(items: applied.updated)
    let encoded = try JSONEncoder().encode(archive)
    let decoded = try MemoryArchive.decode(encoded)
    expect(decoded.items.count == 3, "MemoryArchive round-trip must preserve 3 items")
    expect(decoded.items.contains { $0.source == "сводка" }, "Archive must preserve 'сводка' source")

    // Re-proposing on a new engine with updated existing items must return nil (no duplicates)
    let freshEngine = MemorySummaryEngine(settings: MemorySummarySettings(enabled: true, messageThreshold: 4))
    expect(freshEngine.propose(chatID: "chat-apply-2", turns: turns, existing: applied.updated) == nil,
           "Facts already in existing memory must not be proposed again")

    // Undo removes added items cleanly
    let rolledBack = engine.undo(addedIDs: applied.addedIDs, from: applied.updated)
    expect(rolledBack == [existingItem], "Undo must cleanly restore pre-apply items")
}

print("MemorySummary tests: ALL PASSED")
