import Foundation

enum PNGChunks {
    private static let metadataTypes: Set<Data> = Set(["tEXt", "zTXt", "iTXt", "eXIf"].map { Data($0.utf8) })

    /// Remplace les textes et l'Exif de `data` par ceux de `original`.
    /// pngquant ne recopie ni l'Exif, ni les textes placés après l'image.
    static func copyingMetadata(from original: Data, to data: Data) -> Data? {
        guard let source = chunks(of: original), let target = chunks(of: data), let header = target.first else { return nil }
        let metadata = source.filter { metadataTypes.contains($0.type) }
        let kept = target.dropFirst().filter { !metadataTypes.contains($0.type) }

        var result = Data(data[..<header.range.upperBound])
        for chunk in metadata { result += original[chunk.range] }
        for chunk in kept { result += data[chunk.range] }
        return result
    }

    /// Pose, juste après l'en-tête, un Exif qui ne contient que l'orientation : ImageIO ne le lit pas après l'image.
    static func insertingOrientation(_ orientation: UInt16, into data: Data) -> Data? {
        guard let chunks = chunks(of: data), let header = chunks.first else { return nil }
        let body = Data("eXIf".utf8) + ExifOrientation.block(orientation)
        var result = Data(data[..<header.range.upperBound])
        result += bigEndian(UInt32(body.count - 4)) + body + bigEndian(crc32(body))
        for chunk in chunks.dropFirst() where chunk.type != Data("eXIf".utf8) { result += data[chunk.range] }
        return result
    }

    private static func bigEndian(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }

    private static func crc32(_ data: Data) -> UInt32 {
        ~data.reduce(0xFFFF_FFFF as UInt32) { crc, byte in
            (0..<8).reduce(crc ^ UInt32(byte)) { value, _ in value & 1 == 1 ? value >> 1 ^ 0xEDB8_8320 : value >> 1 }
        }
    }

    private static func chunks(of data: Data) -> [(type: Data, range: Range<Data.Index>)]? {
        guard data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { return nil }
        var result: [(type: Data, range: Range<Data.Index>)] = []
        var index = data.startIndex + 8
        while index + 12 <= data.endIndex {
            let length = data[index..<index + 4].reduce(0) { $0 << 8 | Int($1) }
            let end = index + 12 + length
            guard end <= data.endIndex else { return nil }
            result.append((Data(data[index + 4..<index + 8]), index..<end))
            index = end
        }
        return result
    }
}
