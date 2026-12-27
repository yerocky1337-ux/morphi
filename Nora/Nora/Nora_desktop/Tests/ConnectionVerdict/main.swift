import Foundation

var failures = 0

func check(_ verdict: ConnectionVerdict, _ expected: ConnectionVerdict, _ name: String) {
    if verdict != expected {
        failures += 1
        print("FAIL \(name): получили \(verdict), ждали \(expected)")
    }
}

func expect(_ condition: Bool, _ name: String) {
    if !condition {
        failures += 1
        print("FAIL \(name)")
    }
}

let quotaBody = Data(#"{"error":{"message":"You exceeded your current quota, please check your plan and billing details"}}"#.utf8)
let balanceBody = Data(#"{"error":{"message":"Недостаточно средств на балансе"}}"#.utf8)
let keyBody = Data(#"{"error":{"message":"Incorrect API key provided"}}"#.utf8)
let modelBody = Data(#"{"error":{"message":"The model `gpt-4o` does not exist"}}"#.utf8)
let overloadedBody = Data(#"{"error":{"message":"Service is overloaded, try later"}}"#.utf8)
let okBody = Data(#"{"choices":[{"message":{"content":"pong"}}]}"#.utf8)
let claudeOKBody = Data(#"{"content":[{"type":"text","text":"pong"}]}"#.utf8)

check(ConnectionVerdict.classify(status: 200, payload: okBody, claude: false),
      .works(milliseconds: 0, withoutKey: false), "HTTP 200 с ответом")
check(ConnectionVerdict.classify(status: 200, payload: claudeOKBody, claude: true),
      .works(milliseconds: 0, withoutKey: false), "HTTP 200 от Claude")
check(ConnectionVerdict.classify(status: 200, payload: Data("{}".utf8), claude: false),
      .badAnswer(detail: nil), "HTTP 200 без содержимого")
check(ConnectionVerdict.classify(status: 200, payload: Data("{".utf8), claude: false),
      .badAnswer(detail: nil), "HTTP 200 с битым JSON")
check(ConnectionVerdict.classify(status: 401, payload: keyBody, claude: false),
      .badKey(detail: "Incorrect API key provided"), "HTTP 401")
check(ConnectionVerdict.classify(status: 403, payload: Data("{}".utf8), claude: false),
      .badKey(detail: nil), "HTTP 403 без текста")
check(ConnectionVerdict.classify(status: 403, payload: quotaBody, claude: false),
      .quota(detail: "You exceeded your current quota, please check your plan and billing details"), "HTTP 403 с квотой")
check(ConnectionVerdict.classify(status: 402, payload: balanceBody, claude: false),
      .quota(detail: "Недостаточно средств на балансе"), "HTTP 402 на русском")
check(ConnectionVerdict.classify(status: 404, payload: Data("{}".utf8), claude: false),
      .modelMissing(detail: "404"), "HTTP 404 без текста")
check(ConnectionVerdict.classify(status: 400, payload: modelBody, claude: false),
      .modelMissing(detail: "The model `gpt-4o` does not exist"), "HTTP 400 про модель")
check(ConnectionVerdict.classify(status: 400, payload: Data(#"{"error":{"message":"bad request"}}"#.utf8), claude: false),
      .serviceError(detail: "bad request"), "HTTP 400 без модели")
check(ConnectionVerdict.classify(status: 429, payload: overloadedBody, claude: false),
      .quota(detail: "Service is overloaded, try later"), "HTTP 429")
check(ConnectionVerdict.classify(status: 429, payload: modelBody, claude: false),
      .modelMissing(detail: "The model `gpt-4o` does not exist"), "HTTP 429 про модель")
check(ConnectionVerdict.classify(status: 503, payload: overloadedBody, claude: false),
      .serviceError(detail: "Service is overloaded, try later"), "HTTP 503")
check(ConnectionVerdict.classify(status: nil, payload: Data(), claude: false, transport: "The Internet connection appears to be offline."),
      .noNetwork(detail: "The Internet connection appears to be offline."), "нет сети")
check(ConnectionVerdict.classify(status: nil, payload: Data(), claude: false, transport: "unsupported URL"),
      .badAddress(detail: "unsupported URL"), "битый адрес")

let success = ConnectionVerdict.classify(status: 200, payload: okBody, claude: false)
    .withTiming(milliseconds: 412, withoutKey: true)
check(success, .works(milliseconds: 412, withoutKey: true), "успех с временем и без ключа")
expect(success.isSuccess, "успех помечен успехом")
expect(success.detail == nil, "у успеха нет текста ошибки")
expect(ConnectionVerdict.badKey(detail: "  ").detail == nil, "пробелы в detail отсекаются")
expect(!ConnectionVerdict.quota(detail: nil).isSuccess, "квота не успех")
check(ConnectionVerdict.noKey.withTiming(milliseconds: 9, withoutKey: false), .noKey, "время не приклеивается к ошибке")

expect(ConnectionVerdict.noKey.title == "Ключ не введён", "заголовок без ключа")
expect(!ConnectionVerdict.quota(detail: nil).advice.isEmpty, "совет по квоте не пуст")
expect(ConnectionVerdict.quota(detail: "мало монет").summary == "Закончилась квота: мало монет", "summary квоты с текстом")
expect(ConnectionVerdict.badAddress(detail: nil).summary == ConnectionVerdict.badAddress(detail: nil).title, "summary адреса равен заголовку")

check(ConnectionVerdict.from(.key), .badKey(detail: nil), "from key")
check(ConnectionVerdict.from(.forbidden), .noAccess(detail: nil), "from forbidden")
check(ConnectionVerdict.from(.model("gpt")), .modelMissing(detail: "gpt"), "from model")
check(ConnectionVerdict.from(.rateLimit(42)), .quota(detail: "Повторить через 42 с"), "from rateLimit")
check(ConnectionVerdict.from(.rateLimit(nil)), .quota(detail: nil), "from rateLimit без задержки")
check(ConnectionVerdict.from(.server(502)), .serviceError(detail: "HTTP 502"), "from server")
check(ConnectionVerdict.from(.timeout(receiving: false)), .noNetwork(detail: "Нет ответа за 30 с"), "from timeout")
check(ConnectionVerdict.from(.empty), .badAnswer(detail: "Пустой ответ"), "from empty")
check(ConnectionVerdict.from(.network(-1009)), .noNetwork(detail: "Код сети -1009"), "from network")
check(ConnectionVerdict.from(.address), .badAddress(detail: nil), "from address")

let all: [ConnectionVerdict] = [.works(milliseconds: 1, withoutKey: false), .noKey, .badKey(detail: nil), .noAccess(detail: nil),
                                .modelMissing(detail: nil), .quota(detail: nil), .noNetwork(detail: nil), .serviceError(detail: nil),
                                .badAddress(detail: nil), .badAnswer(detail: nil)]
for verdict in all {
    expect(!verdict.title.isEmpty && !verdict.advice.isEmpty, "пустой заголовок или совет: \(verdict)")
}
if failures > 0 {
    print("FAIL: \(failures) проверок не прошли")
    exit(1)
}
print("PASS: \(all.count) итогов подключения, классификация кодов и сетевых ошибок")
