import SwiftUI

/// 셔터 아래에 놓이는 촬영 옵션 창. 아래 줄에서 항목을 고르면 바로 위에서 조절한다.
/// 장면과 셔터를 가리지 않아서, 화면을 보며 바꾸고 그대로 찍을 수 있다.
struct OptionTray: View {
    static let height: CGFloat = 150

    @Environment(CameraModel.self) private var model
    @Binding var selection: CameraOption
    let cornerRadius: CGFloat
    let onOpenSettings: () -> Void
    let onClose: () -> Void
    @State private var readings: CameraReadings?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                pinButton
                control.frame(maxWidth: .infinity)
                automaticButton
            }
            .padding(.horizontal, 16)
            .frame(height: 74).padding(.top, 7)
            OptionRibbon(selection: $selection, onOpenSettings: onOpenSettings).frame(height: 58)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .clipShape(shape)
        .darkGlass(in: shape)
        .contentShape(shape)
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            if value.translation.height > 44, value.translation.height > abs(value.translation.width) * 1.5 { onClose() }
        })
        .accessibilityAction(.escape, onClose)
        .task(id: selection) { await followCamera() }
    }

    /// 자동일 때도 카메라가 지금 쓰는 값을 따라 보여 준다.
    private func followCamera() async {
        guard [.focus, .shutterSpeed, .aperture].contains(selection) else { return }
        while !Task.isCancelled {
            readings = await model.readings()
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    // MARK: 양옆 버튼

    private var pinButton: some View {
        let isPinned = model.pins.contains(selection)
        return roundButton(label: String(localized: "위쪽에 고정")) {
            withAnimation(.snappy) { model.togglePin(selection) }
        } content: {
            Image(systemName: isPinned ? "pin.fill" : "pin")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isPinned ? Color.brand : .white)
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityAddTraits(isPinned ? .isSelected : [])
        .accessibilityHint("화면 위쪽에 이 버튼을 둬요")
    }

    @ViewBuilder private var automaticButton: some View {
        if let auto = automatic {
            roundButton(label: auto.label, action: auto.reset) {
                Text("A").font(.system(size: 17, weight: .medium)).foregroundStyle(auto.isOn ? Color.brand : .white)
            }
            .accessibilityAddTraits(auto.isOn ? .isSelected : [])
        } else {
            // 조절 부분이 늘 가운데에 오도록 자리를 비워 둔다.
            Color.clear.frame(width: 44, height: 44)
        }
    }

    private func roundButton(
        label: String, action: @escaping () -> Void, @ViewBuilder content: () -> some View
    ) -> some View {
        Button(action: action) {
            content()
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.08), in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// 오른쪽 "A" 버튼. 고르기만 하는 항목에는 없다.
    private var automatic: (isOn: Bool, label: String, reset: () -> Void)? {
        let controls = model.controls
        return switch selection {
        case .exposure: (controls.exposureBias == 0, String(localized: "보정 없음"), { model.setControls { $0.exposureBias = 0 } })
        case .focus: (controls.lensPosition == nil, String(localized: "자동"), { model.setControls { $0.lensPosition = nil } })
        case .shutterSpeed: (controls.shutter == nil, String(localized: "자동"), { model.setControls { $0.shutter = nil } })
        case .aperture: (controls.aperture == nil, String(localized: "자동"), { model.setControls { $0.aperture = nil } })
        default: nil
        }
    }

    // MARK: 조절

    @ViewBuilder private var control: some View {
        switch selection {
        case .focus: focus
        case .exposure:
            let stops = ManualControls.exposureStops
            let text = OptionText.exposure(model.controls.exposureBias)
            slider(text, stops.count, at: Self.nearest(model.controls.exposureBias, in: stops)) { index in
                model.setControls { $0.exposureBias = stops[index] }
            }
        case .shutterSpeed:
            let stops = model.lens?.shutterStops ?? []
            let value = model.controls.shutter ?? readings?.shutter
            slider(value.map(OptionText.shutter) ?? " ", stops.count, at: value.map { Self.nearest(log2($0), in: stops.map(log2)) } ?? 0) { index in
                model.setControls { $0.shutter = stops[index] }
            }
        case .aperture:
            let stops = model.lens?.apertureStops ?? []
            let text = (readings?.aperture ?? model.controls.aperture).map(OptionText.aperture) ?? " "
            slider(text, stops.count, at: Self.nearest(model.controls.aperture ?? readings?.aperture ?? 0, in: stops)) { index in
                model.setControls { $0.aperture = stops[index] }
            }
        default: OptionChoices(items: choices)
        }
    }

    private func slider(_ value: String, _ count: Int, at index: Int, onChange: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 6) {
            Text(value)
                .font(.system(size: 16, weight: .medium).monospacedDigit())
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.2), value: value)
                .accessibilityHidden(true)
            DotSlider(label: selection.title, value: value, count: count, index: index, onChange: onChange)
                .frame(height: 30)
                .padding(.horizontal, 12)
        }
    }

    private static let focusSteps = 20

    private var focus: some View {
        let position = model.controls.lensPosition ?? readings?.lensPosition ?? 0.5
        let index = Int((position * Float(Self.focusSteps - 1)).rounded())
        return VStack(spacing: 6) {
            if let lenses = model.lens?.lenses, lenses.count > 1 {
                lensPicker(lenses).zIndex(1)
            }
            HStack(spacing: 11) {
                Image(systemName: "person.fill").font(.system(size: 13)).accessibilityHidden(true)
                DotSlider(
                    label: String(localized: "초점 거리"), value: "\(Int(position * 100))%",
                    count: Self.focusSteps, index: index, isDenseNearStart: true
                ) { index in model.setControls { $0.lensPosition = Float(index) / Float(Self.focusSteps - 1) } }
                Image(systemName: "mountain.2.fill").font(.system(size: 12)).accessibilityHidden(true)
            }
            .foregroundStyle(.white.opacity(0.6))
            .frame(height: 30)
        }
    }

    private func lensPicker(_ lenses: [LensStep]) -> some View {
        HStack(spacing: 2) {
            ForEach(lenses, id: \.self) { step in
                let isSelected = readings?.lens == step.kind
                Button { model.setZoom(step.zoom, animated: true) } label: {
                    Text(step.kind.label)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(isSelected ? 1 : 0.6))
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(.white.opacity(isSelected ? 0.13 : 0), in: .capsule)
                        .contentShape(.rect.inset(by: -6))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .animation(.snappy(duration: 0.2), value: readings?.lens)
    }

    private var choices: [OptionChoices.Item] {
        let settings = model.settings
        return switch selection {
        case .flash: [FlashMode.off, .auto, .on].map { mode in
            .init(id: mode.label, symbol: mode.symbol, isSelected: settings.flash == mode) { settings.flash = mode }
        }
        case .aspect: PhotoAspect.allCases.map { aspect in
            .init(id: aspect.label, isSelected: settings.aspect == aspect) { settings.aspect = aspect }
        }
        case .timer: TimerMode.allCases.map { timer in
            .init(id: timer.label, isSelected: settings.timer == timer) { settings.timer = timer }
        }
        case .format: PhotoFormat.allCases.map { format in
            .init(id: format.label, isSelected: settings.format == format) { settings.format = format }
        }
        case .quality: (model.lens?.videoQualities ?? []).map { quality in
            .init(id: quality.label, isSelected: model.lens?.activeQuality == quality) {
                Task { await model.setVideoQuality(quality) }
            }
        }
        case .whiteBalance: WhiteBalancePreset.allCases.map { preset in
            .init(id: preset.label, symbol: preset.symbol, isSelected: model.whiteBalance == preset) {
                model.setControls { $0.temperature = preset.temperature }
            }
        }
        case .light, .audio, .histogram, .grid, .level, .dateStamp: [false, true].map(OptionText.toggle).map { value in
            let isSelected = model.valueLabel(selection) == value
            return .init(id: value, isSelected: isSelected) { if !isSelected { model.toggle(selection) } }
        }
        case .exposure, .aperture, .focus, .shutterSpeed, .settings: []
        }
    }

    static func nearest<Value: BinaryFloatingPoint>(_ value: Value, in stops: [Value]) -> Int {
        stops.indices.min { abs(stops[$0] - value) < abs(stops[$1] - value) } ?? 0
    }
}

/// 맨 아래에서 옆으로 넘기는 항목 줄. 고른 항목은 바탕이 밝고, 기본값에서 바뀐 항목은 강조색이다.
private struct OptionRibbon: View {
    @Environment(CameraModel.self) private var model
    @Binding var selection: CameraOption
    let onOpenSettings: () -> Void
    @Namespace private var highlight
    private static let inset: CGFloat = 18

    var body: some View {
        GeometryReader { proxy in
            // 화면 크기와 상관없이 마지막 칸이 반쯤 걸치게 해서, 옆으로 더 있다는 것을 보여 준다.
            ribbon(itemWidth: (proxy.size.width - Self.inset) / 5.5)
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func ribbon(itemWidth: CGFloat) -> some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(model.availableOptions) { item($0, width: itemWidth).id($0) }
                }
                .padding(.horizontal, Self.inset)
            }
            .scrollIndicators(.hidden)
            // 양 끝에서 잘리지 않고 흐려지게 한다.
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                }
            }
            .onAppear { scroller.scrollTo(selection, anchor: .center) }
            .onChange(of: selection) { _, next in
                withAnimation(.snappy(duration: 0.3)) { scroller.scrollTo(next, anchor: .center) }
            }
        }
    }

    private func item(_ option: CameraOption, width: CGFloat) -> some View {
        let isSelected = option == selection
        return Button {
            if option == .settings { onOpenSettings() } else { withAnimation(.snappy(duration: 0.25)) { selection = option } }
        } label: {
            VStack(spacing: 4) {
                OptionGlyph(option: option, size: 20).frame(height: 26)
                Text(option.title).font(.system(size: 11, weight: .medium)).fixedSize()
            }
            .foregroundStyle(model.isActive(option) ? Color.brand : .white.opacity(isSelected ? 1 : 0.6))
            .padding(.horizontal, 8)
            .frame(minWidth: width)
            .frame(height: 56)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.white.opacity(0.1))
                        .matchedGeometryEffect(id: "selection", in: highlight)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.title)
        .accessibilityValue(model.valueLabel(option))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 몇 가지 중에서 고르는 항목. 고른 것만 바탕이 있다.
