import Foundation

enum WebPChunks {
    private static let exifFlag: UInt8 = 0x08
    private static let alphaFlag: UInt8 = 0x10

    /// Ajoute un bloc Exif qui ne contient que l'orientation à un WebP sans Exif, tel que `cwebp` l'écrit.
    static func insertingOrientation(_ orientation: UInt16, into data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 25, bytes[0..<4].elementsEqual("RIFF".utf8), bytes[8..<12].elementsEqual("WEBP".utf8) else { return nil }

        var body = Data(bytes[12...])
        switch String(decoding: bytes[12..<16], as: UTF8.self) {
        case "VP8X":
            guard bytes.count >= 30, bytes[20] & exifFlag == 0 else { return nil }
            body[8] |= exifFlag
        case "VP8L":
            guard bytes[20] == 0x2F else { return nil }
            let header = littleEndian(bytes[21..<25])  // 14 bits largeur - 1, 14 bits hauteur - 1, 1 bit alpha
            let hasAlpha = header >> 28 & 1 == 1
            body = extendedHeader(width: header & 0x3FFF, height: header >> 14 & 0x3FFF, hasAlpha: hasAlpha) + body
        case "VP8 ":
            guard bytes.count >= 30, bytes[23..<26].elementsEqual([0x9D, 0x01, 0x2A]) else { return nil }
            let width = littleEndian(bytes[26..<28]) & 0x3FFF, height = littleEndian(bytes[28..<30]) & 0x3FFF
            guard width > 0, height > 0 else { return nil }
            body = extendedHeader(width: width - 1, height: height - 1, hasAlpha: false) + body
        default:
            return nil
        }
        body += chunk("EXIF", ExifOrientation.block(orientation))
        return Data("RIFF".utf8) + littleEndian(UInt32(body.count + 4), count: 4) + Data("WEBP".utf8) + body
    }

    /// `width` et `height` valent un de moins que les dimensions, comme dans le format.
    private static func extendedHeader(width: UInt32, height: UInt32, hasAlpha: Bool) -> Data {
        chunk("VP8X", Data([exifFlag | (hasAlpha ? alphaFlag : 0), 0, 0, 0]) + littleEndian(width, count: 3) + littleEndian(height, count: 3))
    }

    private static func chunk(_ type: String, _ payload: Data) -> Data {
        Data(type.utf8) + littleEndian(UInt32(payload.count), count: 4) + payload + Data(count: payload.count % 2)
    }

    private static func littleEndian(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        bytes.reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func littleEndian(_ value: UInt32, count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt32($0))) })
    }
}
