import SwiftUI

@main
struct SproutApp: App {
    @State private var store = SproutStore()
    var body: some Scene {
        WindowGroup {
            Group {
                if store.unreadable {
                    ContentUnavailableView {
                        Label("记录暂时无法读取", systemImage: "book.closed")
                    } description: { Text("原始记录未被删除。") } actions: {
                        Button("重新读取") { store.load() }
                    }
                } else if let profile = store.book.profile {
                    RootView(profile: profile)
                } else {
                    ProfileView()
                }
            }
            .environment(store).environment(\.locale, Locale(identifier: "zh_CN"))
            .tint(.leaf).preferredColorScheme(.light)
        }
    }
}

struct RootView: View {
    @Environment(SproutStore.self) var store
    var profile: BabyProfile
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            Tab("记录", systemImage: "book.pages.fill", value: 0) {
                NavigationStack { RecordView(profile: profile) }
            }
            Tab("统计", systemImage: "chart.bar.fill", value: 1) {
                NavigationStack { StatsView() }
            }
        }
        .overlay(alignment: .top) {
            if let message = store.notice {
                Label(message, systemImage: "checkmark.circle.fill").font(.subheadline.bold())
                    .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 11)
                    .background(Color.ink, in: Capsule()).allowsHitTesting(false)
                    .task(id: message) {
                        do { try await Task.sleep(for: .seconds(1.7)); store.notice = nil } catch {}
                    }
            }
        }
        .sensoryFeedback(.success, trigger: store.notice) { _, new in new != nil }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("-stats") { tab = 1 } }
        #endif
    }
}
