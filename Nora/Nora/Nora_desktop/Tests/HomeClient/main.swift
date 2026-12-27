import Foundation

let credential = String(repeating: "x", count: 32)
let origin = "http://127.0.0.1:8100"
let connection = HomeConnection(address: origin, home: credential, server: "mini-key")!
for bad in ["http://192.168.0.1", "http://localhost.example.com", "https://user@host", "http://127.0.0.1:99999",
            "https://nora/path", "https://nora?token=x", "https://nora#test", "file:///tmp/x", ""] {
    precondition(HomeConnection.validate(bad) == nil, bad)
}
precondition(HomeConnection.validate("https://nora.local/") != nil)
precondition(HomeConnection(address: origin, home: credential + "\n", server: "") == nil)
let record = try JSONEncoder().encode(connection)
let restored = try JSONDecoder().decode(HomeConnection.self, from: record)
precondition(restored == connection)
let state = try connection.request(.state("light.desk"))
precondition(state.url?.absoluteString == origin + "/home/state?id=light.desk")
precondition(state.value(forHTTPHeaderField: "X-Nora-Home") == credential)
precondition(state.value(forHTTPHeaderField: "X-Nora-Token") == "mini-key")
precondition(state.httpMethod == "GET" && state.httpBody == nil)
for bad: HomeRequest in [.state("lock.front"), .state("light.desk\n"), .state("light.desk/.."),
                         .setLight("light.desk", on: false, brightness: 1),
                         .setLight("light.desk", on: true, brightness: 256)] {
    precondition((try? connection.request(bad)) == nil)
}

