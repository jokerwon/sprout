import SwiftUI

extension Color {
    init(rgb: Int) {
        self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    static let paper = Color(rgb: 0xFFF6EC)
    static let ink = Color(rgb: 0x2D2620)
    static let sub = Color(rgb: 0x857A70)
    static let sun = Color(rgb: 0xFF7A1A)
    static let action = Color(rgb: 0x0061EF)
    static let gold = Color(rgb: 0xFFC93C)
    static let peach = Color(rgb: 0xFFB38A)
    static let rose = Color(rgb: 0xF9A8B8)
    static let lavender = Color(rgb: 0xB7A6F2)
    static let sky = Color(rgb: 0x8EC5F5)
    static let mint = Color(rgb: 0xA6DEC1)
    static let warmShadow = Color(rgb: 0x7A4A1A).opacity(0.06)
}

enum SproutMotion {
    static let press = Animation.easeOut(duration: 0.15)
    static let stampRelease = Animation.spring(duration: 0.28, bounce: 0.22)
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
        case .bottle: .sky
        case .nurse: .rose
        case .stool: .peach
        case .sleep: .lavender
        case .weight: .mint
        }
    }
    func art(_ size: CGFloat) -> some View {
        Image(decorative: icon).resizable().scaledToFit().padding(size * 0.16)
            .frame(width: size, height: size)
            .background(wash.opacity(0.45), in: Circle().inset(by: 5))
            .background(wash.opacity(0.25), in: Circle())
    }
}

extension View {
    func page(_ fill: Color = .white) -> some View {
        clipShape(RoundedRectangle(cornerRadius: 24))
            .background { RoundedRectangle(cornerRadius: 24).fill(fill).shadow(color: .warmShadow, radius: 24, y: 8) }
    }
    func pageTitle() -> some View {
        modifier(PageTitle())
    }
    func heading() -> some View { font(.headline).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader) }
    func primaryAction() -> some View {
        font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.action, in: Capsule()).contentShape(Capsule())
    }
    func circleButton() -> some View {
        font(.system(size: 19, weight: .medium)).foregroundStyle(Color.ink)
            .frame(width: 44, height: 44).background(.white, in: Circle()).contentShape(Circle())
    }
    func segment(_ selected: Bool) -> some View {
        font(.subheadline.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 6).padding(.vertical, 7).frame(minWidth: 44, maxWidth: .infinity)
            .foregroundStyle(selected ? .white : Color.sub)
            .background(selected ? Color.ink : .clear, in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
    }
    func bottomBar() -> some View {
        padding(.horizontal, 20).padding(.vertical, 8)
            .frame(maxWidth: .infinity).background(Color.paper)
            .background(alignment: .top) {
                LinearGradient(colors: [.paper.opacity(0), .paper], startPoint: .top, endPoint: .bottom)
                    .frame(height: 60).offset(y: -60).allowsHitTesting(false)
            }
    }
    func saveAlert(_ failed: Binding<Bool>) -> some View {
        alert("暂时无法保存", isPresented: failed) { Button("好") {} } message: { Text("原来的数据没有改变，请重试。") }
    }
}

private struct PageTitle: ViewModifier {
    @ScaledMetric(relativeTo: .largeTitle) private var size = 32.0
    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: .bold, design: .rounded)).tracking(-0.5)
            .foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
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

struct Segments<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(options, id: \.0) { value, title in
                Button { selection = value } label: { Text(title).segment(selection == value) }
                    .buttonStyle(.plain).accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.sub.opacity(0.65)).accessibilityHidden(true)
    }
}

struct Reading: View {
    let value: String
    @ScaledMetric(relativeTo: .largeTitle) private var size = 64.0

    var body: some View {
        // “刚刚”、日期等完整文本没有独立的数值和单位。
        if value.contains(" ") {
            value.split(separator: " ").reduce(Text("")) { line, part in
                let number = Double(part) != nil
                let word = Text(part).font(.system(size: number ? size : size * 0.41, weight: .bold, design: .rounded))
                    .tracking(number ? -1.5 : 0)
                return line + word + Text(" ").font(.body)
            }
            .lineLimit(1).minimumScaleFactor(0.35).accessibilityLabel(value)
        } else {
            Text(value).font(.system(size: size * 0.72, weight: .bold, design: .rounded))
                .tracking(-0.5).minimumScaleFactor(0.65)
        }
    }
}

struct Sunrise: View {
    var body: some View {
        Canvas { context, size in
            for (scale, opacity) in [(1.0, 0.12), (0.76, 0.26), (0.52, 1.0)] {
                let r = min(size.width / 2, size.height) * scale
                let circle = CGRect(x: size.width / 2 - r, y: size.height - r, width: 2 * r, height: 2 * r)
                context.fill(Path(ellipseIn: circle), with: .color(.sun.opacity(opacity)))
            }
        }.clipped().accessibilityHidden(true)
    }
}

struct Hills: View {
    var onOrange = false

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let sun: Color = onOrange ? .paper : .sun
            let x = w * (onOrange ? 0.81 : 0.66)
            for (scale, opacity) in [(0.49, 0.12), (0.37, 0.26), (0.26, 1.0)] {
                let r = h * scale
                context.fill(Path(ellipseIn: CGRect(x: x - r, y: h * 0.58 - r, width: r * 2, height: r * 2)), with: .color(sun.opacity(opacity)))
            }
            func hill(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ color: Color) {
                context.fill(Path(ellipseIn: CGRect(x: x * w, y: y * h, width: width * w, height: h)), with: .color(color))
            }
            hill(-0.46, 0.56, 1.20, .peach)
            hill(0.46, 0.65, 1.05, .rose)
            hill(0.04, 0.81, 0.89, .gold)
        }.clipped().accessibilityHidden(true)
    }
}
