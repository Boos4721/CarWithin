import Foundation

enum NinebotMediaKey: UInt8 {
    case playPause = 1
    case previous = 2
    case next = 3
    case volumeUp = 4
    case volumeDown = 5
}

enum VehicleNavigationPolicy {
    static func permits(_ frame: VehicleBLEFrame, pairing: Bool, authenticated: Bool, wantsNavigation: Bool) -> Bool {
        guard frame.src == 0x3e else { return false }
        switch (frame.dst, frame.command, frame.index) {
        case (0x04, 0x5b, 0):
            return !authenticated && frame.payload.isEmpty
        case (0x04, 0x5c, 0):
            return pairing && !authenticated && frame.payload.count == 32
        case (0x04, 0x5d, 0):
            return !authenticated && (1...64).contains(frame.payload.count)
        case (0x23, 0x71, 0):
            return authenticated && frame.payload == Data([wantsNavigation ? 1 : 0])
        case (0x23, 0x71, 0x30):
            return authenticated && wantsNavigation && frame.payload == Data([1])
        case (0x23, 0x71, 0xff):
            return authenticated && !wantsNavigation && frame.payload.isEmpty
        case (0x04, 0x90, 0):
            return authenticated && wantsNavigation && frame.payload.count == 2
        case (0x04, 0x90, 1):
            return authenticated && wantsNavigation && frame.payload.count == 2
        case (0x04, 0x90, 2):
            return authenticated && wantsNavigation && frame.payload.count <= 220
        default:
            return false
        }
    }

    static func permitsIncomingMediaKey(_ frame: VehicleBLEFrame, authenticated: Bool, wantsNavigation: Bool) -> Bool {
        frame.src == 0x04 && frame.dst == 0x3e && frame.command == 0x90 && frame.index == 0
            && frame.payload.count == 2 && authenticated && wantsNavigation
    }

    static func isNavigationStartAcknowledgement(_ frame: VehicleBLEFrame) -> Bool {
        frame.src == 0x23 && frame.dst == 0x3e && frame.command == 0x71 && frame.index == 0
            && (frame.payload.isEmpty || frame.payload == Data([0]) || frame.payload == Data([1]))
    }
}
