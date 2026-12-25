import Foundation
import Testing
@testable import Mooment

/// 코드에 문구를 더하고 일본어를 빠뜨리면 그 자리만 한국어로 보인다. 화면을 다 열어 보지 않아도 알 수 있게 검사한다.
struct LocalizationTests {
    private struct Catalog: Decodable {
        struct Entry: Decodable {
            struct Localization: Decodable {
                struct Unit: Decodable { let value: String }
                let stringUnit: Unit
            }
            var shouldTranslate: Bool?
            var localizations: [String: Localization]?
        }
        let strings: [String: Entry]
    }

    @Test(arguments: ["Localizable", "InfoPlist"])
    func everyStringHasJapanese(catalog name: String) throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Mooment/\(name).xcstrings")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
        let entries = catalog.strings.filter { $0.value.shouldTranslate != false }
        #expect(!entries.isEmpty)
        for (key, entry) in entries {
            let japanese = entry.localizations?["ja"]?.stringUnit.value ?? ""
            #expect(!japanese.isEmpty, "일본어가 없음: \(key)")
            #expect(!japanese.contains(/[가-힣]/), "한글이 섞임: \(japanese)")
            // 숫자와 가격이 들어갈 자리가 다르면 화면에 엉뚱한 값이 나온다.
            #expect(Self.placeholders(in: japanese) == Self.placeholders(in: key), "값이 들어갈 자리가 다름: \(key)")
        }
    }

    private static func placeholders(in text: String) -> [String] {
        text.matches(of: /%(\d+\$)?(lld|@)/).map { String($0.output.2) }.sorted()
    }

    @Test func appShipsBothLanguages() {
        #expect(Set(Bundle.main.localizations).isSuperset(of: ["ko", "ja"]))
        #expect(Bundle.main.developmentLocalization == "ko")
    }

    @Test func helpPagesFollowTheLanguage() {
        #expect(AppConfig.supportURL(language: "ko").path() == "/mooment/")
        #expect(AppConfig.supportURL(language: "ja").path() == "/mooment/ja/")
        #expect(AppConfig.supportURL(language: nil) == AppConfig.supportURL(language: "ko"))
        #expect(AppConfig.sellerInfoURL(language: "ja", region: "KR")?.path() == "/mooment/ja/tokushoho/")
        #expect(AppConfig.sellerInfoURL(language: "ko", region: "JP")?.path() == "/mooment/ja/tokushoho/")
        #expect(AppConfig.sellerInfoURL(language: "ko", region: "KR") == nil)
    }
}
