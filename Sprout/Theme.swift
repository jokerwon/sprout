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
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.sub.opacity(0.65)).accessibilityHidden(true)
    }
}

struct MeadowHeader: View {
    var profile: BabyProfile?
    var now: Date
    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            Image(decorative: "Meadow").resizable().frame(width: g.size.width, height: h * 1.3)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(profile == nil ? "稚芽  /  SPROUT" : now.label("M月d日  EEEE"))
                        .font(.subheadline.weight(.medium)).foregroundStyle(Color.ink.opacity(0.8))
                    Text(profile?.nickname ?? "你好，小芽")
                        .font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    if let profile { Text(profile.age(at: now)).font(.subheadline.weight(.medium)) }
                }
                .frame(maxWidth: g.size.width * 0.46, alignment: .leading)
                Spacer()
                if let profile {
                    NavigationLink { SettingsView(profile: profile) } label: {
                        Image(systemName: "gearshape").font(.system(size: 21, weight: .medium))
                            .frame(width: 44, height: 44).background(.white.opacity(0.76), in: Circle())
                    }.accessibilityLabel("设置")
                }
            }.foregroundStyle(Color.ink).padding(.horizontal, 22).padding(.top, max(g.safeAreaInsets.top + 5, h - 133))
        }
    }
}
