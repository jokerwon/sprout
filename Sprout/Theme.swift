import SwiftUI

extension Color {
    init(rgb: Int) {
        self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    static let ink = Color(rgb: 0x243C34)
    static let sub = Color(rgb: 0x62736C)
    static let leaf = Color(rgb: 0x217554)
    static let wash = Color(rgb: 0xE1F2E5)
    static let paper = Color(rgb: 0xF8F8F2)
    static let rule = Color(rgb: 0xE8EDE6)
}

enum SproutMotion {
    static let press = Animation.easeOut(duration: 0.15)
    static let stampRelease = Animation.spring(duration: 0.28, bounce: 0.22)
    static let content = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.22)
    static let toast = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.28)
}

extension LogKind {
    var icon: String {
        switch self {
        case .bottle: "bottle"
        case .nurse: "nurse"
        case .stool: "stool"
        case .sleep: "sleep"
        case .weight: "weight"
        }
    }
    var wash: Color {
        switch self {
        case .bottle: Color(rgb: 0xFFEACA)
        case .nurse: Color(rgb: 0xFFE0DC)
        case .stool: Color(rgb: 0xFAEACA)
        case .sleep: Color(rgb: 0xE6E3FF)
        case .weight: Color(rgb: 0xD8F1E9)
        }
    }
    func art(_ size: CGFloat) -> some View {
        Image(decorative: icon).resizable().scaledToFit().frame(width: size, height: size)
    }
}

extension View {
    func page(_ radius: CGFloat = 24) -> some View {
        background(.white, in: RoundedRectangle(cornerRadius: radius))
            .shadow(color: Color.ink.opacity(0.045), radius: 8, y: 3)
    }
    func heading() -> some View { font(.title3.bold()).foregroundStyle(Color.ink) }
    func primaryAction() -> some View {
        font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.leaf, in: Capsule()).contentShape(Capsule())
    }
    func saveAlert(_ failed: Binding<Bool>) -> some View {
        alert("暂时无法保存", isPresented: failed) { Button("好") {} } message: { Text("原来的数据没有改变，请重试。") }
    }
}

struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : SproutMotion.press, value: configuration.isPressed)
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.sub.opacity(0.65)).accessibilityHidden(true)
    }
}

struct MeadowHeader: View {
    let profile: BabyProfile
    let now: Date
    let topInset: CGFloat
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    Text(now.label("M月d日  EEEE")).fixedSize()
                    Text(now.label("M月d日 E")).fixedSize()
                    Text(now.label("M月d日")).lineLimit(1).minimumScaleFactor(0.8)
                }.foregroundStyle(Color.ink.opacity(0.85))
                Text(profile.nickname).font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.75)
                Text(profile.age(at: now)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.subheadline.weight(.medium))
            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in
                width * (type.isAccessibilitySize ? 0.54 : 0.46)
            }
            Spacer()
            NavigationLink { SettingsView(profile: profile) } label: {
                Image(systemName: "gearshape").font(.system(size: 21, weight: .medium))
                    .frame(width: 44, height: 44).background(.white.opacity(0.84), in: Circle())
            }.buttonStyle(Press()).accessibilityLabel("设置")
        }
        .foregroundStyle(Color.ink).padding(.horizontal, 20)
        .padding(.top, topInset + 6).padding(.bottom, 16)
        .frame(minHeight: topInset + 132, alignment: .top)
        .background {
            GeometryReader { g in
                // 原画底部约 1/5 是兔爪下方的草地，留在白页背后。
                let overlap = g.size.width * 0.13
                Image(decorative: "Meadow").resizable().scaledToFill()
                    .frame(width: g.size.width, height: g.size.height + overlap, alignment: .bottom).clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .visualEffect { [reduceMotion] image, geometry in
                        let pull = max(0, geometry.frame(in: .scrollView).minY)
                        // 以兔子正下方为支点，避免下拉时兔耳滑到设置按钮后面。
                        let scale = reduceMotion ? 1 : 1 + pull / max(1, geometry.size.height)
                        return image.scaleEffect(scale, anchor: UnitPoint(x: 0.73, y: 1))
                    }
            }
        }
    }
}
