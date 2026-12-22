import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum PhotoEncoder {
    struct Encoded: Sendable {
        let data: Data
        let type: UTType
        let thumbnail: UIImage
    }

    static func encode(_ frame: StillFrame, as format: PhotoFormat, date: Date = .now) throws -> Encoded {
        let type: UTType = format == .heif ? .heic : .jpeg
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw CameraError.encodingFailed
        }
        CGImageDestinationAddImage(destination, frame.image, properties(for: frame, date: date) as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let thumbnail = thumbnail(from: data as Data, maxPixels: 240)
        else { throw CameraError.encodingFailed }
        return Encoded(data: data as Data, type: type, thumbnail: thumbnail)
    }

    static func thumbnail(from data: Data, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels,
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }

    private static func properties(for frame: StillFrame, date: Date) -> [String: Any] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let timestamp = formatter.string(from: date)
        formatter.dateFormat = "xxx"
        let offset = formatter.string(from: date)

        var exif = frame.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        exif[kCGImagePropertyExifDateTimeOriginal as String] = timestamp
        exif[kCGImagePropertyExifDateTimeDigitized as String] = timestamp
        exif[kCGImagePropertyExifOffsetTimeOriginal as String] = offset

        return [
            kCGImageDestinationLossyCompressionQuality as String: 0.92,
            kCGImagePropertyOrientation as String: frame.orientation.rawValue,
            kCGImagePropertyExifDictionary as String: exif,
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Apple",
                kCGImagePropertyTIFFSoftware as String: "mooment",
                kCGImagePropertyTIFFDateTime as String: timestamp,
                kCGImagePropertyTIFFOrientation as String: frame.orientation.rawValue,
            ],
        ]
    }
}
