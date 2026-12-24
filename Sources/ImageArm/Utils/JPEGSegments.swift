import Foundation

enum JPEGSegments {
    private static let extraContentSignatures: [(marker: UInt8, signature: Data)] = [
        (0xE2, Data("urn:iso:std:iso:ts:21496".utf8)),                       // carte de gain ISO, invisible d'ImageIO avant macOS 15
        (0xE1, Data("http://ns.adobe.com/hdr-gain-map/1.0/".utf8)),          // carte de gain Ultra HDR (préfixe hdrgm)
        (0xE1, Data("http://ns.google.com/photos/1.0/depthmap/".utf8)),      // profondeur Android
    ] + ["MotionPhoto=\"1\"", "MotionPhoto>1<", "MicroVideo=\"1\"", "MicroVideo>1<"].map {
        (0xE1, Data($0.utf8))                                                // vidéo d'une photo animée Android
    }

    private static let imageIndexSignature = Data("MPF\0".utf8)
    /// Types CIPA DC-007 des aperçus : équivalents VGA, Full HD, 4K, 8K et 16K.
    private static let previewTypes = 0x01_0001...0x01_0005

    /// Vrai si l'en-tête annonce une carte de gain HDR, une profondeur, une vidéo ou une autre image qu'un aperçu.
    static func announcesExtraContent(in data: Data) -> Bool {
        segments(of: data).contains { segment in
            if isImageIndex(segment, in: data) { return !listsOnlyPreviews(segment.payload, in: data) }
            return extraContentSignatures.contains {
                $0.marker == segment.marker && data.range(of: $0.signature, in: segment.payload) != nil
            }
        }
    }

    /// Retire l'index des images : jpegtran le recopie, mais pas les aperçus qu'il annonce.
    static func removingImageIndex(from data: Data) -> Data {
        var result = data
        for segment in segments(of: data).reversed() where isImageIndex(segment, in: data) {
            result.removeSubrange((segment.payload.lowerBound - 4)..<segment.payload.upperBound)
        }
        return result
    }

    private static func isImageIndex(_ segment: (marker: UInt8, payload: Range<Data.Index>), in data: Data) -> Bool {
        segment.marker == 0xE2 && data[segment.payload].starts(with: imageIndexSignature)
    }

    /// Faux dès qu'un doute subsiste : index illisible, type inconnu, image hors du fichier, ou données
    /// qu'aucune image annoncée ne couvre (la vidéo d'une photo animée).
    private static func listsOnlyPreviews(_ payload: Range<Data.Index>, in data: Data) -> Bool {
        let header = payload.lowerBound + imageIndexSignature.count  // les positions de l'index en partent
        guard header + 8 <= payload.upperBound else { return false }
        let isLittleEndian = data[header] == 0x49
        func integer(at offset: Int, size: Int) -> Int? {
            guard header + offset + size <= payload.upperBound else { return nil }
            let bytes = data[(header + offset)..<(header + offset + size)]
            return (isLittleEndian ? Array(bytes.reversed()) : Array(bytes)).reduce(0) { $0 << 8 | Int($1) }
        }

        guard integer(at: 2, size: 2) == 42, let directory = integer(at: 4, size: 4),
              let fieldCount = integer(at: directory, size: 2),
              let entryField = (0..<fieldCount).map({ directory + 2 + 12 * $0 }).first(where: { integer(at: $0, size: 2) == 0xB002 }),
              let length = integer(at: entryField + 4, size: 4), length >= 32, length % 16 == 0,
              let entries = integer(at: entryField + 8, size: 4) else { return false }

        var images: [Range<Data.Index>] = []
        for entry in stride(from: entries, to: entries + length, by: 16) {
            guard let attributes = integer(at: entry, size: 4), let size = integer(at: entry + 4, size: 4),
                  let offset = integer(at: entry + 8, size: 4) else { return false }
            let isMainImage = entry == entries
            guard isMainImage || previewTypes.contains(attributes & 0xFF_FFFF) else { return false }
            let start = isMainImage ? data.startIndex : header + offset
            guard start + size <= data.endIndex else { return false }
            images.append(start..<(start + size))
        }

        var covered = data.startIndex
        for image in images.sorted(by: { $0.lowerBound < $1.lowerBound }) + [data.endIndex..<data.endIndex] {
            if image.lowerBound > covered {
                guard data[covered..<image.lowerBound].allSatisfy({ $0 == 0x00 || $0 == 0xFF }) else { return false }
            }
            covered = max(covered, image.upperBound)
        }
        return true
    }

    /// Ajoute un bloc Exif qui ne contient que l'orientation.
    static func insertingOrientation(_ orientation: UInt16, into data: Data) -> Data? {
        guard data.starts(with: [0xFF, 0xD8]) else { return nil }
        // JFIF impose que son APP0 suive directement le SOI.
        var position = data.startIndex + 2
        if let first = segments(of: data).first, first.marker == 0xE0 { position = first.payload.upperBound }

        let exif = Data("Exif\0\0".utf8) + ExifOrientation.block(orientation)
        let length = exif.count + 2

        var result = data
        result.insert(contentsOf: [0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)] + exif, at: position)
        return result
    }

    /// Segments d'en-tête, jusqu'au début des données compressées.
    private static func segments(of data: Data) -> [(marker: UInt8, payload: Range<Data.Index>)] {
        guard data.starts(with: [0xFF, 0xD8]) else { return [] }
        var result: [(marker: UInt8, payload: Range<Data.Index>)] = []
        var index = data.startIndex + 2
        while index + 4 <= data.endIndex, data[index] == 0xFF {
            let marker = data[index + 1]
            if marker == 0xFF { index += 1; continue }
            guard marker != 0xDA, marker != 0xD9 else { break }
            let end = index + 2 + (Int(data[index + 2]) << 8 | Int(data[index + 3]))
            guard end >= index + 4, end <= data.endIndex else { break }
            result.append((marker, (index + 4)..<end))
            index = end
        }
        return result
    }
}
