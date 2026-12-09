import Foundation

@main
struct HomeAssistantCatalogTests {
    static func main() throws {
        let data = Data("""
        [
          {"entity_id":"sensor.z_temperature","state":"22","attributes":{"friendly_name":"Hall Temperature","unit_of_measurement":"°C"}},
          {"entity_id":"climate.living","state":"heat","attributes":{"friendly_name":"Thermostat","current_temperature":20,"temperature":22}},
          {"entity_id":"light.desk","state":"on","attributes":{"friendly_name":"Desk Light","temperature":"unsupported"}},
          {"entity_id":"lock.front_door","state":"unavailable","attributes":{}},
          {"entity_id":"cover.garage","state":"closed","attributes":{}},
          {"entity_id":"media_player.stereo","state":"paused","attributes":{}},
          {"entity_id":"person.guest","state":"home","attributes":{}},
          {"entity_id":"light.bad/slash","state":"on","attributes":{}},
          {"entity_id":"light.desk","state":"off","attributes":{}}
        ]
        """.utf8)
        let devices = try HAHomeCatalog.decodeDevices(data)
        precondition(devices.count == 6)
        precondition(devices.first?.id == "light.desk" && devices.first?.canToggle == true)
        precondition(devices.first { $0.id == "lock.front_door" }?.isAvailable == false)
        precondition(devices.first { $0.id == "cover.garage" }?.title == "Garage")
        precondition(devices.first { $0.id == "sensor.z_temperature" }?.displayState == "22 °C")
        precondition(devices.first { $0.id == "climate.living" }?.attributes.temperature == 22)

        let roomData = Data("""
        [{"name":" Office ","entities":["light.desk","person.guest"]},
         {"name":"Garage","entities":["cover.garage","lock.front_door"]},
         {"name":"Living","entities":["climate.living","unknown.missing"]},
         {"name":" ","entities":["media_player.stereo"]}]
        """.utf8)
        let rooms = try HAHomeCatalog.decodeRooms(roomData, devices: devices)
        precondition(rooms["light.desk"] == "Office")
        precondition(rooms["cover.garage"] == "Garage")
        precondition(rooms["climate.living"] == "Living")
        precondition(rooms["person.guest"] == nil)
        precondition(rooms["unknown.missing"] == nil)
        precondition(rooms["media_player.stereo"] == nil)
        precondition(HAHomeCatalog.areaTemplate.contains("area_entities(area)"))
        print("PASS: Home Assistant device discovery filters, sorting, state presentation and room mapping")
    }
}
