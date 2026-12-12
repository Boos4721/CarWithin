import Foundation

/// The companion profile uses the existing five-inch wire format, independently of vehicle model.
public enum InstrumentFirmwareProfile: Int {
    case fiveInchUniversal = 63

    public var width: Int { 848 }
    public var height: Int { 480 }
    public var framesPerSecond: Int { 30 }
    public var defaultAddress: String { "192.168.1.1" }

    /// A network address alone is not evidence of the selected instrument hotspot.
    public func matchesNetwork(selectedSSID: String, currentSSID: String?,
                               localAddress: String?, sampledAddress: String?) -> Bool {
        guard !selectedSSID.isEmpty, selectedSSID == currentSSID,
              let localAddress, localAddress == sampledAddress else { return false }
        return InstrumentWiFiJoinReadiness.isUsableIPAddress(localAddress)
    }
}
