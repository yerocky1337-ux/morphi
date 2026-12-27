import Foundation

typealias Validation = AIConnectionProbe.Validation
let samples: [(String, Bool, Validation)] = [
    (#"{"choices":[]}"#, false, .empty),
    (#"{"content":[]}"#, true, .empty),
    (#"{"choices":[{"message":{"content":"   "}}]}"#, false, .empty),
    (#"{"content":[{"type":"thinking","thinking":"fixture"}]}"#, true, .empty),
    (#"{"choices":[{"message":{"content":null}}]}"#, false, .empty),
    (#"{"choices":"wrong"}"#, false, .malformed),
    (#"{"content":"wrong"}"#, true, .malformed),
    ("{", false, .malformed),
    ("{", true, .malformed),
    (#"{"error":{},"choices":[]}"#, false, .malformed),
    (#"{"choices":[{"message":{"content":"pong"}}]}"#, false, .valid),
    (#"{"content":[{"type":"text","text":"pong"}]}"#, true, .valid),
]
for (index, sample) in samples.enumerated() {
    precondition(AIConnectionProbe.validate(Data(sample.0.utf8), claude: sample.1) == sample.2,
                 "Incorrect validation for response fixture \(index)")
}
print("PASS: empty, malformed and valid connection responses")
