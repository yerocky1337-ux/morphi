import Foundation

func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: \(message)")
}

let entities: [SmartHomeEntity] = [
    SmartHomeEntity(
        id: "living_light",
        name: "свет",
        room: "гостиной",
        kind: .light,
        mqttCommandTopic: "home/living/light/set",
        homeAssistantEntityID: "light.living_room",
        aliases: ["люстру", "гостиная"]
    ),
    SmartHomeEntity(
        id: "kitchen_socket",
        name: "розетку",
        room: "кухне",
        kind: .switch,
        mqttCommandTopic: "home/kitchen/socket/set",
        homeAssistantEntityID: "switch.kitchen_socket",
        aliases: ["розетка"]
    ),
    SmartHomeEntity(
        id: "evening",
        name: "вечер",
        kind: .scene,
        homeAssistantEntityID: "scene.evening"
    ),
    SmartHomeEntity(
        id: "thermostat",
        name: "климат",
        kind: .climate,
        homeAssistantEntityID: "climate.main"
    )
]

let config = SmartHomeConfig(
    homeAssistantURL: "https://ha.local",
    homeAssistantToken: "tok",
    mqttBaseTopic: "home",
    entities: entities
)

// 1. Voice parsing RU/EN.
let cmdOn = SmartHomeVoiceParser.parse("Включи свет в гостиной", entities: entities)
check(cmdOn?.action == .turnOn && cmdOn?.entity.id == "living_light", "Expected turnOn living_light")

let cmdOff = SmartHomeVoiceParser.parse("Выключи розетку на кухне", entities: entities)
check(cmdOff?.action == .turnOff && cmdOff?.entity.id == "kitchen_socket", "Expected turnOff kitchen_socket")

let cmdScene = SmartHomeVoiceParser.parse("Запусти сцену вечер", entities: entities)
check(cmdScene?.action == .activateScene && cmdScene?.entity.id == "evening", "Expected activateScene evening")

let cmdTemp = SmartHomeVoiceParser.parse("Поставь температуру 23 градуса", entities: entities)
check(cmdTemp?.action == .setTemperature && cmdTemp?.numericValue == 23, "Expected setTemperature 23")

let cmdStatus = SmartHomeVoiceParser.parse("Статус дома", entities: entities)
check(cmdStatus?.action == .status, "Expected status command")

// 2. Payload generation & dispatch.
var captured: [SmartHomeDispatchPayload] = []
let controller = SmartHomeController(config: config) { payload in
    captured.append(payload)
    return true
}
check(controller.execute(cmdOn!), "Dispatch should succeed")
check(captured.last?.mqttTopic == "home/living/light/set", "Unexpected MQTT topic")
check(captured.last?.mqttPayload == "ON", "Unexpected MQTT payload")
check(captured.last?.haEndpointPath == "/api/services/light/turn_on", "Unexpected HA path")
check(captured.last?.haJSONBody?["entity_id"] == "light.living_room", "Unexpected HA entity_id")

print("PASS: SmartHomeBridge tests passed")
