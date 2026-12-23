import SwiftUI

/// 잠금화면, 제어 센터, 동작 버튼에 무먼트를 놓는 방법. 시스템 설정이라 앱이 대신 해 줄 수 없다.
struct LockScreenGuide: View {
    @Environment(Store.self) private var store

    var body: some View {
        Form {
            Section {
                step(1, "잠금화면을 길게 누르고 ‘사용자화’를 눌러요.")
                step(2, "아래쪽 카메라 버튼의 빼기를 누르고, 빈자리의 더하기를 눌러요.")
                step(3, "‘무먼트’를 찾아 버튼을 골라요.")
            } header: {
                Text("잠금화면")
            } footer: {
                store.isPro
                    ? Text("‘바로 찍기’를 놓으면 잠금을 풀지 않고 찍을 수 있어요. 먼저 앱에서 사진을 한 장 찍어 권한을 허용해 주세요.")
                    : Text("‘카메라 열기’는 잠금을 풀고 앱을 열어요. ‘바로 찍기’는 잠금을 풀지 않고 찍는 Pro 기능이에요.")
            }
            Section("제어 센터") {
                step(1, "제어 센터를 열고 왼쪽 위의 더하기를 눌러요.")
                step(2, "‘제어 항목 추가’에서 ‘무먼트’를 찾아 버튼을 골라요.")
            }
            Section("동작 버튼") {
                step(1, "아이폰의 설정에서 ‘동작 버튼’을 열어요.")
                step(2, "‘제어 항목’으로 넘기고 ‘무먼트’를 찾아 버튼을 골라요.")
            }
        }
        .navigationTitle("잠금화면에서 열기")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(number, format: .number).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Color.brand)
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }
}
