import SwiftUI

/// 흰 테 안의 원에 소리 없음을 뜻하는 줄이 있는 셔터.
/// 비디오에서는 빨간색이고, 녹화 중에는 네모로 바뀐다.
struct ShutterButton: View {
    let mode: CaptureMode
    /// 타이머가 세는 중이거나 녹화 중이라, 누르면 멈춘다.
    let isStopping: Bool
    let isEnabled: Bool
    /// 연속 촬영으로 찍은 장수.
    var burstCount: Int?
    var rotation: Double = 0
    /// 누르기 시작하면 `true`, 떼거나 벗어나면 `false`.
    var onPress: (Bool) -> Void = { _ in }
    /// VoiceOver로 눌렀을 때. 누르기 시작했다는 신호 없이 바로 온다.
    var onAccessibilityPress: () -> Void = {}
    let action: () -> Void

    var body: some View {
        let side: CGFloat = isStopping ? 30 : 60
        Button(action: action) {
            RoundedRectangle(cornerRadius: isStopping ? 8 : 30)
                .fill(mode == .video ? Color(red: 1, green: 0.23, blue: 0.19) : .brand)
                .frame(width: side, height: side)
                .overlay {
                    Group {
                        if let burstCount {
                            Text(burstCount, format: .number)
                                .font(.system(size: 22, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color(white: 0.08))
                                .contentTransition(.numericText())
                        } else {
                            Capsule()
                                .fill(mode == .video ? .white : Color(white: 0.08))
                                .frame(width: 22, height: 5)
                                .opacity(isStopping ? 0 : 1)
                        }
                    }
                    .rotationEffect(.degrees(rotation))
                }
                .frame(width: 60, height: 60)
        }
        .buttonStyle(ShutterStyle(onPress: onPress))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .animation(.snappy(duration: 0.25), value: isStopping)
        .animation(.easeInOut(duration: 0.2), value: mode)
        .animation(.snappy, value: rotation)
        .accessibilityLabel(label)
        .accessibilityAction(.default, onAccessibilityPress)
    }

    private var label: String {
        switch (mode, isStopping) {
        case (.photo, false): String(localized: "사진 찍기")
        case (.photo, true): String(localized: "타이머 취소")
        case (.video, false): String(localized: "녹화 시작")
        case (.video, true): String(localized: "녹화 중지")
        }
    }

    private struct ShutterStyle: ButtonStyle {
        let onPress: (Bool) -> Void

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.88 : 1)
                .animation(.snappy(duration: 0.15), value: configuration.isPressed)
                .padding(10)
                .background {
                    Circle().fill(Color(white: 0.1).opacity(0.85))
                    Circle().strokeBorder(.white, lineWidth: 4)
                }
                .contentShape(.circle)
                .onChange(of: configuration.isPressed) { _, isPressed in onPress(isPressed) }
        }
    }
}

/// 배율을 한 줄로 묶어 가운데에 둔다. 고른 배율로 동그란 표시가 옮겨 간다.
struct ZoomPicker: View {
    @Environment(CameraModel.self) private var model
    @State private var dragStart: CGFloat?
    private let spacing: CGFloat = 38

