import SwiftUI

/// 처음 한 번만 보여 준다. 촬영 표시와 책임에 대한 동의를 받는다.
struct OnboardingView: View {
    let onAccept: () -> Void
    @ScaledMetric(relativeTo: .title2) private var iconWidth = 34.0

    var body: some View {
        // 글자를 크게 쓰면 한 화면에 들어가지 않는다. 동의할 내용이 잘리지 않게 넘겨 볼 수 있게 한다.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content.padding(.top, 24) }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 4)
        // 넓은 화면에서 글과 버튼이 길게 늘어나면 읽기 어렵다.
        .frame(maxWidth: 520, maxHeight: 820)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Text("소리 없이,\n순간 그대로")
                .font(.system(size: 38, weight: .bold))
            VStack(alignment: .leading, spacing: 26) {
                row("speaker.slash.fill", "셔터음도 녹화음도 없어요", "자는 아이, 반려동물, 조용한 공간을 방해하지 않고 찍어요.")
                row("camera.viewfinder", "찍을 때는 화면에 표시돼요", "사진은 ‘촬영됨’, 비디오는 빨간 녹화 시간이 나타나요. 이 표시는 끌 수 없어요.")
                row("hand.raised.fill", "동의 없는 촬영은 안 돼요", "다른 사람을 동의 없이 찍으면 처벌받을 수 있어요.")
            }
            .padding(.top, 40)
            Spacer(minLength: 28)
            Button(action: onAccept) {
                Text("동의하고 시작하기")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.brand, in: .rect(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            Link("개인정보 처리방침", destination: AppConfig.privacyURL)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private func row(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Color.brand)
                .frame(width: iconWidth)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            // 자리가 빠듯하면 SwiftUI가 뒷줄을 잘라 버린다. 동의할 내용은 끝까지 보여야 한다.
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
