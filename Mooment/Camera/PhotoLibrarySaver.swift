import Photos
import UniformTypeIdentifiers

enum SaveError: Error { case denied }

protocol PhotoSaving: Sendable {
    func save(_ data: Data, type: UTType) async throws
    func saveVideo(at url: URL) async throws
}

/// 사진 앱에 추가하는 권한만 쓴다. 기존 사진은 읽지 않는다.
struct PhotoLibrarySaver: PhotoSaving {
    func save(_ data: Data, type: UTType) async throws {
        try await authorize()
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = type.identifier
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: options)
        }
    }

    func saveVideo(at url: URL) async throws {
        try await authorize()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
    }

    private func authorize() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw SaveError.denied }
    }
}
