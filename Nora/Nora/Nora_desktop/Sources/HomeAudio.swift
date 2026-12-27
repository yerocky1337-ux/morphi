import Foundation

struct HomeSpeaker: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let room: String
    let roomName: String
    let name: String
    let online: Bool
    let writable: Bool
    let group: String?
    let groupName: String?
    let groupMuted: Bool
    var stream: String?
    let title: String?
    let artist: String?
    let status: String
    let canSwitch: Bool
    var muted: Bool
    var percent: Int

    static func validID(_ value: String) -> Bool {
        value.utf8.count <= 96 &&
            value.range(of:#"^[A-Za-z0-9._:-]+(?:#[1-9][0-9]{0,3})?\z"#,options:.regularExpression) != nil
    }
    static func validLabel(_ value: String) -> Bool {
        value.unicodeScalars.count <= 120 && !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
            value.rangeOfCharacter(from:.controlCharacters.union(.newlines)) == nil
    }
    var valid: Bool {
        Self.validID(id) && room.range(of:#"^[a-z0-9_-]{1,48}\z"#,options:.regularExpression) != nil &&
            HomeRoom.validName(roomName) && Self.validLabel(name) &&
            [group,groupName,stream,title,artist].compactMap { $0 }.allSatisfy(Self.validLabel) &&
            ["idle","playing","disabled","unknown"].contains(status) && (0...100).contains(percent) &&
            (!writable || online) && (!online || group != nil) && (!canSwitch || (writable && group != nil))
    }
    var detail: String {
        guard online else { return "Колонка не в сети" }
        let state: String
        switch status {
        case "playing":
            let song = [artist,title].compactMap { $0 }.joined(separator:" — ")
            state = song.isEmpty ? "Играет музыка" : song
        case "idle": state = "Пауза"
        case "disabled": state = "Поток выключен"
        default: state = "Нет данных о треке"
        }
        let flag = groupMuted ? "В группе выключен звук" : !writable ? "Только просмотр" : nil
        return [flag,state].compactMap { $0 }.joined(separator:" · ")
    }
}

struct HomeAudio: Codable, Equatable, Sendable {
    var speakers: [HomeSpeaker]
    let streams: [String]
    var valid: Bool {
        speakers.count <= 64 && streams.count <= 64 && Set(streams).count == streams.count &&
            streams.allSatisfy(HomeSpeaker.validLabel) && speakers.allSatisfy(\.valid) &&
            Set(speakers.map(\.room)).count == speakers.count && Set(speakers.map(\.id)).count == speakers.count &&
            (!streams.isEmpty || !speakers.contains(where:\.canSwitch))
    }

    func members(of group: String) -> [HomeSpeaker] { speakers.filter { $0.group == group } }
    func confirms(_ change: AudioChange) -> Bool {
        guard let item = speakers.first(where:{ $0.id == change.id }), item.online else { return false }
        switch change {
        case .level(_,let n): return item.percent == n
        case .mute(_,let muted): return item.muted == muted
        case .stream(_,let group,let members,let stream):
            let actual = self.members(of:group)
            return item.group == group && Set(actual.map(\.id)) == Set(members) && actual.allSatisfy { $0.stream == stream }
        }
    }
}

enum AudioChange: Sendable {
    case level(String,Int)
    case mute(String,Bool)
    case stream(String,group:String,members:[String],stream:String)

    var id: String {
        switch self {
        case .level(let id,_), .mute(let id,_), .stream(let id,_,_,_): return id
        }
    }

    func data() throws -> Data {
        guard HomeSpeaker.validID(id) else { throw HomeIssue("unknown_speaker") }
        var body: [String:Any] = ["id":id]
        switch self {
        case .level(_,let n):
            guard (0...100).contains(n) else { throw HomeIssue("invalid_audio") }
            body["percent"] = n
        case .mute(_,let flag): body["muted"] = flag
        case .stream(_,let group,let members,let stream):
            guard HomeSpeaker.validLabel(group), HomeSpeaker.validLabel(stream), (1...64).contains(members.count),
                  members.contains(id), Set(members).count == members.count,
                  members.allSatisfy(HomeSpeaker.validID) else { throw HomeIssue("invalid_audio") }
            body["group"] = group
            body["members"] = members
            body["stream"] = stream
        }
        return try JSONSerialization.data(withJSONObject:body)
    }
}

extension HomeClient {
    func sound() async throws -> HomeAudio {
        let value = try await send(.audio,as:HomeAudio.self)
        guard value.valid else { throw HomeIssue("audio_response") }
        return value
    }

    func changeSound(_ command: AudioChange) async throws -> HomeAudio {
        struct Receipt: Decodable { let id: String; let accepted: Bool }
        let reply = try await send(.changeAudio(command),as:Receipt.self)
        guard reply.accepted, reply.id == command.id else { throw HomeIssue("audio_unconfirmed") }
        // Never repeat writes. Check actual device state independently.
        try Task.checkCancellation()
        let current = try await sound()
        guard current.confirms(command) else { throw HomeIssue("audio_unconfirmed") }
        return current
    }
}
