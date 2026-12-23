import Photos
import UniformTypeIdentifiers

enum SaveError: Error { case denied }

enum LibraryAccess: Sendable {
    case granted
    /// 권한 창을 띄워서 방금 허용받았다.
    case justGranted
    case denied
}

protocol PhotoSaving: Sendable {
    /// 사진 앱에 추가할 수 있는지. 아직 정하지 않았으면 물어본다.
    func requestAccess() async -> LibraryAccess
    func save(_ data: Data, type: UTType) async throws
    func saveVideo(at url: URL) async throws
}

/// 사진 앱에 추가하는 권한만 쓴다. 기존 사진은 읽지 않는다.
struct PhotoLibrarySaver: PhotoSaving {
    func requestAccess() async -> LibraryAccess {
        let before = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let status = before == .notDetermined ? await PHPhotoLibrary.requestAuthorization(for: .addOnly) : before
        guard status == .authorized || status == .limited else { return .denied }
        return before == .notDetermined ? .justGranted : .granted
    }

    func save(_ data: Data, type: UTType) async throws {
        guard await requestAccess() != .denied else { throw SaveError.denied }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = type.identifier
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: options)
        }
    }

    func saveVideo(at url: URL) async throws {
        guard await requestAccess() != .denied else { throw SaveError.denied }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
    }
}
