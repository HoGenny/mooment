<picture><source media="(prefers-color-scheme: dark)" srcset="docs/cover-dark.webp" /><img src="docs/cover-light.webp" width="100%" alt="mooment: 한국 아이폰에서도 소리 없이 찍는 카메라. 사진 모드, 노출을 조절하는 촬영 옵션 창, 비디오 녹화 화면" /></picture>

**한국 아이폰에서도 셔터음과 녹화음 없이 사진과 비디오를 찍는 카메라 앱입니다.**

> 2026.12 ~ · 개인 프로젝트 · 출시 준비 중

한국에서 쓰는 아이폰은 무음 모드로 바꿔도 기본 카메라의 셔터음이 납니다. 자는 아이나 반려동물, 조용한 공간을 찍을 때 불편해서 소리가 나지 않는 카메라를 만들었습니다. 조작법은 따로 배우지 않아도 되게 하고, 초점·셔터 속도 같은 세부 조절까지 한 화면에서 할 수 있게 했습니다.

사진 촬영 API 대신 카메라가 내보내는 비디오 프레임 한 장을 고해상도로 저장해서 셔터음이 나지 않습니다. 대신 몰래 찍는 데 쓰이지 않도록 찍을 때마다 화면에 촬영 표시를 띄우고, 이 표시는 끌 수 없게 했습니다.

## 주요 기능

- **무음 사진:** 셔터음 없이 HEIF 또는 JPEG로 저장합니다. 비율은 4:3, 1:1, 16:9 중에서 고르고, iPhone 18 Pro에서는 4:3이 12MP(4032×3024)로 저장됩니다.
- **무음 비디오:** 시작음과 종료음 없이 녹화합니다. 기기가 지원하는 HD·4K, 30·60fps 중에서 고르고, 소리 녹음은 끌 수 있습니다.
- **촬영 옵션 창:** 셔터 아래의 얇은 창에서 항목을 고르면 바로 위에서 값을 조절합니다. 창을 연 채로 찍을 수 있고, 자주 쓰는 항목은 3개까지 화면 위쪽에 고정할 수 있습니다.
- **수동 조절:** 노출, 초점, 셔터 속도, 화이트 밸런스를 직접 맞춥니다. 조리개가 움직이는 아이폰(iOS 27 이상)에서는 조리개도 바꿀 수 있습니다.
- **잠금화면에서 열기:** 잠금화면, 제어 센터, 동작 버튼에 놓은 버튼으로 카메라를 바로 엽니다.
- **촬영 보조:** 타이머(3·5·10초), 격자, 수평계, 히스토그램, 플래시를 지원합니다. 플래시는 뒤쪽 조명이나 밝은 화면으로 대신합니다.
- **빠른 조작:** 음량 버튼으로 찍고, 카메라 컨트롤로 배율과 노출을 바꿉니다. 가까운 물체에는 매크로가 자동으로 켜지고, 직접 끌 수도 있습니다.
- **아이패드와 접는 아이폰:** 창 크기와 방향에 맞춰 배치가 바뀝니다. 넓은 화면에서는 셔터가 손이 닿는 옆쪽으로 가고, iPhone Duo를 반쯤 접으면 장면과 조작부가 접힌 선을 사이에 두고 나뉩니다.
- **촬영 표시:** 사진을 찍으면 화면이 깜빡이며 "촬영됨"이, 녹화 중에는 빨간 녹화 시간이 나타납니다.

잠금을 풀지 않고 찍는 카메라, 연속 촬영, 날짜 스탬프, 결제는 만들어 두었지만 아직 공개하지 않았습니다. [`Config/Features.xcconfig`](Config/Features.xcconfig)의 스위치로 꺼 둔 상태입니다.

## 어떻게 무음인가

한국과 일본에서는 iOS의 사진 촬영 API(`AVCapturePhotoOutput`)로 찍으면 셔터음을 끌 수 없습니다. 그래서 사진 출력을 아예 쓰지 않습니다.

| 모드 | 방법 | 소리가 나지 않는 이유 |
| :--- | :--- | :--- |
| 사진 | `AVCaptureVideoDataOutput`이 내보내는 가장 큰 4:3 프레임 한 장을 저장 | 사진 촬영 API를 부르지 않음 |
| 비디오 | `AVCaptureMovieFileOutput`으로 녹화 | 시작음과 종료음은 앱이 직접 재생해야 나므로 재생하지 않음 |

이 방식 때문에 생기는 제약도 있습니다.

- 스마트 HDR, 야간 모드, Live Photo, 실제 플래시는 쓸 수 없습니다.
- 여러 렌즈를 묶은 카메라는 초점이나 셔터 속도를 직접 정할 수 없습니다. 값을 정하는 동안에는 그 배율을 맡은 렌즈 하나로 바꾸고, 모두 자동으로 돌아오면 원래 카메라로 되돌립니다.
- iPhone 18 Pro는 12MP 4:3에서 30fps가 한계입니다. 화면이 끊겨 보이지 않게 어두운 곳에서도 30fps를 지키고, 셔터 속도를 1/15초로 직접 골랐을 때만 15fps로 내려갑니다. 기기가 많이 뜨거워지면 카메라가 꺼지지 않게 24fps, 15fps로 낮추고 식으면 되돌립니다.

