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

    /// 압축은 끝날 때까지 스레드를 붙잡고, 코덱도 따로 스레드를 쓴다. Swift 동시성 스레드에서 여러 장을 한꺼번에 하면
    /// 코덱이 쓸 스레드가 남지 않아 서로 기다리다 멈출 수 있어서, 전용 큐에서 한 장씩 한다.
    private static let queue = DispatchQueue(label: "com.mooment.app.encoder", qos: .userInitiated)

    /// `stampsDate`면 사진 오른쪽 아래에 날짜를 찍는다.
    static func encodeInBackground(_ frame: StillFrame, as format: PhotoFormat, stampsDate: Bool = false) async throws -> Encoded {
        let date = Date.now
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try encode(frame, as: format, date: date, stampsDate: stampsDate) }) }
        }
    }

    static func encode(_ frame: StillFrame, as format: PhotoFormat, date: Date = .now, stampsDate: Bool = false) throws -> Encoded {
        let type: UTType = format == .heif ? .heic : .jpeg
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw CameraError.encodingFailed
        }
        let stamped = stampsDate ? DateStamp.draw(DateStamp.text(for: date), on: frame.image, orientation: frame.orientation) : nil
        CGImageDestinationAddImage(destination, stamped ?? frame.image, properties(for: frame, date: date) as CFDictionary)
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
