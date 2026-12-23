import SwiftUI

/// Pro를 구입하면 쓸 수 있는 기능. 구입 화면에 이 순서로 나온다.
enum ProFeature: CaseIterable, Identifiable {
    case unlimited, lockScreen, burst, dateStamp

    var id: Self { self }

    var symbol: String {
        switch self {
        case .unlimited: "infinity"
        case .lockScreen: "lock.iphone"
        case .burst: "square.stack.3d.down.right"
        case .dateStamp: "calendar"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .unlimited: "광고도 제한도 없이"
        case .lockScreen: "잠금화면에서 바로 찍기"
        case .burst: "연속 촬영"
        case .dateStamp: "날짜 스탬프"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .unlimited: "사진은 몇 장이든, 비디오는 길이 상관없이 찍어요."
        case .lockScreen: "잠금을 풀지 않아도 카메라가 열려요."
        case .burst: "셔터를 누르고 있으면 계속 찍어요."
        case .dateStamp: "필름 카메라처럼 사진에 날짜를 넣어요."
        }
    }
}
