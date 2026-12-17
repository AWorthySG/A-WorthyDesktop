// Only read device metadata from Apple's devicectl. Never fall back to the first phone.
import Foundation
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
struct Report: Decodable {
    struct Result: Decodable { var devices: [Device] }
    struct Device: Decodable {
        struct Hardware: Decodable { var marketingName: String?; var udid: String?; var reality: String? }
        struct Connection: Decodable { var pairingState: String?; var tunnelState: String?; var transportType: String? }
        struct Properties: Decodable { var developerModeStatus: String? }
        var hardwareProperties: Hardware?
        var connectionProperties: Connection?
        var deviceProperties: Properties?
    }
    var result: Result
}
guard CommandLine.arguments.count == 2,
      let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])),
      let report = try? JSONDecoder().decode(Report.self, from: data)
else { fail("Couldn’t read the Xcode device list.") }
let air = report.result.devices.filter { item in
    guard let details = item.connectionProperties else { return false }
    return item.hardwareProperties?.reality == "physical" &&
        item.hardwareProperties?.marketingName == "iPhone Air" &&
        details.pairingState?.lowercased() == "paired" &&
        (details.tunnelState?.lowercased() == "connected" || details.transportType?.lowercased() == "wired")
}
guard air.count == 1, let device = air.first, let id = device.hardwareProperties?.udid,
      !id.isEmpty, id.allSatisfy({ $0.isHexDigit || $0 == "-" }) else {
    fail("Connect and unlock one paired iPhone Air. Check the device in Xcode before continuing.")
}
switch device.deviceProperties?.developerModeStatus?.lowercased() {
case "enabled": break
case "disabled":
    fail("The iPhone Air reports that Developer Mode is off. Follow the instructions in Xcode.")
default:
    fail("Unlock the iPhone Air and wait for Xcode to verify Developer Mode.")
}
print(id)
