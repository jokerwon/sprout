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
            .font(.custom("LXGW975YuanSC-400W", size: 17, relativeTo: .body)).tint(.ink).preferredColorScheme(.light)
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
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tabs: some View {
        HStack(spacing: 0) {
            tabButton(0, "记录", "book.pages")
            tabButton(1, "统计", "chart.bar")
        }
        .padding(.vertical, 7).frame(maxWidth: type.isAccessibilitySize ? .infinity : 280)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isTabBar)
        .background { Capsule().fill(.white).shadow(color: .surfaceShadow, radius: 24, y: 8) }
        .bottomBar()
    }

    private func tabButton(_ index: Int, _ title: String, _ icon: String) -> some View {
        let selected = tab == index
        return Button { tab = index } label: {
            VStack(spacing: 3) {
                if !type.isAccessibilitySize {
                    Image(systemName: selected ? icon + ".fill" : icon).font(.headline).accessibilityHidden(true)
                }
                Text(title).font(.custom(selected ? "LXGW975YuanSC-700W" : "LXGW975YuanSC-400W", size: 12, relativeTo: .caption))
                Circle().fill(selected ? Color.action : .clear).frame(width: 6, height: 6)
            }
            .foregroundStyle(selected ? Color.ink : .sub)
            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("记录", systemImage: "book.pages.fill", value: 0) {
                NavigationStack { RecordView(profile: profile).safeAreaInset(edge: .bottom, spacing: 0) { tabs } }
                    .toolbar(.hidden, for: .tabBar)
            }
            Tab("统计", systemImage: "chart.bar.fill", value: 1) {
                NavigationStack { StatsView().safeAreaInset(edge: .bottom, spacing: 0) { tabs } }
                    .toolbar(.hidden, for: .tabBar)
            }
        }
        .overlay(alignment: .top) {
            ZStack {
                if let message = store.notice {
                    Label(message, systemImage: "checkmark.circle.fill").font(.custom("LXGW975YuanSC-700W", size: 15, relativeTo: .subheadline))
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
