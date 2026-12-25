import SwiftUI

/// 오늘 찍을 수 있는 장수를 알리고 광고를 고르는 창. 구입 기능을 켜면 Pro도 여기서 판다.
struct PaywallView: View {
    @Environment(CameraModel.self) private var model
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let reason: CameraModel.PaywallReason
    @State private var message: LocalizedStringKey?
    @State private var contentHeight: CGFloat = 600
    @ScaledMetric private var symbolWidth: CGFloat = 26

    var body: some View {
        // 창 높이를 내용에 맞춘다. 글자를 크게 써서 화면보다 길어지면 넘겨 볼 수 있다.
        ScrollView {
            content
                .padding(.horizontal, 20)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(contentHeight)])
        // 아이패드에서는 가운데 뜨는 창이다. 여기서도 내용만큼만 커진다.
        .presentationSizing(.form.fitted(horizontal: false, vertical: true))
        .presentationDragIndicator(.visible)
        // 카메라 화면이 비치면 작은 글씨가 잘 보이지 않는다.
        .presentationBackground(Color(.secondarySystemBackground))
        .interactiveDismissDisabled(model.isShowingAd)
        .task { await store.loadProduct() }
        // 기다리던 결제가 승인되면 닫는다. 광고가 떠 있을 때 닫으면 광고가 끝난 것을 알 수 없다.
        .onChange(of: store.isPro) { _, isPro in if isPro, !model.isShowingAd { dismiss() } }
    }

    private var content: some View {
        VStack(spacing: 0) {
            Image(systemName: "camera.fill")
                .font(.system(size: 30))
                .foregroundStyle(Color.brand)
                .padding(.top, 36)
            Text(title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .contentTransition(.numericText())
                .padding(.top, 14)
            Text(subtitle)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.top, 6)

            if AppConfig.sellsPro { features.padding(.vertical, 24) } else { Spacer().frame(height: 28) }

            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Color.brand)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 12)
            }

            VStack(spacing: 10) {
                if AppConfig.sellsPro { buyButton }
                // 광고는 장수만 늘려 준다. 다른 까닭으로 열렸을 때 보여 주면 오해한다.
                if reason == .quota { adButton }
            }
            .buttonStyle(.plain)
            .disabled(store.isWorking || model.isShowingAd)

            if AppConfig.sellsPro { footer } else { Spacer().frame(height: 8) }
        }
    }

    private var footer: some View {
        HStack(spacing: 20) {
            Button { Task { await restore() } } label: { footerLabel("구입 복원") }
                .disabled(store.isWorking || model.isShowingAd)
            // 살지 정하기 전에 판매자를 확인할 수 있어야 한다.
            if let url = AppConfig.sellerInfoURL { Link(destination: url) { footerLabel("판매자 표기") } }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.vertical, 2)
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(ProFeature.allCases) { feature in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Image(systemName: feature.symbol)
                        .foregroundStyle(Color.brand)
                        .frame(width: symbolWidth)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feature.title).font(.subheadline.weight(.semibold))
                        Text(feature.detail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    /// 글자는 작아도 누르는 자리는 넉넉하게 둔다.
    private func footerLabel(_ title: LocalizedStringKey) -> some View {
        Text(title).frame(minHeight: 44).contentShape(.rect)
    }

    private var buyButton: some View {
        Button { Task { await buy() } } label: {
            VStack(spacing: 2) {
                Text(buyTitle)
                    .font(.headline)
                Text("한 번만 결제하면 계속 쓸 수 있어요").font(.caption)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.black)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(Color.brand, in: .rect(cornerRadius: 18))
        }
    }

    /// 구입 버튼이 없으면 이 버튼이 주된 버튼이다.
    private var adButton: some View {
        Button { Task { await watchAd() } } label: {
            HStack(spacing: 8) {
                if model.isShowingAd { ProgressView() } else { Image(systemName: "play.rectangle.fill") }
                Text("광고 보고 \(AppConfig.shotsPerAd)장 더 찍기")
            }
            .font(.headline)
            .foregroundStyle(AppConfig.sellsPro ? Color.primary : .black)
            .tint(AppConfig.sellsPro ? Color.brand : .black)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(AppConfig.sellsPro ? .white.opacity(0.12) : Color.brand, in: .rect(cornerRadius: 18))
        }
    }

    private var buyTitle: LocalizedStringKey {
        guard let product = store.product else { return "Pro 구입하기" }
        return "\(product.displayPrice)으로 Pro 구입하기"
    }

    private var title: LocalizedStringKey {
        switch reason {
        case .overview: "무먼트 Pro"
        case .feature(let feature): feature.title
        case .videoLimit: "무료 비디오는 \(Int(AppConfig.freeVideoSeconds / 60))분까지예요"
        case .quota:
            model.quota.remaining > 0 ? "오늘 \(model.quota.remaining)장 더 찍을 수 있어요"
                : AppConfig.sellsPro ? "오늘 무료 촬영을 다 썼어요" : "오늘 찍을 수 있는 만큼 다 찍었어요"
        }
    }

    private var subtitle: LocalizedStringKey {
        switch reason {
        case .overview: "더 빠르고 자유롭게 찍어요."
        case .feature: "Pro를 구입하면 쓸 수 있어요."
        case .videoLimit: "찍은 비디오는 사진 앱에 저장했어요."
        case .quota: "매일 \(AppConfig.freeShotsPerDay)장이 자정에 다시 채워져요.\n비디오는 하나를 한 장으로 세요."
        }
    }

    private func buy() async {
        switch await store.purchase() {
        case .purchased: dismiss()
        case .pending: message = "결제 승인을 기다리고 있어요. 승인되면 자동으로 적용돼요."
        case .unavailable: message = "지금은 구입 정보를 불러올 수 없어요. 잠시 뒤 다시 시도해 주세요."
        case .failed: message = "결제하지 못했어요. 네트워크를 확인하고 다시 시도해 주세요."
        case .cancelled: message = nil
        }
    }

    private func watchAd() async {
        message = nil
        switch await model.watchAd() {
        case .rewarded: dismiss()
        case .closedEarly: message = "광고를 끝까지 보면 \(AppConfig.shotsPerAd)장이 추가돼요."
        case .grace: message = "지금은 광고가 없어서 \(AppConfig.graceShots)장을 그냥 드릴게요."
        case .unavailable: message = "광고를 불러오지 못했어요. 잠시 뒤 다시 시도해 주세요."
        }
    }

    private func restore() async {
        switch await store.restore() {
        case .restored: dismiss()
        case .cancelled: message = nil
        case .nothingFound: message = "복원할 구입 내역이 없어요."
        case .failed: message = "구입 내역을 확인하지 못했어요. 네트워크를 확인하고 다시 시도해 주세요."
        }
    }
}
