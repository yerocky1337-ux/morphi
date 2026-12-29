import Foundation

// MARK: - F30: Home Assistant & MQTT Voice Control

enum SmartHomeEntityKind: String, Codable, CaseIterable, Sendable {
    case light
    case `switch`
    case climate
    case scene
    case sensor
}

enum SmartHomeAction: String, Codable, Equatable, Sendable {
    case turnOn = "turn_on"
    case turnOff = "turn_off"
    case status
    case activateScene = "activate_scene"
    case setTemperature = "set_temperature"
}

struct SmartHomeEntity: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var name: String
    var room: String?
    var kind: SmartHomeEntityKind
    var mqttCommandTopic: String?
    var mqttStateTopic: String?
    var homeAssistantEntityID: String?
    var aliases: [String]

    init(
        id: String,
        name: String,
        room: String? = nil,
        kind: SmartHomeEntityKind,
        mqttCommandTopic: String? = nil,
        mqttStateTopic: String? = nil,
        homeAssistantEntityID: String? = nil,
        aliases: [String] = []
    ) {
        self.id = id
        self.name = name
        self.room = room
        self.kind = kind
        self.mqttCommandTopic = mqttCommandTopic
        self.mqttStateTopic = mqttStateTopic
        self.homeAssistantEntityID = homeAssistantEntityID
        self.aliases = aliases
    }
}

struct SmartHomeConfig: Codable, Equatable, Sendable {
    var homeAssistantURL: String
    var homeAssistantToken: String
    var mqttBaseTopic: String
    var entities: [SmartHomeEntity]

    init(
        homeAssistantURL: String = "",
        homeAssistantToken: String = "",
        mqttBaseTopic: String = "home",
        entities: [SmartHomeEntity] = []
    ) {
        self.homeAssistantURL = homeAssistantURL
        self.homeAssistantToken = homeAssistantToken
        self.mqttBaseTopic = mqttBaseTopic
        self.entities = entities
    }
}

struct SmartHomeCommand: Equatable, Sendable {
    let action: SmartHomeAction
    let entity: SmartHomeEntity
    let numericValue: Double?
}

struct SmartHomeDispatchPayload: Equatable, Sendable {
    let mqttTopic: String?
    let mqttPayload: String?
    let haEndpointPath: String?
    let haJSONBody: [String: String]?
}

enum SmartHomeVoiceParser {
    static func parse(_ raw: String, entities: [SmartHomeEntity]) -> SmartHomeCommand? {
        let lower = raw
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "ё", with: "е")
        guard !lower.isEmpty else { return nil }

        // Status query
        if lower.contains("статус дома") || lower.contains("home status") || lower.contains("что дома") {
            let target = entities.first ?? SmartHomeEntity(id: "home", name: "Дом", kind: .sensor)
            return SmartHomeCommand(action: .status, entity: target, numericValue: nil)
        }

        // Scene activation
        let isScene = lower.contains("сцен") || lower.contains("scene") || lower.contains("режим ")
        if isScene {
            if let entity = bestMatch(in: lower, entities: entities.filter { $0.kind == .scene }) {
                return SmartHomeCommand(action: .activateScene, entity: entity, numericValue: nil)
            }
        }

        // Climate temperature
        let tempRegex = try? NSRegularExpression(pattern: #"(?:поставь|установи|set).{0,20}?(-?\d{1,2})\s*(?:градус|°|c)?"#)
        if let match = tempRegex?.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let range = Range(match.range(at: 1), in: lower),
           let temp = Double(lower[range]),
           (10...32).contains(temp) {
            if let climate = bestMatch(in: lower, entities: entities.filter { $0.kind == .climate })
                ?? entities.first(where: { $0.kind == .climate }) {
                return SmartHomeCommand(action: .setTemperature, entity: climate, numericValue: temp)
            }
        }

        // On / Off
        let isOff = lower.contains("выключи") || lower.contains("погаси") || lower.contains("turn off") || lower.contains("switch off")
        let isOn = !isOff && (lower.contains("включи") || lower.contains("зажги") || lower.contains("turn on") || lower.contains("switch on"))
        guard isOn || isOff else { return nil }

        guard let matched = bestMatch(in: lower, entities: entities) else { return nil }
        return SmartHomeCommand(action: isOn ? .turnOn : .turnOff, entity: matched, numericValue: nil)
    }

    private static func bestMatch(in query: String, entities: [SmartHomeEntity]) -> SmartHomeEntity? {
        var best: (entity: SmartHomeEntity, score: Int)?
        for entity in entities {
            var score = 0
            let terms = [entity.name] + (entity.room.map { [$0] } ?? []) + entity.aliases
            for term in terms {
                let norm = term.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .whitespaces)
                guard !norm.isEmpty else { continue }
                if query.contains(norm) {
                    score += norm.count + 2
                }
            }
            if score > 0, score > (best?.score ?? 0) {
                best = (entity, score)
            }
        }
        return best?.entity
    }
}

final class SmartHomeController {
    typealias Transport = (SmartHomeDispatchPayload) -> Bool

    let config: SmartHomeConfig
    private let transport: Transport

    init(config: SmartHomeConfig, transport: @escaping Transport = { _ in false }) {
        self.config = config
        self.transport = transport
    }

    static func buildPayload(for command: SmartHomeCommand, config: SmartHomeConfig) -> SmartHomeDispatchPayload {
        let base = config.mqttBaseTopic.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let defaultTopic = "\(base)/\(command.entity.id)/set"
        let mqttTopic = command.action == .status ? nil : (command.entity.mqttCommandTopic ?? defaultTopic)

        let mqttPayload: String?
        let haPath: String?
        let haBody: [String: String]?
        let haID = command.entity.homeAssistantEntityID ?? "\(command.entity.kind.rawValue).\(command.entity.id)"

        switch command.action {
        case .turnOn:
            mqttPayload = "ON"
            haPath = "/api/services/\(command.entity.kind.rawValue)/turn_on"
            haBody = ["entity_id": haID]
        case .turnOff:
            mqttPayload = "OFF"
            haPath = "/api/services/\(command.entity.kind.rawValue)/turn_off"
            haBody = ["entity_id": haID]
        case .activateScene:
            mqttPayload = "ACTIVATE"
            haPath = "/api/services/scene/turn_on"
            haBody = ["entity_id": haID]
        case .setTemperature:
            let val = Int((command.numericValue ?? 22).rounded())
            mqttPayload = String(val)
            haPath = "/api/services/climate/set_temperature"
            haBody = ["entity_id": haID, "temperature": String(val)]
        case .status:
            mqttPayload = nil
            haPath = "/api/states"
            haBody = nil
        }

        return SmartHomeDispatchPayload(
            mqttTopic: mqttTopic,
            mqttPayload: mqttPayload,
            haEndpointPath: haPath,
            haJSONBody: haBody
        )
    }

    func execute(_ command: SmartHomeCommand) -> Bool {
        let payload = Self.buildPayload(for: command, config: config)
        return transport(payload)
    }
}