final class Fixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let light = #"{"id":"light.desk","name":"Стол","state":"off","dimmable":true,"writable":true,"room":"Кабинет"}"#
        let url = request.url!
        var status = 200
        let body: String
        switch url.path {
        case "/home/devices":
            let study = #"{"id":"study","name":"Кабинет","pi":"pi-study","speaker":"00:12:34:56:78:90","online":true,"listening":true}"#
            let hall = #"{"id":"hall","name":"Прихожая","pi":"pi-hall","online":false,"listening":false}"#
            let storage = #"{"id":"storage","name":"Кладовая","pi":null,"speaker":null,"online":false,"listening":false}"#
            switch request.value(forHTTPHeaderField: "X-Nora-Token") {
            case "legacy": body = #"{"devices":[\#(light)],"mqtt":"online"}"#
            case "empty": body = #"{"devices":[],"mqtt":"online","rooms":[\#(hall),\#(storage)]}"#
            case "duplicate": body = #"{"devices":[],"mqtt":"online","rooms":[\#(study),\#(study)]}"#
            case "duplicate-pi":
                let duplicate = hall.replacingOccurrences(of: "pi-hall", with: "pi-study")
                body = #"{"devices":[],"mqtt":"online","rooms":[\#(study),\#(duplicate)]}"#
            case "offline-voice":
                let offline = study.replacingOccurrences(of: #""online":true"#, with: #""online":false"#)
                body = #"{"devices":[],"mqtt":"online","rooms":[\#(offline)]}"#
            case "bad-name":
                let invalid = hall.replacingOccurrences(of: "Прихожая", with: #"Прихожая\n"#)
                body = #"{"devices":[],"mqtt":"online","rooms":[\#(invalid)]}"#
            case "bad-pi":
                let invalid = hall.replacingOccurrences(of: "pi-hall", with: "pi/hall")
                body = #"{"devices":[],"mqtt":"online","rooms":[\#(invalid)]}"#
            case "configuration":
                status = 503
                body = #"{"error":"rooms_configuration"}"#
            default:
                body = #"{"devices":[\#(light)],"mqtt":"online","rooms":[\#(study),\#(hall),\#(storage)]}"#
            }
        case "/home/state" where url.query == "id=light.desk": body = #"{"device":\#(light)}"#
        case "/home/audio":
            let token = request.value(forHTTPHeaderField:"X-Nora-Token")
            let speaker = #"{"id":"desk#2","room":"study","roomName":"Кабинет","name":"Стол","online":true,"writable":true,"group":"group-1","groupMuted":false,"stream":"Radio","status":"playing","canSwitch":true,"muted":false,"percent":45}"#
            if request.httpMethod == "POST" {
                body = token == "bad-receipt" ? #"{"id":"wrong","accepted":true}"# : #"{"id":"desk#2","accepted":true}"#
            } else if token == "duplicate-audio" {
                body = #"{"streams":["Radio"],"speakers":[\#(speaker),\#(speaker)]}"#
            } else {
                body = #"{"streams":["Radio"],"speakers":[\#(speaker)]}"#
            }
        case "/home/action":
            precondition(request.httpMethod == "POST")
            body = #"{"id":"light.desk","accepted":true}"#
        default: status = 403; body = #"{"error":"home_read_only"}"#
        }
        let reply = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

let config = URLSessionConfiguration.ephemeral
config.protocolClasses = [Fixture.self]
let session = URLSession(configuration: config)
let client = HomeClient(connection, session: session)
Task {
    do {
        let home = try await client.snapshot()
        let before = try await client.state("light.desk")
        precondition(home.devices.first == before && home.relayReady)
        guard let rooms = home.rooms, rooms.count == 3 else { fatalError("missing rooms") }
        precondition(home.pollInterval < 15 && rooms[0].name == before.room && rooms[0].speaker == "00:12:34:56:78:90")
        precondition(rooms[0].presence(mqtt: home.mqtt) == .heardVoice)
        precondition(rooms[0].presence(mqtt: "offline") == .unknown)
        precondition(rooms[0].presence(mqtt: "disabled") == .unknown)
        precondition(rooms[1].presence(mqtt: home.mqtt) == .offline && rooms[2].presence(mqtt: home.mqtt) == .unconfigured)
        let changed = HomeLight(id: before.id, name: before.name, state: "on", brightness: 70,
                                dimmable: true, writable: true, room: before.room)
        let updated = home.replacing(changed)
        precondition(updated.devices == [changed] && updated.rooms == rooms && updated.mqtt == home.mqtt)

        func fixture(_ variant: String) async throws -> HomeSnapshot {
            let auth = HomeConnection(address: origin, home: credential, server: variant)!
            return try await HomeClient(auth, session: session).snapshot()
        }
        let legacy = try await fixture("legacy")
        precondition(legacy.rooms == nil && legacy.pollInterval == 15 && legacy.devices.first?.room == "Кабинет")
        let empty = try await fixture("empty")
        precondition(empty.devices.isEmpty && empty.rooms?.count == 2)
        for variant in ["duplicate", "duplicate-pi", "bad-pi", "bad-name", "offline-voice", "configuration"] {
            do {
                _ = try await fixture(variant)
                fatalError("accepted malformed room data: \(variant)")
            } catch let error as HomeIssue {
                precondition(error.code == (variant == "configuration" ? "rooms_configuration" : "rooms_response"))
            }
        }
        let request = try connection.request(.setLight("light.desk", on: true, brightness: 70))
        let json = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String:Any]
        precondition(json["brightness"] as? Int == 70 && json["action"] as? String == "turn_on")
        try await client.setLight("light.desk", on: true, brightness: 70)
        do {
            _ = try await client.state("light.blocked")
            fatalError("accepted unexpected response")
        } catch let error as HomeIssue { precondition(error.code == "home_read_only") }
        print("PASS: home config, local origin, auth headers, legacy and empty rooms, Pi presence, malformed rooms, light state, action and denied write")
        let sound = try await client.sound()
        precondition(sound.valid && sound.speakers.count == 1 && sound.speakers.first?.roomName == "Кабинет")
        let level = AudioChange.level("desk#2",45)
        let mute = AudioChange.mute("desk#2",false)
        let group = AudioChange.stream("desk#2",group:"group-1",members:["desk#2"],stream:"Radio")
        for change in [level,mute,group] {
            let post = try connection.request(.changeAudio(change))
            precondition(post.httpMethod == "POST" && post.url?.path == "/home/audio")
            let confirmed = try await client.changeSound(change)
            precondition(confirmed.confirms(change))
        }
        let invalid: [AudioChange] = [.level("internal",101),.level("desk#2",-1),.mute("desk#",true),
            .stream("desk#2",group:"group-1",members:["desk"],stream:"Radio"),
            .stream("desk#2",group:"group-1",members:["desk#2","desk#2"],stream:"Radio")]
        for item in invalid { precondition((try? item.data()) == nil) }
        precondition(!HomeSpeaker.validID("room/1") && HomeSpeaker.validID("ab:cd#2"))
        for token in ["duplicate-audio","bad-receipt","unconfirmed"] {
            let api = HomeClient(HomeConnection(address:origin,home:credential,server:token)!,session:session)
            do {
                _ = try await api.changeSound(.level("desk#2",75))
                fatalError("accepted stale audio state")
            } catch let issue as HomeIssue {
                precondition(issue.code == (token == "duplicate-audio" ? "audio_response" : "audio_unconfirmed"))
            }
        }
        print("PASS: audio snapshot, #2 client, room volume, mute, group stream, invalid and stale responses")
        session.invalidateAndCancel()
        exit(0)
    } catch { fatalError(error.localizedDescription) }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 10) { fatalError("timeout") }
dispatchMain()
