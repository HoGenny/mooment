import SwiftUI

struct PaywallView: View {
    @Environment(CameraModel.self) private var model
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var message: LocalizedStringKey?

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "camera.fill")
                .font(.system(size: 30))
                .foregroundStyle(Color.brand)
                .padding(.top, 36)
            Text(title)
                .font(.title2.bold())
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
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(Color.brand, in: .rect(cornerRadius: 18))
                }
                // 광고는 장수만 늘려 준다. 비디오 길이 때문에 열렸을 때 보여 주면 오해한다.
                if !isVideoLimit { adButton }
            }
            .buttonStyle(.plain)
            .disabled(store.isWorking || model.isShowingAd)

            HStack(spacing: 20) {
                Button("구입 복원") { Task { await restore() } }.disabled(store.isWorking)
                // 살지 정하기 전에 판매자를 확인할 수 있어야 한다.
                if let url = AppConfig.sellerInfoURL { Link("판매자 표기", destination: url) }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.vertical, 16)
        }
        .padding(.horizontal, 20)
        .presentationDetents([.height(isVideoLimit ? 350 : 410)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(model.isShowingAd)
        .task { await store.loadProduct() }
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
        if await store.restore() { dismiss() } else { message = "복원할 구입 내역이 없어요." }
    }
}