    var body: some View {
        if let stops = model.lens?.zoomStops, stops.count > 1 {
            let active = stops.lastIndex { $0 <= model.zoom + 0.05 } ?? 0
            HStack(spacing: 0) {
                ForEach(Array(stops.enumerated()), id: \.element) { index, stop in
                    Button { model.setZoom(stop, animated: true) } label: {
                        Text(index == active ? Self.label(model.zoom) + "×" : Self.label(stop))
                            .font(.system(size: 14, weight: index == active ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(index == active ? Color.brand : .white)
                            .fixedSize()
                            .rotationEffect(.degrees(model.iconRotation))
                            .frame(width: spacing, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    // 화면에는 ".5"로 줄여 적지만 읽어 줄 때는 "0.5"여야 한다.
                    .accessibilityLabel("\(Self.spoken(index == active ? model.zoom : stop)) 배율")
                    .accessibilityAddTraits(index == active ? .isSelected : [])
                }
            }
            .background(alignment: .leading) {
                Circle().fill(.white.opacity(0.1)).frame(width: 34, height: 34)
                    .offset(x: CGFloat(active) * spacing + (spacing - 34) / 2)
            }
            // 밝은 하늘 위에서도 숫자가 읽힐 만큼 어둡게 둔다.
            .background { Capsule().fill(.black.opacity(0.55)).frame(height: 38) }
            .animation(.snappy(duration: 0.25), value: active)
            // 버튼을 누른 채 옆으로 밀면 배율이 부드럽게 바뀐다.
            // 함께 인식하게 두면 손을 뗄 때 버튼도 눌려서 원래 배율로 돌아간다.
            .highPriorityGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        let start = dragStart ?? model.zoom
                        dragStart = start
                        model.setZoom(start * pow(2, -value.translation.width / 80))
                    }
                    .onEnded { _ in dragStart = nil }
            )
        } else if model.zoom > 1.05 {
            // 전면 카메라에는 배율 버튼이 없다. 손가락으로 확대했을 때만 보여 주고, 누르면 1×로 돌아간다.
            Button { model.setZoom(1, animated: true) } label: {
                Text(Self.label(model.zoom) + "×")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.brand)
                    .fixedSize()
                    .rotationEffect(.degrees(model.iconRotation))
                    .frame(width: 48, height: 38)
                    .background(.black.opacity(0.55), in: .capsule)
                    .frame(height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(Self.spoken(model.zoom)) 배율")
            .accessibilityHint("1배율로 돌아가요")
        }
    }

    static func spoken(_ factor: CGFloat) -> String { ((Double(factor) * 10).rounded() / 10).formatted() }

    static func label(_ factor: CGFloat) -> String {
        let rounded = (factor * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        return text.hasPrefix("0") ? String(text.dropFirst()) : text
    }
}

/// 비디오와 사진을 오가는 캡슐. 고른 모드로 표시가 옮겨 간다.
struct ModePicker: View {
    let mode: CaptureMode
    /// 버튼이 옆에 있는 화면에서는 위아래로 놓는다.
    var isVertical = false
    let onSelect: (CaptureMode) -> Void
    private let itemWidth: CGFloat = 56

    var body: some View {
        let modes = CaptureMode.allCases
        let selected = modes.firstIndex(of: mode) ?? 0
        // 보이는 크기는 작아도 누르는 자리는 옆 버튼과 비슷한 높이로 둔다.
        let itemHeight: CGFloat = isVertical ? 44 : CameraLayout.sideButton
        let height: CGFloat = isVertical ? 38 : 30
        let stack = isVertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        stack {
            ForEach(modes, id: \.self) { item in
                Button { onSelect(item) } label: {
                    Text(item.label)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(item == mode ? Color.brand : .white.opacity(0.75))
                        .frame(width: itemWidth, height: itemHeight)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == mode ? .isSelected : [])
            }
        }
        .background(alignment: .topLeading) {
            Capsule().fill(.white.opacity(0.13)).frame(width: itemWidth, height: height)
                .frame(height: itemHeight)
                .offset(x: isVertical ? 0 : CGFloat(selected) * itemWidth, y: isVertical ? CGFloat(selected) * itemHeight : 0)
        }
        .background {
            let count = CGFloat(modes.count)
            Color.clear
                .frame(
                    width: itemWidth * (isVertical ? 1 : count) + 6,
                    height: isVertical ? itemHeight * count : height + 6
                )
                .glass(in: .capsule, interactive: false)
        }
        .animation(.snappy(duration: 0.3), value: mode)
        // 함께 인식하게 두면 손을 뗄 때 처음 짚은 버튼도 눌린다.
        .highPriorityGesture(DragGesture(minimumDistance: 20).onEnded { value in
            // 표시를 끄는 방향에 있는 모드로 옮긴다.
            let distance = isVertical ? value.translation.height : value.translation.width
            let index = selected + (distance > 0 ? 1 : -1)
            if modes.indices.contains(index) { onSelect(modes[index]) }
        })
    }
}

/// 녹화 중임을 알리는 빨간 시간 표시. 끌 수 없다.
struct RecordingTime: View {
    let start: Date?

    var body: some View {
        TimelineView(.periodic(from: start ?? .now, by: 1)) { context in
            let seconds = start.map { max(0, Int(context.date.timeIntervalSince($0))) } ?? 0
            Text(Self.text(seconds))
                .font(.system(size: 17, weight: .medium).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Color(red: 1, green: 0.23, blue: 0.19), in: .rect(cornerRadius: 7))
                .accessibilityLabel("녹화 중 \(seconds)초")
        }
    }

    static func text(_ seconds: Int) -> String {
        String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

/// 녹화할 수 있는 시간. 마지막 10초는 남은 시간을 세어, 갑자기 멈추지 않게 미리 알린다.
struct RecordingLimit: View {
    let start: Date?

    var body: some View {
        TimelineView(.periodic(from: start ?? .now, by: 1)) { context in
            let elapsed = start.map { max(0, Int(context.date.timeIntervalSince($0))) } ?? 0
            let left = max(0, Int(AppConfig.freeVideoSeconds) - elapsed)
            Group {
                if left <= 10 { Text("\(left)초 남음") } else { Text("최대 \(Int(AppConfig.freeVideoSeconds / 60))분") }
            }
            .font(.system(size: 13, weight: .medium).monospacedDigit())
            .foregroundStyle(left <= 10 ? Color.brand : .white)
        }
    }
}