struct OptionChoices: View {
    struct Item: Identifiable {
        let id: String
        var symbol: String?
        let isSelected: Bool
        let select: () -> Void
    }

    let items: [Item]

    var body: some View {
        // 아이콘만으로는 뜻을 알기 어려워서 고른 값의 이름을 위에 적는다.
        let name = items.first { $0.symbol != nil && $0.isSelected }?.id
        VStack(spacing: 0) {
            if let name {
                Text(name).font(.system(size: 13, weight: .medium)).contentTransition(.opacity).accessibilityHidden(true)
            }
            row
        }
        .animation(.snappy(duration: 0.2), value: items.first(where: \.isSelected)?.id)
        .sensoryFeedback(.selection, trigger: items.first(where: \.isSelected)?.id)
    }

    private var row: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                Button(action: item.select) {
                    Group {
                        if let symbol = item.symbol {
                            Image(systemName: symbol).font(.system(size: 20))
                        } else {
                            Text(item.id).font(.system(size: 15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                                .padding(.horizontal, 5)
                        }
                    }
                    .foregroundStyle(item.isSelected ? Color.brand : .white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background { if item.isSelected { Capsule().fill(.white.opacity(0.13)).padding(.horizontal, 2) } }
                    .frame(height: 46)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.id)
                .accessibilityAddTraits(item.isSelected ? .isSelected : [])
            }
        }
        .frame(maxWidth: CGFloat(items.count) * 72)
    }
}

