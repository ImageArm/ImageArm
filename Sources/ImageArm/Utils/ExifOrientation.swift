import Foundation

enum ExifOrientation {
    /// Bloc Exif (TIFF) qui ne contient que l'orientation.
    static func block(_ orientation: UInt16) -> Data {
        Data([
            0x4D, 0x4D, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x08,              // TIFF gros-boutiste, IFD0 à l'octet 8
            0x00, 0x01, 0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01,  // 1 entrée : 0x0112, SHORT, 1 valeur
            UInt8(orientation >> 8), UInt8(orientation & 0xFF), 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00,
        ])
    }
}
