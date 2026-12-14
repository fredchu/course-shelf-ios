import SwiftUI
import UIKit

// 課架的設計系統（借書卡與日期章），照網頁版 course-shelf DESIGN.md 搬過來。
// 深色模式不是把淺色反過來，是同一套紙張換成夜裡桌燈下的樣子，數值也照 DESIGN.md。
enum Theme {
    private static func dynamic(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark, alpha: darkAlpha) : UIColor(hex: light, alpha: lightAlpha)
        })
    }

    // 書架深綠：主要按鈕、浮動鈕。兩種模式一樣
    static let green = Color(UIColor(hex: 0x1F5B4A))
    static let greenDeep = Color(UIColor(hex: 0x174536))
    // 借書卡（牛皮紙黃）與書袋、卡上的字
    static let manila = dynamic(0xE3BF5E, 0x2E2719)
    static let manilaDeep = dynamic(0xCFA746, 0x3D3320)
    static let manilaInk = dynamic(0x3D2F0C, 0xE2CB8C)
    static let manilaLine = dynamic(0x3D2F0C, 0xE2CB8C, lightAlpha: 0.28, darkAlpha: 0.28)
    // 「你在這裡」的小記號：兩種模式都是亮黃
    static let manilaLit = Color(UIColor(hex: 0xE3BF5E))
    // 頁面底、小卡、字
    static let ground = dynamic(0xF4F1EA, 0x15130F)
    static let paper = dynamic(0xFBF9F4, 0x1E1B16)
    static let ink = dynamic(0x1B1B1B, 0xECE5D6)
    static let inkSoft = dynamic(0x57524A, 0xABA290)
    static let line = dynamic(0x1B1B1B, 0xECE5D6, lightAlpha: 0.16, darkAlpha: 0.16)
    // 日期章紫：只代表「看過／看到這裡」
    static let violet = dynamic(0x46308A, 0xAE9CF0)
    static let violetOnDark = Color(UIColor(hex: 0x8E78D6))
    static let warn = dynamic(0x6E1F14, 0xF09A86)
    // 影片框
    static let screen = Color(UIColor(hex: 0x1C1D1F))
    // 選中、按下的記號色：淺色深綠、深色亮黃（深綠疊在深棕上看不見）
    static let tint = dynamic(0x1F5B4A, 0xE3BF5E)

    // 宋體粗字只給書名：課名、堂次標題
    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .title2) -> Font {
        .custom("NotoSerifTC-Black", size: size, relativeTo: style)
    }

    // 打字機數字：時間、日期、集數、百分比、容量
    static func numeric(_ size: CGFloat = 15, bold: Bool = false, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(bold ? "CourierPrime-Bold" : "CourierPrime-Regular", size: size, relativeTo: style)
    }

    static let radius: CGFloat = 6     // 容器、按鈕
    static let radiusSmall: CGFloat = 3   // 標籤、色貼
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

// 主要按鈕：書架深綠底、白字，一個畫面區塊只放一個
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(configuration.isPressed ? Theme.greenDeep : Theme.green,
                        in: RoundedRectangle(cornerRadius: Theme.radius))
            .offset(y: configuration.isPressed ? 1 : 0)
            .opacity(enabled ? 1 : 0.45)
    }
}

// 透明框按鈕：1.5pt 跟字同色的框
struct GhostButtonStyle: ButtonStyle {
    var color: Color = Theme.ink
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(configuration.isPressed ? Theme.ink.opacity(0.06) : .clear,
                        in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(color, lineWidth: 1.5))
            .offset(y: configuration.isPressed ? 1 : 0)
            .opacity(enabled ? 1 : 0.45)
    }
}

// 日期章：不填底的紫色印泥框，底邊斷續，依內容雜湊旋轉 −3.2°～+3.2°（同一個內容永遠同一個角度）
struct DateStamp: View {
    let text: String

    private var angle: Double {
        let hash = text.unicodeScalars.reduce(UInt32(5381)) { ($0 << 5) &+ $0 &+ $1.value }
        return Double(hash % 65) / 10 - 3.2
    }

    var body: some View {
        Text(text)
            .font(Theme.numeric(13, bold: true, relativeTo: .footnote))
            .foregroundStyle(Theme.violet)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay {
                RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.violet, lineWidth: 2)
                    .mask(alignment: .top) { Rectangle().padding(.bottom, 2) }
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(Theme.violet, style: StrokeStyle(lineWidth: 2, dash: [5, 2]))
                    .mask(alignment: .bottom) { Rectangle().frame(height: 2) }
            }
            .rotationEffect(.degrees(angle))
    }
}
