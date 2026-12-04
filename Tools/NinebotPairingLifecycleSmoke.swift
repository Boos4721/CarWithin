import Foundation
import Darwin

private extension NinebotVehicleConnection {
    func fixtureChannel(_ item: CBPeripheral) {
        item.state = .connected
        writeCharacteristic = CBCharacteristic(Self.writeID, properties: .writeWithoutResponse)
        notifyCharacteristic = CBCharacteristic(Self.notifyID, properties: .notify)
        beginPrecommunication()
    }

    func fixturePrecommunication(index: UInt8) {
        handle(VehicleBLEFrame(src: 0x04, dst: 0x3e, command: 0x5b, index: index,
                               payload: Data(repeating: 7, count: 30)))
    }

    static func fixture(saved: Bool = false) -> (NinebotVehicleConnection, NinebotVehicle, CBPeripheral, UserDefaults, String) {
        CBCentralManager.registry = [:]
        NinebotVehicleKeyStore.records = [:]
        NinebotVehicleKeyStore.generatedKeys = 0
        let vehicle = NinebotVehicle(id: UUID(), name: "TEST", protocolVersion: 2, serialLength: 14)
        let item = CBPeripheral(id: vehicle.id)
        CBCentralManager.registry[vehicle.id] = item
        let suite = "CarWithin.PairingSmoke." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        if saved {
            var garage = NinebotVehicleSelection()
            garage.save(vehicle); garage.select(vehicle.id)
            defaults.set(try! JSONEncoder().encode(garage), forKey: "ninebot.vehicle.selection")
            NinebotVehicleKeyStore.records[vehicle.id] = .init(confirmedKey: Data(repeating: 9, count: 32))
        }
        return (NinebotVehicleConnection(defaults: defaults), vehicle, item, defaults, suite)
    }

    @MainActor static func runLifecycleSmoke() {
        do {
            let (client, vehicle, item, defaults, suite) = fixture()
            defer { defaults.removePersistentDomain(forName: suite) }
            client.begin(.pairing, vehicle: vehicle)
            client.prepareCentral()
            client.reconnectVehicle()
            client.fixtureChannel(item)
            client.fixturePrecommunication(index: 0)
            precondition(client.phase == .needsPairing && NinebotVehicleKeyStore.generatedKeys == 0)
            guard let confirmedTarget = client.pairingTarget else {
                fatalError("Expected a pairing target after the instrument reports readiness")
            }
            client.beginPairing(confirmedTarget: confirmedTarget)
            precondition(client.phase == .pairing && NinebotVehicleKeyStore.generatedKeys == 1)
            client.handle(VehicleBLEFrame(src: 0x04, dst: 0x3e, command: 0x5c, index: 0))
            precondition(client.readyForButtonPress)
            client.handle(VehicleBLEFrame(src: 0x04, dst: 0x3e, command: 0x5c, index: 1))
            precondition(client.phase == .authenticating && !client.readyForButtonPress)
            client.handle(VehicleBLEFrame(src: 0x04, dst: 0x3e, command: 0x5d, index: 1))
            precondition(client.phase == .idle && client.garage.selected == vehicle)
            precondition(NinebotVehicleKeyStore.records[vehicle.id]?.confirmedKey != nil)
            print("PASS: pairing requires explicit user action, vehicle readiness and authenticated confirmation")
        }
        do {
            let (client, _, item, defaults, suite) = fixture(saved: true)
            defer { defaults.removePersistentDomain(forName: suite) }
            client.startProjection()
            client.fixtureChannel(item)
            client.fixturePrecommunication(index: 0)
            precondition(client.phase == .failed && NinebotVehicleKeyStore.generatedKeys == 0)
            print("PASS: projection authentication failure never starts SET_PWD automatically")
        }
        do {
            let (client, vehicle, item, defaults, suite) = fixture(saved: true)
            defer { defaults.removePersistentDomain(forName: suite) }
            var received: NinebotMediaKey?
            client.onHandlebarControl = { received = $0 }
            client.startProjection()
            client.fixtureChannel(item)
            client.fixturePrecommunication(index: 1)
            client.handle(VehicleBLEFrame(src: 0x04, dst: 0x3e, command: 0x5d, index: 1))
            client.handle(VehicleBLEFrame(src: 0x23, dst: 0x3e, command: 0x71, index: 0, payload: Data([1])))
            precondition(client.phase == .active)
            client.setHandlebarMediaKeysEnabled(true)
            let writeCount = item.writes.count
            client.handle(VehicleBLEFrame(src: 0x04, dst: 0x3e, command: 0x90, index: 0, payload: Data([3, 0])))
            precondition(received == .next && item.writes.count == writeCount + 1)
            client.setHandlebarMediaKeysEnabled(false)
            client.stopProjection()
            print("PASS: opt-in media session transmits activation, ACKs key events and forwards controls")
        }
    }
}

@main struct NinebotPairingLifecycleSmoke {
    @MainActor static func main() {
        setbuf(stdout, nil)
        NinebotVehicleConnection.runLifecycleSmoke()
    }
}
