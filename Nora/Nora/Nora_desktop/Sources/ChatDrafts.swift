import Foundation

/// Drafts live outside the chat archive so typing never rewrites the conversation history.
final class ChatDrafts {
    static let attachmentLimit = 10

    struct Model: Codable, Equatable {
        let provider: String
        let name: String
        let slot: String?
    }

    struct Entry: Codable, Equatable {
        var text = ""
        var attachments: [URL] = []
        var screenshots: Set<URL> = []
        var model: Model?

        var isEmpty: Bool { text.isEmpty && attachments.isEmpty && model == nil }
    }

    private struct State: Codable {
        var newID = UUID().uuidString
        var entries: [String: Entry] = [:]
    }

    private let file: URL?
    private var state = State()
    private var knownChats: Set<String>
    private var dirty = false
    private var writeTask: DispatchWorkItem?
    private var storageUnreadable = false
    private var reportedWriteFailure = false
    var onWriteFailure: (() -> Void)?
    var onAttachmentsChanged: ((String) -> Void)?

    init(file: URL?, chatIDs: [String]) {
        self.file = file
        knownChats = Set(chatIDs)
        guard let file else { return }
        do {
            state = try JSONDecoder().decode(State.self, from: Data(contentsOf: file))
            // The archive can reach disk before the next blank conversation ID.
            if knownChats.contains(state.newID) { state.newID = UUID().uuidString }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return
        } catch {
            storageUnreadable = true
        }
    }

    var newID: String { state.newID }

    subscript(id: String) -> Entry { state.entries[id] ?? Entry() }

    func update(_ id: String, flushImmediately: Bool = true, _ change: (inout Entry) -> Void) {
        guard id == newID || knownChats.contains(id) else { return }
        let previous = self[id]
        var entry = previous
        change(&entry)
        guard previous != entry else { return }
        state.entries[id] = entry.isEmpty ? nil : entry
        dirty = true
        if flushImmediately {
            flush()
        } else {
            writeTask?.cancel()
            let task = DispatchWorkItem { [weak self] in self?.flush() }
            writeTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: task)
        }
    }

    @discardableResult
    func attach(_ urls: [URL], to id: String, screenshot: URL? = nil, model: Model? = nil) -> Bool {
        let previous = self[id].attachments.count
        update(id) { entry in
            let available = max(0, Self.attachmentLimit - entry.attachments.count)
            guard available > 0, !urls.isEmpty else { return }
            entry.attachments += urls.prefix(available)
            if let screenshot { entry.screenshots.insert(screenshot) }
            if entry.model == nil { entry.model = model }
        }
        guard previous != self[id].attachments.count else { return false }
        onAttachmentsChanged?(id)
        return true
    }

    /// The first reply gives the conversation its archive entry. An attachment
    /// picker already open still points to the same ID after that transition.
    func archiveNewChat() {
        knownChats.insert(newID)
        state.newID = UUID().uuidString
        dirty = true
        flush()
    }

    /// Re-register a deleted archive entry before restoring its pending input.
    func restore(_ entry: Entry, for id: String) {
        knownChats.insert(id)
        update(id) { $0 = entry }
    }

    func delete(_ id: String) {
        knownChats.remove(id)
        guard state.entries.removeValue(forKey: id) != nil else { return }
        dirty = true
        flush()
    }

    func flush() {
        writeTask?.cancel()
        writeTask = nil
        guard dirty, let file else { return }
        do {
            guard !storageUnreadable else { throw CocoaError(.fileReadCorruptFile) }
            try PrivateSecretsFile.replace(JSONEncoder().encode(state), at: file)
            dirty = false
            reportedWriteFailure = false
        } catch {
            if !reportedWriteFailure {
                reportedWriteFailure = true
                onWriteFailure?()
            }
        }
    }
}
