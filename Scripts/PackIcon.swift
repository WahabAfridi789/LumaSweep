import Foundation

func chunk(_ tag: String, _ data: Data) -> Data {
    var size = UInt32(data.count + 8).bigEndian
    return Data(tag.utf8) + Data(bytes: &size, count: 4) + data
}

var icon = Data()
for (tag, pixels) in [("icp4",16),("icp5",32),("icp6",64),("ic07",128),("ic08",256),
                      ("ic09",512),("ic10",1024),("ic11",32),("ic12",64),("ic13",256),("ic14",512)] {
    let data = try Data(contentsOf: URL(fileURLWithPath: ".build/art/\(pixels).png"))
    icon.append(chunk(tag, data))
}
try chunk("icns", icon).write(to: URL(fileURLWithPath: "Resources/Icon.icns"))
