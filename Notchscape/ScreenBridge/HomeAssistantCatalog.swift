import Foundation

struct HAEntity: Decodable, Identifiable, Sendable, Equatable {
    let entity_id: String
    let state: String
    let attributes: Attributes

    struct Attributes: Decodable, Sendable, Equatable {
        let friendly_name: String?
        let temperature: Double?
        let current_temperature: Double?
        let min_temp: Double?
        let max_temp: Double?
        let target_temp_step: Double?
        let unit_of_measurement: String?

        enum CodingKeys: String, CodingKey {
            case friendly_name, temperature, current_temperature, min_temp, max_temp
            case target_temp_step, unit_of_measurement
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            friendly_name = try? values.decode(String.self, forKey: .friendly_name)
            temperature = try? values.decode(Double.self, forKey: .temperature)
            current_temperature = try? values.decode(Double.self, forKey: .current_temperature)
            min_temp = try? values.decode(Double.self, forKey: .min_temp)
            max_temp = try? values.decode(Double.self, forKey: .max_temp)
            target_temp_step = try? values.decode(Double.self, forKey: .target_temp_step)
            unit_of_measurement = try? values.decode(String.self, forKey: .unit_of_measurement)
        }
    }

    var id: String { entity_id }
    var domain: String { String(entity_id.split(separator: ".").first ?? "") }
    var title: String {
        attributes.friendly_name.flatMap(HAHomeCatalog.displayName)
            ?? String(entity_id.split(separator: ".").last ?? "").replacingOccurrences(of: "_", with: " ").capitalized
    }
    var isAvailable: Bool { state != "unavailable" && state != "unknown" }
    var canToggle: Bool {
        ["light", "switch", "input_boolean", "fan"].contains(domain) && ["on", "off"].contains(state)
    }
    var icon: String {
        switch domain {
        case "light": "lightbulb"
        case "switch", "input_boolean": "power"
        case "scene": "sparkles"
        case "climate": "thermometer"
        case "fan": "fan"
        case "cover": "blinds.horizontal.closed"
        case "lock": state == "locked" ? "lock" : "lock.open"
        case "media_player": "speaker.wave.2"
        case "camera": "video"
        case "alarm_control_panel": "shield"
        case "weather": "cloud.sun"
        default: "sensor"
        }
    }
    var displayState: String {
        if !isAvailable { return state.capitalized }
        if domain == "climate", let temperature = attributes.current_temperature {
            return String(format: "%.1f° · %@", temperature, state.capitalized)
        }
        if let unit = attributes.unit_of_measurement.flatMap(HAHomeCatalog.displayName) {
            return state + " " + unit
        }
        return state.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

enum HAHomeCatalog {
    private static let domains: Set<String> = [
        "light", "switch", "scene", "climate", "sensor", "binary_sensor", "input_boolean", "fan",
        "cover", "lock", "media_player", "weather", "camera", "alarm_control_panel"
    ]

    // A fixed Home Assistant template obtains native room assignments without
    // accepting arbitrary templates or interpolating device/user input.
    static let areaTemplate = """
    {%- set result = namespace(rooms=[]) -%}
    {%- for area in areas() -%}
      {%- set result.rooms = result.rooms + [dict(name=area_name(area), entities=area_entities(area))] -%}
    {%- endfor -%}
    {{- result.rooms | to_json -}}
    """

    private struct Room: Decodable {
        let name: String
        let entities: [String]
    }

    static func decodeDevices(_ data: Data) throws -> [HAEntity] {
        let entries = try JSONDecoder().decode([HAEntity].self, from: data)
        var seen = Set<String>()
        return entries.filter { validEntity($0.id) && seen.insert($0.id).inserted }.sorted {
            let ordering = $0.title.localizedStandardCompare($1.title)
            return ordering == .orderedSame ? $0.id < $1.id : ordering == .orderedAscending
        }
    }

    static func decodeRooms(_ data: Data, devices: [HAEntity]) throws -> [String: String] {
        let rooms = try JSONDecoder().decode([Room].self, from: data)
        let supported = Set(devices.map(\.id))
        var result: [String: String] = [:]
        for room in rooms {
            guard let name = displayName(room.name) else { continue }
            for id in room.entities where supported.contains(id) && result[id] == nil {
                result[id] = name
            }
        }
        return result
    }

    static func displayName(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 100,
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return trimmed
    }

    static func validEntity(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, domains.contains(String(parts[0])),
              !parts[1].isEmpty, value.utf8.count <= 120 else { return false }
        return parts[1].utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
    }
}
