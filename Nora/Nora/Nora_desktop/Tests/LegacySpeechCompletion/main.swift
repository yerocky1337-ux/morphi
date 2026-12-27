import Foundation

@MainActor
func check() async {
    var cancellations = 0
    let result = await withCheckedContinuation { continuation in
        let completion = LegacySpeechCompletion(continuation)
        completion.arm(timeout: 0.01) { cancellations += 1 }
        completion.finish("fixture")
        completion.finish("ignored")
    }
    try? await Task.sleep(nanoseconds: 40_000_000)
    precondition(result == "fixture" && cancellations == 0)

    let timedOut = await withCheckedContinuation { continuation in
        let completion = LegacySpeechCompletion(continuation)
        completion.arm(timeout: 0.01) { cancellations += 1 }
    }
    precondition(timedOut.hasPrefix("таймаут") && cancellations == 1)
}

await check()
print("PASS: speech callback and timeout complete at most once")
