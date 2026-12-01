import SwiftUI

struct ShelfAboutSettings: View {
    var body: some View {
        Section {
            LabeledContent {
                VStack(alignment: .trailing, spacing: 3) {
                    Text("Dynamic Continent").font(.headline)
                    Text(version).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } label: {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 52, height: 52)
                    .accessibilityHidden(true)
            }
            LabeledContent(DCText("개발자"), value: DCText("정지원"))
            LabeledContent(DCText("웹사이트")) {
                Link("flyjung.kr", destination: URL(string: "https://flyjung.kr")!)
            }
        } footer: {
            Text(DCText("MacBook Pro의 다이내믹 아일랜드 아래에서 일정, 보관한 파일, AI 사용량과 도구를 한곳에서 여세요. 노치가 있는 MacBook에서도 사용할 수 있습니다."))
        }
        AppUpdateSettings()
        Section(DCText("데이터 출처 및 라이선스")) {
            LabeledContent(DCText("날씨 데이터")) {
                Link("Open-Meteo", destination: ShelfWeatherAPI.license)
            }
            LabeledContent(DCText("도시 데이터")) {
                Link("GeoNames", destination: URL(string: "https://www.geonames.org/export/")!)
            }
            LabeledContent(DCText("날씨·도시 데이터 라이선스")) {
                Link("CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            }
            LabeledContent(DCText("세계 시계 도시 이름")) {
                Link("Unicode CLDR", destination: URL(string: "https://cldr.unicode.org/")!)
            }
            LabeledContent(DCText("시간대 데이터")) {
                Link("IANA", destination: URL(string: "https://www.iana.org/time-zones")!)
            }
            LabeledContent(DCText("지도 데이터")) {
                Link("Apple Maps", destination: URL(string: "https://www.apple.com/legal/internet-services/maps/terms-en.html")!)
            }
        }
        Section(DCText("제3자 상표")) {
            Text(DCText("Dynamic Continent는 정지원(flyjung.kr)이 독립적으로 개발한 앱입니다. Codex는 OpenAI, Claude는 Anthropic, Gemini와 Google Antigravity는 Google의 상표입니다. 각 이름은 앱에서 다루는 제품을 식별하기 위해 사용합니다. Dynamic Continent는 이들 업체와 제휴 관계가 없으며 후원이나 승인을 받지 않았습니다."))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return DCText("버전 %@ (빌드 %@)", release, build)
    }
}
