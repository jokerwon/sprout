import SwiftUI

@main
struct SproutApp: App {
    @State private var store = SproutStore()
    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if CommandLine.arguments.contains("-family") {
                    NavigationStack { FamilyView() }
                } else { content }
                #else
                content
                #endif
            }
            .environment(store).environment(\.locale, Locale(identifier: "zh_CN"))
            .tint(.leaf).preferredColorScheme(.light)
        }
    }

    @ViewBuilder private var content: some View {
        if store.unreadable {
            ContentUnavailableView {
                Label("记录暂时无法读取", systemImage: "book.closed")
            } description: { Text("原始记录未被删除。") } actions: {
                Button("重新读取") { store.load() }
            }
        } else if let profile = store.book.profile {
            RootView(profile: profile).id(store.book.sync.familyID)
        } else if !store.hasChosenStart {
            StartView()
        } else {
            ProfileView()
        }
    }
}

struct RootView: View {
    @Environment(SproutStore.self) var store
    var profile: BabyProfile
    @State private var tab = 0
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            ZStack {
                if let message = store.notice {
                    Label(message, systemImage: "checkmark.circle.fill").font(.subheadline.bold())
                        .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 11)
                        .background(Color.ink, in: Capsule())
                        .transition(.opacity.combined(with: .offset(y: -10)))
                        .task(id: message) {
                            do { try await Task.sleep(for: .seconds(1.7)); store.notice = nil } catch {}
                        }
                }
            }
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : SproutMotion.toast, value: store.notice)
        }
        .sheet(isPresented: Binding(get: { store.invitation != nil }, set: { if !$0 { store.invitation = nil } })) {
            InvitationView()
        }
        .task(id: phase == .active && store.book.sync.token != nil) {
            guard phase == .active, store.book.sync.token != nil else { return }
            while !Task.isCancelled {
                await store.syncNow()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .onChange(of: store.book.outbox.last?.id) { _, id in
            if id != nil && !store.syncing { Task { await store.syncNow() } }
        }
        .sensoryFeedback(.success, trigger: store.notice) { _, new in new != nil }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("-stats") { tab = 1 } }
        #endif
    }
}
