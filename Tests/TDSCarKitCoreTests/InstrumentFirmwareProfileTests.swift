import XCTest
@testable import TDSCarKitCore

final class InstrumentFirmwareProfileTests: XCTestCase {
    func testCompanionKeepsIndependentPersistedIDAndExistingFiveInchWireFormat() {
        let profile = InstrumentFirmwareProfile.fiveInchUniversal
        XCTAssertEqual(profile.rawValue, 63)
        XCTAssertEqual(InstrumentFirmwareProfile(rawValue: 63), profile)
        XCTAssertNil(InstrumentFirmwareProfile(rawValue: 4))
        XCTAssertEqual(profile.width, 848)
        XCTAssertEqual(profile.height, 480)
        XCTAssertEqual(profile.framesPerSecond, 30)
        XCTAssertEqual(profile.defaultAddress, "192.168.1.1")
    }

    func testMatchingSSIDAndSampledAddressAreRequired() {
        let profile = InstrumentFirmwareProfile.fiveInchUniversal
        XCTAssertTrue(profile.matchesNetwork(selectedSSID: "仪表", currentSSID: "仪表",
            localAddress: "192.168.1.2", sampledAddress: "192.168.1.2"))
        for (selected, current, local, sample) in [
            ("", "仪表", "192.168.1.2", "192.168.1.2"),
            ("仪表", "Home", "192.168.1.2", "192.168.1.2"),
            ("仪表", nil, "192.168.1.2", "192.168.1.2"),
            ("仪表", "仪表", nil, nil),
            ("仪表", "仪表", "192.168.1.3", "192.168.1.2"),
            ("仪表", "仪表", "169.254.1.4", "169.254.1.4"),
            ("仪表", "仪表", "256.0.0.1", "256.0.0.1")
        ] as [(String, String?, String?, String?)] {
            XCTAssertFalse(profile.matchesNetwork(selectedSSID: selected, currentSSID: current,
                localAddress: local, sampledAddress: sample))
        }
    }
}
