import Foundation

/// The chip's energy counters from macOS 27 on. "Energy Model" still lists the CPU there, but it stays 0; the counters
/// that count belong to the driver that controls the clocks, which does not list them. Their numbers are from macmon
/// (Monitor-NOTICE.txt), made for macOS 27.2.
enum ChipEnergy {
    static let names = ["CPU", "Graphics", "Neural Engine", "Memory", "Memory Controller"]
    private static let places: [UInt64] = [16, 25, 24, 26, 27]
    private static let macOS = 27
    private static let nanojoules: Int64 = 3 << 56 | 118 << 32
    /// One plain number, of the kind "power".
    private static let kind: Int64 = 1 | 2 << 16 | 1 << 32

    /// The CPU's counter by group of cores, the efficiency cores first. Found on an M4 Max in macOS's own table, next to
    /// the CPU's: the groups add up to it, and only the others follow a heavy load. Not known for other chips.
    static let coreGroups = "Core Groups"
    private static let coreGroupsPlace: UInt64 = 17
    private static let coreGroupsKeys: [String: UInt64] = ["AppleT6041CLPC": 0xac83_8c7b]
    /// Up to four numbers, of the kind "power".
    private static let listKind: Int64 = 4 | 2 << 16 | 1 << 32

    /// By driver, in the order of `names`.
    private static let keys: [String: [UInt64]] = [
        "AppleT6000CLPCv3": [0x4747_9059, 0x4519_bf1e, 0x9aaa_17f8, 0xd6ca_0cfb, 0x05ca_c729],
        "AppleT6002CLPC": [0xb501_816b, 0x9e2c_3e8b, 0x14d5_a574, 0x7670_4b08, 0x2d7b_7fb2],
        "AppleT6020CLPC": [0xe301_cd75, 0x8f34_cc7a, 0x7415_fb0f, 0x2624_4bb6, 0x5f31_a20f],
        "AppleT6022CLPC": [0x76f5_fd21, 0x9062_4499, 0x3c09_7307, 0xe8f2_ddf9, 0xfa86_5a91],
        "AppleT6030CLPC": [0xbe03_a01a, 0x472d_6c9c, 0xb899_0c38, 0x2380_9c0f, 0xb594_4c6a],
        "AppleT6031CLPC": [0xd81e_0084, 0x1085_f98b, 0x313a_3be1, 0x65ff_699d, 0x10cb_1f6a],
        "AppleT6032CLPC": [0xf4a2_1308, 0x85e8_0513, 0x63dc_8e25, 0x63dc_aae5, 0x8cc1_3c13],
        "AppleT6041CLPC": [0x263c_f1f0, 0x22e4_cf59, 0x7849_fb5c, 0xfe93_2624, 0x8fc8_575c],
        "AppleT6050CLPC": [0xd3ab_60bb, 0x27cd_4ce5, 0x8c0f_1c59, 0xf3c8_1737, 0x3d89_affa],
        "AppleT6050dCLPC": [0x18b3_010e, 0xedec_a11a, 0x188b_d883, 0xa331_96f9, 0x0b3c_717e],
        "AppleT8103CLPCv3": [0x2cdd_31f2, 0x21be_cf42, 0x0667_fb81, 0xc0c2_0839, 0x31d3_e1e7],
        "AppleT8112CLPC": [0xb543_5137, 0x638d_9d52, 0xea08_9c36, 0x8b6e_0faa, 0x9a6e_145a],
        "AppleT8122CLPC": [0x54b5_1c99, 0xce2d_d9dc, 0x960a_fe2f, 0x0b96_41d3, 0x0d80_2b66],
        "AppleT8132CLPC": [0x4a85_4d94, 0x3b3e_3b79, 0x1ff4_a9ec, 0x9a44_d225, 0xe340_48d2],
        "AppleT8140CLPC": [0x9bf5_4436, 0xef70_589c, 0x569d_941b, 0x035f_5005, 0x5344_2391],
        "AppleT8142CLPC": [0x4370_8744, 0x6a01_0933, 0xbc5e_fdf0, 0xe136_33aa, 0x2b8d_7fec],
        "AppleT8152CLPC": [0x485d_4bfc, 0x1178_4654, 0x9380_c6bb, 0xe17c_13bf, 0x4e80_dc41],
    ]

    /// Empty on another macOS, and for a chip that is not in the list.
    static func channels() -> [NSMutableDictionary] {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == macOS else { return [] }
        return Registry.services("AppleCLPC") { entry -> [NSMutableDictionary]? in
            var driver: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &driver) == KERN_SUCCESS,
                  let bundle = (Registry.property("CFBundleIdentifier", of: entry) as? String)?
                      .replacingOccurrences(of: "com.apple.driver.", with: ""),
                  let keys = keys[bundle] else { return nil }
            let single = zip(names, zip(places, keys)).map { name, id in
                channel(name, id: id.0 << 32 | id.1, kind: kind, driver: driver)
            }
            guard let groups = coreGroupsKeys[bundle] else { return single }
            return single + [channel(coreGroups, id: coreGroupsPlace << 32 | groups, kind: listKind, driver: driver)]
        }.flatMap { $0 }
    }

    private static func channel(_ name: String, id: UInt64, kind: Int64, driver: UInt64) -> NSMutableDictionary {
        ["DriverID": NSNumber(value: driver), "DriverName": "AppleCLPC",
         "IOReportGroupName": "CLPC", "IOReportSubGroupName": "Energy Counters",
         "IOReportChannelInfo": ["IOReportChannelUnit": NSNumber(value: nanojoules)],
         "LegendChannel": [NSNumber(value: Int64(bitPattern: id)), NSNumber(value: kind), name] as [Any]]
    }
}
