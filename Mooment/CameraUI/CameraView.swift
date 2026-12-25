import AVKit
import SwiftUI

struct CameraView: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.isLockedCamera) private var isLockedCamera
    /// 옵션 창에서 고른 항목. `nil`이면 창이 닫혀 있다.
    @State private var openOption: CameraOption?
    /// 다시 열 때 마지막에 쓰던 항목에서 시작한다.
    @State private var lastOption = CameraOption.timer
    @State private var showsCapturedBadge = false

    var body: some View {
        @Bindable var model = model
        GeometryReader { proxy in
            let layout = CameraLayout(
                size: proxy.size, insets: proxy.safeAreaInsets, aspect: model.previewAspect,
                isLandscape: model.isPreviewLandscape, fold: proxy.fold,
                panelHeight: openOption == nil ? nil : OptionTray.height
            )
            ZStack {
                Color.black
                if model.status == .unauthorized {
                    permissionMessage
                        .frame(width: layout.message.width, height: layout.message.height)
                        .position(x: layout.message.midX, y: layout.message.midY)
                } else {
                    viewfinder(layout)
                }
                topRow(width: layout.topRowSpan.upperBound - layout.topRowSpan.lowerBound, isOverPreview: layout.previewTopInset > 0)
                    .position(x: (layout.topRowSpan.lowerBound + layout.topRowSpan.upperBound) / 2, y: layout.topRow)
                if model.status == .running { ZoomPicker().position(layout.zoom) }
                // 화면을 접거나 펴도 누르고 있던 셔터가 끊기지 않게, 배치가 달라져도 같은 버튼을 쓴다.
                shutterButton.scaleEffect(layout.column?.scale ?? 1).position(layout.shutter)
                if !model.isRecording {
                    Group {
                        if let column = layout.column { sideButtons(column) } else { bottomButtons(layout) }
                    }
                    .transition(.opacity)
                }
                optionTray(layout)
                if model.isScreenFlashing { Color.white }
            }
            .frame(width: layout.size.width, height: layout.size.height)
            // 이 뷰 바깥은 터치가 닿지 않는다. 화면 맨 위와 맨 아래의 버튼까지 덮도록 전체 크기에 붙인다.
            // 카메라 권한이 없을 때도 받아 둔다. 버튼으로 연 앱에 이 연결이 없으면 시스템이 앱을 닫는다.
            .modifier(CaptureButtons(
                isEnabled: acceptsHardwareShutter || model.status == .unauthorized, onPress: handleHardwareShutter
            ))
            .ignoresSafeArea()
        }
        .background(.black)
        .background { ScreenBrightness(isBoosted: model.isScreenFlashing) }
        // 화면을 넓게 쓰도록 시계와 홈 막대를 숨긴다.
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .animation(.snappy(duration: 0.25), value: model.isRecording)
        .animation(.snappy, value: model.macro)
        .onChange(of: model.isRecording) { _, isRecording in if isRecording { show(nil) } }
        .onChange(of: model.availableOptions) { _, available in
            if let openOption, !available.contains(openOption) { show(available.first) }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: model.captureCount) { _, _ in model.settings.usesHaptics }
        .task(id: model.captureCount) { await flashCapturedBadge() }
        .onChange(of: model.countdown) { _, seconds in
            // 화면의 큰 숫자를 볼 수 없는 사람에게 찍히는 순간을 알린다.
            if let seconds, seconds <= 3 { AccessibilityNotification.Announcement(seconds.formatted()).post() }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: Task { await model.activate() }
            case .background: model.deactivate()
            // 알림 센터나 앱 전환 화면이 카메라를 가린 채로 찍히지 않게 한다.
            case .inactive: model.cancelPendingShots()
            default: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            model.quota.refresh()
        }
        .fullScreenCover(isPresented: $model.isReviewPresented, onDismiss: { Task { await model.resumePreview() } }) {
            PhotoReviewView().onAppear { model.pausePreview() }
        }
        .alert(item: $model.notice) { notice in alert(for: notice) }
    }

    private func viewfinder(_ layout: CameraLayout) -> some View {
        Viewfinder(controlsInset: layout.previewBottomInset, topInset: layout.previewTopInset, onSwipe: handleSwipe)
            .overlay(alignment: .top) {
                if showsCapturedBadge {
                    CapturedBadge()
                        .padding(.top, max(layout.previewTopInset, 14))
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .frame(width: layout.preview.width, height: layout.preview.height)
            .position(x: layout.preview.midX, y: layout.preview.midY)
            .animation(.snappy, value: model.previewAspect)
    }

    /// 미리보기를 옆으로 밀면 모드가 바뀌고, 위로 밀면 옵션이 열린다.
    private func handleSwipe(_ edge: Edge) {
        switch edge {
        case .leading: selectMode(.photo)
        case .trailing: selectMode(.video)
        case .top: if openOption == nil { toggleOptions() }
        case .bottom: show(nil)
        }
    }

    private func selectMode(_ mode: CaptureMode) {
        show(nil)
        Task { await model.setMode(mode) }
    }

    // MARK: 옵션

    private func show(_ option: CameraOption?) {
        guard option == nil || !model.isRecording else { return }
        withAnimation(.snappy(duration: 0.32)) { openOption = option }
        if let option { lastOption = option }
    }

    private func toggleOptions() {
        guard openOption == nil else { return show(nil) }
        let available = model.availableOptions
        show(available.contains(lastOption) ? lastOption : available.first)
    }

    /// 위쪽 아이콘. 켜고 끄는 항목은 바로 바뀌고, 나머지는 옵션 창이 그 항목으로 열린다.
    private func open(_ option: CameraOption) {
        if option.isToggle {
            withAnimation(.snappy(duration: 0.2)) { model.toggle(option) }
        } else {
            show(openOption == option ? nil : option)
        }
    }

    @ViewBuilder private func optionTray(_ layout: CameraLayout) -> some View {
        Group {
            if let openOption {
                OptionTray(
                    selection: Binding { openOption } set: { show($0) }, cornerRadius: layout.floatingRadius,
                    onOpenSettings: openSettings, onClose: { show(nil) }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: layout.tray.width)
        .padding(.bottom, layout.size.height - layout.tray.maxY)
        .frame(width: layout.size.width, height: layout.size.height, alignment: .bottom)
        .offset(x: layout.tray.midX - layout.size.width / 2)
    }

    private func openSettings() {
        model.cancelPendingShots()
        model.isSettingsPresented = true
    }

    // MARK: 위쪽

    private func topRow(width: CGFloat, isOverPreview: Bool) -> some View {
        // 아이패드에서 창을 좁히면 가운데 아이콘이 오른쪽의 남은 장수와 겹친다. 들어가는 만큼만 보여 준다.
        let icons = model.topOptions.prefix(model.store.isPro ? .max : max(Int((width / 2 - 76) / 22), 3))
        return ZStack {
            if model.isRecording {
                RecordingTime(start: model.recordingStartedAt)
                HStack(spacing: 0) {
                    if model.lens?.hasTorch == true { topIcon(.light) }
                    if !model.isRecordingAudio {
                        Image(systemName: "mic.slash.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .accessibilityLabel("소리 없이 녹화 중")
                    }
                    Spacer()
                    if !model.store.isPro { RecordingLimit(start: model.recordingStartedAt) }
                }
                .padding(.leading, 8).padding(.trailing, 18)
            } else {
                HStack(spacing: 0) {
                    ForEach(icons) { topIcon($0).transition(.scale(scale: 0.6).combined(with: .opacity)) }
                }
                .animation(.snappy, value: icons)
                HStack {
                    Spacer()
                    quotaLabel(isOverPreview: isOverPreview)
                }
                .padding(.trailing, 18)
            }
        }
        .frame(width: width, height: 44)
    }

    private func topIcon(_ option: CameraOption) -> some View {
        Button { open(option) } label: {
            OptionGlyph(option: option, size: 19)
                .foregroundStyle(model.isActive(option) ? Color.brand : .white)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.title)
        .accessibilityValue(model.valueLabel(option))
    }

    @ViewBuilder private func quotaLabel(isOverPreview: Bool) -> some View {
        if !model.store.isPro {
            let remaining = model.quota.remaining
            Button { model.presentPaywall(.quota) } label: {
                Text("\(remaining)장 남음")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
                    .foregroundStyle(remaining > AppConfig.lowQuotaThreshold ? Color.white.opacity(isOverPreview ? 1 : 0.6) : .brand)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .animation(.snappy, value: remaining)
            .accessibilityLabel("오늘 \(remaining)장 남음")
        }
    }

    /// 찍힌 순간을 화면으로 알린다. 소리가 없는 만큼 끌 수 없게 둔다.
    private func flashCapturedBadge() async {
        guard model.captureCount > 0 else { return }
        withAnimation(.snappy(duration: 0.15)) { showsCapturedBadge = true }
        // 연속 촬영에서는 첫 장만 읽는다. 장마다 읽으면 말이 밀린다.
        if model.burstCount ?? 1 <= 1 { AccessibilityNotification.Announcement(String(localized: "촬영됨")).post() }
        try? await Task.sleep(for: .seconds(1))
        if !Task.isCancelled { withAnimation { showsCapturedBadge = false } }
    }

    // MARK: 버튼

    private var shutterButton: some View {
        ShutterButton(
            mode: model.mode,
            isStopping: model.countdown != nil || model.isRecording,
            isEnabled: model.status == .running,
            burstCount: model.burstCount,
            rotation: model.iconRotation,
            onPress: { $0 ? model.holdShutter() : model.endHold() },
            onAccessibilityPress: { model.pressShutter() },
            action: { model.releaseShutter() }
        )
    }

    /// 셔터 양옆과 맨 아래 줄. 옵션 창은 맨 아래 줄 자리에 열린다.
    @ViewBuilder private func bottomButtons(_ layout: CameraLayout) -> some View {
        let padding = CameraLayout.sideInset - CameraLayout.sideButton / 2
        HStack {
            macroButton
            Spacer()
            optionsButton
        }
        .padding(.horizontal, padding)
        .frame(width: layout.rowWidth)
        .position(layout.shutter)
        if openOption == nil {
            HStack(spacing: 9) {
                thumbnail
                ModePicker(mode: model.mode, onSelect: selectMode).frame(maxWidth: .infinity)
                flipButton
            }
            .padding(.horizontal, padding)
            .frame(width: layout.rowWidth)
            .position(x: layout.size.width / 2, y: layout.modeRow)
            .transition(.opacity)
        }
    }

    /// 넓은 화면에서 셔터 위아래로 놓는 한 줄.
    @ViewBuilder private func sideButtons(_ column: CameraLayout.Column) -> some View {
        Group {
            macroButton.scaleEffect(column.scale).position(x: column.x, y: column.macro)
            flipButton.scaleEffect(column.scale).position(x: column.x, y: column.flip)
            optionsButton.scaleEffect(column.scale).position(x: column.x, y: column.options)
            ModePicker(mode: model.mode, isVertical: true, onSelect: selectMode)
                .scaleEffect(column.scale).position(x: column.x, y: column.mode)
            thumbnail.scaleEffect(column.scale).position(x: column.x, y: column.thumbnail)
        }
    }

    @ViewBuilder private var macroButton: some View {
        if model.macro != .unavailable {
            RoundControl(
                symbol: "camera.macro", label: "매크로",
                isOn: model.macro == .on, showsRing: model.macro == .on, rotation: model.iconRotation
            ) { model.toggleMacro() }
                .transition(.scale(scale: 0.7).combined(with: .opacity))
        }
    }

    private var optionsButton: some View {
        let isOpen = openOption != nil
        return RoundControl(symbol: isOpen ? "xmark" : nil, label: isOpen ? "옵션 닫기" : "촬영 옵션", action: toggleOptions)
    }

    private var flipButton: some View {
        RoundControl(symbol: "arrow.triangle.2.circlepath", label: "카메라 전환", rotation: model.iconRotation) {
            Task { await model.flipCamera() }
        }
    }

    private var thumbnail: some View {
        Button { model.isReviewPresented = true } label: {
            ZStack {
                if let item = model.items.first {
                    Image(uiImage: item.thumbnail)
                        .resizable().scaledToFill()
                        .frame(width: CameraLayout.sideButton, height: CameraLayout.sideButton).clipShape(.circle)
                        .rotationEffect(.degrees(model.iconRotation))
                        .id(item.id)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .frame(width: CameraLayout.sideButton, height: CameraLayout.sideButton)
            .contentShape(.circle)
            .animation(.snappy(duration: 0.25), value: model.items.first)
        }
        .buttonStyle(.plain)
        .disabled(model.items.isEmpty)
        .accessibilityLabel("방금 찍은 항목")
        .accessibilityHidden(model.items.isEmpty)
    }

    // MARK: 안내

    private var permissionMessage: some View {
        ContentUnavailableView {
            Label("카메라를 쓸 수 없어요", systemImage: "camera.fill")
        } description: {
            Text("설정에서 카메라 접근을 허용하면 바로 찍을 수 있어요.")
        } actions: {
            Button("설정 열기", action: openAppSettings).buttonStyle(.borderedProminent).foregroundStyle(.black)
        }
    }

    private func alert(for notice: CameraModel.Notice) -> Alert {
        switch notice {
        case .photosDenied:
            settingsAlert("저장하지 못했어요", "설정에서 사진 추가를 허용해 주세요. 이번 촬영은 횟수에서 빠지지 않았어요.")
        case .lockScreenNeedsPhotos:
            settingsAlert("사진 저장을 허용해 주세요", "설정에서 사진 추가를 허용하면 잠금화면에서도 바로 찍을 수 있어요.")
        case .videoLimitReached:
            Alert(
                title: Text("비디오 하나는 \(Int(AppConfig.freeVideoSeconds / 60))분까지예요"),
                message: Text("찍은 비디오는 사진 앱에 저장했어요.")
            )
        case .microphoneDenied:
            settingsAlert("소리를 녹음할 수 없어요", "설정에서 마이크를 허용해 주세요. 소리 없이 녹화할 수는 있어요.")
        case .saveFailed:
            Alert(title: Text("저장하지 못했어요"), message: Text("저장 공간이 충분한지 확인한 뒤 다시 찍어 주세요."))
        case .keptUnsaved:
            Alert(
                title: Text("사진 앱에 저장하지 못했어요"),
                message: isLockedCamera
                    ? Text("저장 공간을 비우고 무먼트 앱을 열면 다시 저장해요.")
                    : Text("저장 공간을 비우고 앱으로 돌아오면 다시 저장해요. 앱을 끄기 전까지는 촬영 화면의 작은 사진을 눌러 공유할 수도 있어요.")
            )
        case .captureFailed:
            Alert(title: Text("사진을 찍지 못했어요"), message: Text("잠시 뒤 다시 찍어 주세요."))
        case .recordingFailed:
            Alert(title: Text("녹화하지 못했어요"), message: Text("저장 공간이 충분한지 확인한 뒤 다시 찍어 주세요."))
        }
    }

    private func settingsAlert(_ title: LocalizedStringKey, _ message: LocalizedStringKey) -> Alert {
        Alert(
            title: Text(title), message: Text(message),
            primaryButton: .default(Text("설정 열기"), action: openAppSettings),
            secondaryButton: .cancel(Text("닫기"))
        )
    }

    private func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    private func handleHardwareShutter(_ phase: AVCaptureEventPhase) {
        switch phase {
        case .began: model.holdShutter(with: .button)
        case .ended: model.releaseShutter(with: .button)
        case .cancelled: model.endHold(with: .button)
        @unknown default: model.endHold(with: .button)
        }
    }

    private var acceptsHardwareShutter: Bool {
        // 알림 센터 등이 화면을 가린 동안에는 찍지 않는다. 녹화를 멈추는 것은 된다.
        (scenePhase == .active || model.isRecording)
            && model.status == .running && !model.isPaywallPresented && !model.isSettingsPresented && !model.isReviewPresented && !model.isShowingAd
            // 녹화를 멈추는 것은 알림창이 떠 있어도 되어야 한다.
            && (model.notice == nil || model.isRecording)
    }
}

private extension GeometryProxy {
    /// 반쯤 접은 화면에서 접히는 선 둘레의 띠. 평평하게 펴져 있으면 `nil`이다.
    var fold: CGRect? {
        guard #available(iOS 27.1, *) else { return nil }
        return reservedRegions(kind: .division).first(where: \.isActive)?.frame
            .offsetBy(dx: safeAreaInsets.leading, dy: safeAreaInsets.top)
    }
}

private struct CapturedBadge: View {
    var body: some View {
        Label("촬영됨", systemImage: "camera.fill")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.brand, in: .capsule)
    }
}

/// 음량 버튼, 카메라 컨트롤, AirPods를 누른 것을 받는다.
struct CaptureButtons: ViewModifier {
    var isEnabled = true
    let onPress: (AVCaptureEventPhase) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // iOS 26부터 시스템이 촬영음을 대신 낼 수 있어서 함께 끈다.
            content.onCameraCaptureEvent(isEnabled: isEnabled, defaultSoundDisabled: true) { onPress($0.phase) }
        } else {
            content.onCameraCaptureEvent(isEnabled: isEnabled) { onPress($0.phase) }
        }
    }
}

/// 전면 플래시 동안 화면을 가장 밝게 했다가 되돌린다.
private struct ScreenBrightness: UIViewRepresentable {
    let isBoosted: Bool

    final class Coordinator { var original: CGFloat? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {
        guard let screen = view.window?.windowScene?.screen else { return }
        if isBoosted, context.coordinator.original == nil {
            context.coordinator.original = screen.brightness
            screen.brightness = 1
        } else if !isBoosted, let original = context.coordinator.original {
            screen.brightness = original
            context.coordinator.original = nil
        }
    }
}
