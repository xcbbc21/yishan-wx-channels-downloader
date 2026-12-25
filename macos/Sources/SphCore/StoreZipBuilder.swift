import Foundation

/// 零依赖 STORE 模式 ZIP 打包器（UTF-8 文件名标志 0x0800）
public enum StoreZipBuilder {
    public struct Entry: Sendable {
        public let name: String
        public let data: Data

        public init(name: String, data: Data) {
            self.name = name
            self.data = data
        }
    }

    private static let crcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = 0xEDB88320 ^ (c >> 1)
                } else {
                    c >>= 1
                }
            }
            table[i] = c
        }
        return table
    }()

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    public static func buildZip(entries: [Entry], date: Date = Date()) -> Data {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, comps.year ?? 2026)
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        let second = comps.second ?? 0

        let dosTime = UInt16(((hour & 0x1F) << 11) | ((minute & 0x3F) << 5) | ((second / 2) & 0x1F))
        let dosDate = UInt16((((year - 1980) & 0x7F) << 9) | ((month & 0x0F) << 5) | (day & 0x1F))
        let utf8Flag: UInt16 = 0x0800

        var localData = Data()
        var centralData = Data()

        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let nameLen = UInt16(nameBytes.count)
            let offset = UInt32(localData.count)

            // Local file header (30 bytes)
            localData.appendLE(UInt32(0x04034B50))
            localData.appendLE(UInt16(20))
            localData.appendLE(utf8Flag)
            localData.appendLE(UInt16(0)) // method = STORE
            localData.appendLE(dosTime)
            localData.appendLE(dosDate)
            localData.appendLE(crc)
            localData.appendLE(size)
            localData.appendLE(size)
            localData.appendLE(nameLen)
            localData.appendLE(UInt16(0))
            localData.append(nameBytes)
            localData.append(entry.data)

            // Central directory header (46 bytes)
            centralData.appendLE(UInt32(0x02014B50))
            centralData.appendLE(UInt16(20))
            centralData.appendLE(UInt16(20))
            centralData.appendLE(utf8Flag)
            centralData.appendLE(UInt16(0))
            centralData.appendLE(dosTime)
            centralData.appendLE(dosDate)
            centralData.appendLE(crc)
            centralData.appendLE(size)
            centralData.appendLE(size)
            centralData.appendLE(nameLen)
            centralData.appendLE(UInt16(0))
            centralData.appendLE(UInt16(0))
            centralData.appendLE(UInt16(0))
            centralData.appendLE(UInt16(0))
            centralData.appendLE(UInt32(0))
            centralData.appendLE(offset)
            centralData.append(nameBytes)
        }

        let centralOffset = UInt32(localData.count)
        let centralSize = UInt32(centralData.count)
        let count = UInt16(entries.count)

        var output = Data()
        output.reserveCapacity(localData.count + centralData.count + 22)
        output.append(localData)
        output.append(centralData)

        // End of central directory record (22 bytes)
        output.appendLE(UInt32(0x06054B50))
        output.appendLE(UInt16(0))
        output.appendLE(UInt16(0))
        output.appendLE(count)
        output.appendLE(count)
        output.appendLE(centralSize)
        output.appendLE(centralOffset)
        output.appendLE(UInt16(0))

        return output
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