구현은 [`CaptureSessionEngine.swift`](Mooment/Camera/CaptureSessionEngine.swift)에 있습니다.

## 기술 스택

| 구분 | 사용 기술 |
| :--- | :--- |
| 언어 | Swift 6 |
| UI | SwiftUI, Observation |
| 카메라 | AVFoundation, AVKit(음량 버튼), Core Image, Image I/O, Core Motion(수평계) |
| 잠금화면 | WidgetKit(제어 항목), App Intents, LockedCameraCapture(꺼 둠) |
| 저장 | PhotoKit (추가 권한만 사용), UserDefaults |
| 결제 (꺼 둠) | StoreKit 2 |
| 광고 | Google Mobile Ads SDK 13 (Swift Package Manager) |
| 테스트 | Swift Testing, StoreKitTest |
| 지원 기기 | iPhone·iPad, iOS·iPadOS 18 이상 |
| 지원 언어 | 한국어, 일본어 (String Catalog) |

## 실행 방법

Xcode 27 이상이 필요합니다.

1. **프로젝트 열기**

   ```bash
   git clone https://github.com/HoGenny/mooment.git
   cd mooment
   open Mooment.xcodeproj
   ```

   광고 SDK는 Xcode가 처음 열 때 자동으로 받습니다.

2. **시뮬레이터에서 실행:** iPhone이나 iPad 시뮬레이터를 고르고 `⌘R`을 누릅니다. 시뮬레이터에는 카메라가 없어서 그려 둔 풍경을 대신 보여 주며, 나머지 기능은 그대로 써 볼 수 있습니다.

3. **실제 기기에서 실행:** 무음 촬영과 수동 조절은 실제 기기에서만 확인할 수 있습니다. 세 타깃(`Mooment`, `MoomentCapture`, `MoomentWidgets`)의 Signing & Capabilities에서 본인 팀과 번들 ID로 바꾸고 실행합니다. 확장의 번들 ID는 앱의 번들 ID로 시작해야 합니다.

4. **테스트**

   ```bash
   xcodebuild test -project Mooment.xcodeproj -scheme Mooment \
     -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
   ```

   카메라, 광고, 사진 저장은 가짜 구현으로 바꿔 검사합니다. 꺼 둔 기능까지 검사하려면 명령 끝에 `MOOMENT_PRO=YES`를 붙입니다. 이때 결제는 `Config/Mooment.storekit`의 테스트 상품으로 검사합니다. 새로 만든 시뮬레이터에서는 결제 테스트가 처음 한 번 실패할 수 있으며 다시 돌리면 통과합니다.

## 폴더 구조

```text
mooment/
├── Mooment/
│   ├── App/                 # 진입점, 바꿀 만한 값 모음 (AppConfig)
│   ├── Camera/              # 카메라 동작
│   │   ├── CameraEngine.swift           # 카메라가 할 일을 정한 프로토콜
│   │   ├── CaptureSessionEngine.swift   # 실제 아이폰 카메라
│   │   ├── SimulatedCameraEngine.swift  # 시뮬레이터용 가짜 카메라
│   │   ├── CameraModel.swift            # 화면 상태와 촬영 흐름
│   │   ├── PreviewRotation.swift        # 화면과 기기의 방향에 맞춘 미리보기 회전
│   │   └── FormatPicker.swift           # 기기별 해상도·프레임 선택
│   ├── CameraUI/            # 촬영 화면, 옵션 창, 셔터, 배율, 찍은 사진 보기
│   ├── Monetization/        # 결제와 광고
│   ├── Settings/            # 첫 안내, 설정
│   ├── Localizable.xcstrings  # 화면 문구 (한국어, 일본어)
│   └── InfoPlist.xcstrings    # 앱 이름과 권한 안내 문구
├── MoomentCapture/          # 폰이 잠긴 채로 여는 카메라 (Mooment/의 촬영 화면을 함께 씀, 지금은 앱에서 빠짐)
├── MoomentWidgets/          # 잠금화면·제어 센터·동작 버튼에 놓는 버튼
├── MoomentTests/            # 단위 테스트
├── Config/                  # 기능 스위치, 타깃별 Info.plist, StoreKit 테스트 상품
└── docs/                    # 지원·개인정보 처리방침 페이지(일본어는 ja/, 일본 판매자 표기 포함), 표지 이미지, 개발 메모
```

## 앞으로 할 일

- 실제 아이폰에서 매크로 전환, 수동 조절, 가로 촬영, 카메라 컨트롤 확인
- 실제 아이패드에서 회전, 앞쪽 카메라, 창을 나눠 쓸 때의 동작 확인
- 꺼 둔 기능을 켜기 전에 실제 아이폰에서 잠금화면 촬영 확인

## 참고

- 찍은 사진과 비디오는 기기의 사진 앱에만 저장합니다. 앱이 따로 운영하는 서버는 없습니다. 자세한 내용은 [개인정보 처리방침](https://hogenny.github.io/mooment/privacy/)에 있습니다.
- 다른 사람을 동의 없이 촬영하면 처벌받을 수 있습니다. 앱을 처음 켤 때도 같은 내용을 안내합니다.
- 화면 디자인 규칙과 촬영 옵션 구조는 [개발 메모](docs/development-notes.md)에 정리했습니다.
