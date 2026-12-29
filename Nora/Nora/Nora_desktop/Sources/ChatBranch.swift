import Foundation

struct ChatRecord: Codable {
    var said: String
    var reply: String
    var date: Date
    var steps: [String]
    var attachments: [URL]
    var branch: ChatBranch?
    var interrupted: Bool?
    static let interruption = "Ответ прерван при смене чата."

    init(said: String, reply: String, date: Date, steps: [String] = [], attachments: [URL] = []) {
        self.said = said
        self.reply = reply
        self.date = date
        self.steps = steps
        self.attachments = attachments
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        said = try values.decode(String.self, forKey: .said)
        reply = try values.decode(String.self, forKey: .reply)
        date = try values.decode(Date.self, forKey: .date)
        steps = try values.decodeIfPresent([String].self, forKey: .steps) ?? []
        attachments = try values.decodeIfPresent([URL].self, forKey: .attachments) ?? []
        branch = try values.decodeIfPresent(ChatBranch.self, forKey: .branch)
        interrupted = try values.decodeIfPresent(Bool.self, forKey: .interrupted)
    }
}

// The selected continuation lives in the ordinary history. Each other slot
// owns the entire suffix, including any later forks, without a back reference.
struct ChatBranch: Codable {
    var selected = 0
    var others: [[ChatRecord]] = []
    var questionPinned = false
    var answerPinned = false
    var needsAnswer = false

    mutating func fork(_ suffix: [ChatRecord], editing: Bool) {
        guard var first = suffix.first else { return }
        first.branch = ChatBranch(questionPinned: questionPinned, answerPinned: answerPinned,
                                  needsAnswer: needsAnswer)
        others.insert([first] + suffix.dropFirst(), at: min(max(selected, 0), others.count))
        selected = others.count
        answerPinned = false
        needsAnswer = editing
    }

    func switching(_ suffix: [ChatRecord], to index: Int) -> [ChatRecord]? {
        guard (0...others.count).contains(index), index != selected,
              (0...others.count).contains(selected) else { return nil }
        var state = self
        var next = others[index < selected ? index : index - 1]
        guard let first = next.first else { return nil }
        state.fork(suffix, editing: false)
        state.others.remove(at: index)
        state.selected = index
        state.questionPinned = first.branch?.questionPinned == true
        state.answerPinned = first.branch?.answerPinned == true
        state.needsAnswer = first.branch?.needsAnswer == true
        next[0].branch = state
        return next
    }
}
