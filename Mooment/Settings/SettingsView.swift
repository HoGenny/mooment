import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Store.self) private var store
    @Environment(CameraModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var message: LocalizedStringKey?
    @State private var showsPro = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    if store.isPro {
                        Label("무먼트 Pro를 쓰고 있어요", systemImage: "checkmark.seal.fill")
                    } else {
                        LabeledContent("오늘 남은 촬영", value: String(localized: "\(model.quota.remaining)장"))
                        if AppConfig.sellsPro {
                            Button { showsPro = true } label: {
                                LabeledContent("무먼트 Pro", value: store.product?.displayPrice ?? "")
                            }
                            Button("구입 복원") { Task { await restore() } }
                        }
                    }
                } footer: {
                    // 그사이 Pro가 됐으면 복원하지 못했다는 안내를 거둔다.
                    if let message, !store.isPro { Text(message) }
                }
                .disabled(store.isWorking)

                Section { NavigationLink("잠금화면에서 열기") { LockScreenGuide() } }

                Section {
                    Picker("사진 포맷", selection: $settings.format) {
                        Text("고효율성 (HEIF)").tag(PhotoFormat.heif)
                        Text("높은 호환성 (JPEG)").tag(PhotoFormat.jpeg)
                    }
                    Toggle("전면 카메라 좌우 반전", isOn: $settings.mirrorsFrontCamera)
                    Toggle("격자", isOn: $settings.showsGrid)
                    // 아이패드에는 진동 장치가 없다.
                    if UIDevice.current.userInterfaceIdiom == .phone {
                        Toggle("촬영할 때 진동", isOn: $settings.usesHaptics)
                    }
                } header: {
                    Text("촬영")
                } footer: {
                    Text("좌우 반전을 켜면 셀카가 화면에 보이는 그대로 저장돼요. JPEG를 고르면 비디오도 호환성이 높은 H.264로 저장돼요.")
                }

                Section("비디오") {
                    Picker("화질", selection: $settings.videoQuality) {
                        ForEach(model.lens?.videoQualities ?? VideoQuality.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }

                Section {
                    Link("개인정보 처리방침", destination: AppConfig.privacyURL)
                    if let url = AppConfig.sellerInfoURL { Link("판매자 표기", destination: url) }
                    Link("문의하기", destination: AppConfig.supportURL)
                    LabeledContent("버전", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                } footer: {
                    Text("다른 사람을 동의 없이 촬영하거나 녹음하면 처벌받을 수 있어요.")
                }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .task { await store.loadProduct() }
            .sheet(isPresented: $showsPro) { PaywallView(reason: .overview) }
        }
    }

    private func restore() async {
        message = switch await store.restore() {
        case .restored, .cancelled: nil
        case .nothingFound: "복원할 구입 내역이 없어요."
        case .failed: "구입 내역을 확인하지 못했어요. 네트워크를 확인하고 다시 시도해 주세요."
        }
    }
}
