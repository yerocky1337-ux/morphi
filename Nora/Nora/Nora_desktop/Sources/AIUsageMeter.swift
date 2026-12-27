import Foundation
import os

struct AIUsageMeter {
    private static let log = Logger(subsystem: "ru.nora.desktop", category: "AIUsage")
    private(set) var model: String?
    private var counters: [String: Any] = [:]
    private var isClaude = false

    mutating func capture(_ response: [String: Any], claude: Bool) {
        isClaude = claude
        if let model = response["model"] as? String, !model.isEmpty { self.model = model }
        if let usage = response["usage"] as? [String: Any] {
            counters.merge(usage) { previous, next in next is NSNull ? previous : next }
        }
    }

    var tokens: AIUsageTokenBreakdown? {
        if isClaude {
            guard let input = count(counters["input_tokens"]),
                  let output = count(counters["output_tokens"]) else { return nil }
            return AIUsageTokenBreakdown(input: input, output: output,
                                         cacheRead: count(counters["cache_read_input_tokens"]) ?? 0,
                                         cacheWrite: count(counters["cache_creation_input_tokens"]) ?? 0)
        }
        guard let input = count(counters["prompt_tokens"]),
              let output = count(counters["completion_tokens"]) else { return nil }
        let detail = counters["prompt_tokens_details"] as? [String: Any]
        let cached = count(detail?["cached_tokens"]) ?? count(counters["prompt_cache_hit_tokens"]) ?? 0
        guard cached <= input else { return nil }
        return AIUsageTokenBreakdown(input: input - cached, output: output, cacheRead: cached)
    }

    var cacheWriteLong: Int64? {
        guard isClaude, let cache = counters["cache_creation"] as? [String: Any] else { return nil }
        return count(cache["ephemeral_1h_input_tokens"])
    }

    private func count(_ value: Any?) -> Int64? {
        guard let number = value as? Int64, number >= 0 else { return nil }
        return number
    }

    func record(requestedModel: String, service: String, complete: Bool = true) {
        do {
            try AIUsageReader.recordNoraRequest(model: model ?? requestedModel,
                                                usage: complete ? tokens : nil, service: service,
                                                cacheWriteLong: complete ? cacheWriteLong : nil)
        } catch {
            Self.log.error("Could not save local Nora usage metadata")
        }
    }
}
