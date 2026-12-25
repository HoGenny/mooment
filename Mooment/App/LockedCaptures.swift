#if SELLS_PRO
import LockedCameraCapture
import SwiftUI
import UniformTypeIdentifiers

/// 잠금화면 카메라와 앱을 잇는다. 앱에만 들어간다.
@MainActor
enum LockedCaptures {
    /// 잠금화면에서 바꾼 설정을 이어받고, 다음에 잠금화면에서 열 때 쓸 값을 넘긴다. 이어받은 것이 있으면 `true`.
    static func sync(isPro: @autoclosure () -> Bool, settings: AppSettings) async -> Bool {
        let context = try? await CaptureIntent.appContext
        let hasNewSettings = context?.hasNewSettings == true
        if let context, hasNewSettings { settings.apply(context.settings) }
        try? await CaptureIntent.updateAppContext(.init(isPro: isPro(), settings: settings.snapshot))
        return hasNewSettings
    }

    /// 잠금화면에서 찍었지만 사진 앱에 넣지 못한 것을 이어받는다. 앱이 켜져 있는 동안 새로 넘어오는 것도 받는다.
    static func watch(savingTo library: any PhotoSaving) async {
        for await update in LockedCameraCaptureManager.shared.sessionContentUpdates {
            switch update {
            case .initial(let folders): await collect(folders, into: library)
            case .added(let folder): await collect([folder], into: library)
            case .removed: break
            @unknown default: break
            }
        }
    }

    /// 앱으로 돌아올 때마다 다시 해 본다. 저장 공간이 없어서 못 넣은 것은 새로 알려 오지 않는다.
    static func retry(savingTo library: any PhotoSaving) async {
        await collect(LockedCameraCaptureManager.shared.sessionContentURLs, into: library)
    }

    private static var collecting: Task<Void, Never>?

    /// 같은 폴더를 동시에 저장하면 사진이 두 장씩 생기므로 한 번에 하나씩 한다.
    private static func collect(_ folders: [URL], into library: any PhotoSaving) async {
        let previous = collecting
        let task = Task {
            await previous?.value
            for folder in folders where await save(contentsOf: folder, into: library) {
                try? await LockedCameraCaptureManager.shared.invalidateSessionContent(at: folder)
            }
        }
        collecting = task
        await task.value
    }

    /// 저장한 파일은 지운다. 하나라도 저장하지 못했으면 다음에 다시 하도록 `false`를 돌려준다.
    nonisolated static func save(contentsOf folder: URL, into library: any PhotoSaving) async -> Bool {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?
            .compactMap { $0 as? URL } ?? []
        var isComplete = true
        for file in files {
            guard let type = UTType(filenameExtension: file.pathExtension) else { continue }
            do {
                if type.conforms(to: .movie) {
                    try await library.saveVideo(at: file)
                } else if type.conforms(to: .image) {
                    try await library.save(Data(contentsOf: file), type: type)
                } else {
                    continue
                }
                try? FileManager.default.removeItem(at: file)
            } catch {
                isComplete = false
            }
        }
        return isComplete
    }
}
#endif
