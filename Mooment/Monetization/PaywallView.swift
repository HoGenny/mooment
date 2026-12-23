import SwiftUI

struct PaywallView: View {
    @Environment(CameraModel.self) private var model
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var message: LocalizedStringKey?

    var body: some View {
        // 글자를 크게 쓰면 창보다 길어진다. 가격과 조건이 잘리지 않게 넘겨 볼 수 있게 한다.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .padding(.horizontal, 20)
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.height(isVideoLimit ? 350 : 410)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(model.isShowingAd)
        .task { await store.loadProduct() }
        // 기다리던 결제가 승인되면 닫는다. 광고가 떠 있을 때 닫으면 광고가 끝난 것을 알 수 없다.
        .onChange(of: store.isAdFree) { _, isAdFree in if isAdFree, !model.isShowingAd { dismiss() } }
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

            Spacer(minLength: 20)

            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Color.brand)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 12)
            }

            VStack(spacing: 10) {
                Button { Task { await buy() } } label: {
                    VStack(spacing: 2) {
                        Text(buyTitle)
                            .font(.headline)
                        Text("한 번만 결제하면 하루 제한과 비디오 길이 제한도 없어져요").font(.caption)
                    }
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(Color.brand, in: .rect(cornerRadius: 18))
                }
                // 광고는 장수만 늘려 준다. 비디오 길이 때문에 열렸을 때 보여 주면 오해한다.
                if !isVideoLimit { adButton }
            }
            .buttonStyle(.plain)
            .disabled(store.isWorking || model.isShowingAd)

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
    }

    /// 글자는 작아도 누르는 자리는 넉넉하게 둔다.
    private func footerLabel(_ title: LocalizedStringKey) -> some View {
        Text(title).frame(minHeight: 44).contentShape(.rect)
    }

    private var adButton: some View {
        Button { Task { await watchAd() } } label: {
            HStack(spacing: 8) {
                if model.isShowingAd { ProgressView() } else { Image(systemName: "play.rectangle.fill") }
                Text("광고 보고 \(AppConfig.shotsPerAd)장 더 찍기")
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(.white.opacity(0.12), in: .rect(cornerRadius: 18))
        }
    }

    private var buyTitle: LocalizedStringKey {
        guard let product = store.product else { return "광고 없이 계속 찍기" }
        return "\(product.displayPrice)으로 광고 없이 계속 찍기"
    }

    private var isVideoLimit: Bool { model.paywallReason == .videoLimit }

    private var subtitle: LocalizedStringKey {
        isVideoLimit
            ? "찍은 비디오는 사진 앱에 저장했어요."
            : "매일 \(AppConfig.freeShotsPerDay)장이 자정에 다시 채워져요.\n비디오는 하나를 한 장으로 세요."
    }

    private var title: LocalizedStringKey {
        if isVideoLimit { return "무료 비디오는 \(Int(AppConfig.freeVideoSeconds / 60))분까지예요" }
        let remaining = model.quota.remaining
        return remaining > 0 ? "오늘 \(remaining)장 더 찍을 수 있어요" : "오늘 무료 촬영을 다 썼어요"
    }

    private func buy() async {
        switch await store.purchase() {
        case .purchased: dismiss()
        case .pending: message = "결제 승인을 기다리고 있어요. 승인되면 자동으로 적용돼요."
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