/// 점을 따라 끄는 슬라이더. 고른 점만 크다.
struct DotSlider: View {
    let label: String
    let value: String
    let count: Int
    let index: Int
    /// 초점처럼 왼쪽 끝을 더 섬세하게 고르는 항목은 왼쪽 점이 촘촘하다.
    var isDenseNearStart = false
    let onChange: (Int) -> Void

    var body: some View {
        GeometryReader { proxy in
            let dot: CGFloat = isDenseNearStart ? 4 : 5
            ForEach(0..<count, id: \.self) { step in
                let isSelected = step == index
                Circle()
                    .fill(.white.opacity(isSelected ? 1 : 0.75))
                    .frame(width: isSelected ? 10 : dot, height: isSelected ? 10 : dot)
                    .position(x: Self.offset(of: step, count: count, isDense: isDenseNearStart) * proxy.size.width, y: proxy.size.height / 2)
            }
            .animation(.snappy(duration: 0.12), value: index)
            Color.clear
                .contentShape(.rect.inset(by: -14))
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let next = Self.index(at: drag.location.x / proxy.size.width, count: count, isDense: isDenseNearStart)
                    if next != index { onChange(next) }
                })
        }
        .sensoryFeedback(.selection, trigger: index)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            let next = index + (direction == .increment ? 1 : -1)
            if (0..<count).contains(next) { onChange(next) }
        }
    }

    /// 점의 자리(0...1). 가장 촘촘한 곳에서도 점끼리 붙지 않는다.
    static func offset(of index: Int, count: Int, isDense: Bool) -> CGFloat {
        guard count > 1 else { return 0.5 }
        let fraction = CGFloat(index) / CGFloat(count - 1)
        return isDense ? 0.5 * fraction + 0.5 * fraction * fraction : fraction
    }

    static func index(at position: CGFloat, count: Int, isDense: Bool) -> Int {
        let offsets = (0..<count).map { offset(of: $0, count: count, isDense: isDense) }
        return OptionTray.nearest(position, in: offsets)
    }
}
