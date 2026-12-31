import SwiftUI

struct RecordView: View {
    let profile: BabyProfile
    @Environment(SproutStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @State private var filter: LogKind?
    @State private var visibleDiaryHeight: CGFloat = 0
    @State private var reservedDiaryHeight: CGFloat = 0
    @State private var compose: LogKind?
    @State private var endingSleep = false
    @State private var selected: Date?
    @State private var calendar = false
    @State private var resume = false

    var body: some View {
        GeometryReader { geo in
            TimelineView(.everyMinute) { context in
                let now = context.date
                let day = selected ?? now
                let interval = Calendar.current.dateInterval(of: .day, for: day)!
                let events = store.book.logs.filter { (filter == nil || $0.kind == filter) && $0.matches(interval) }
                    .sorted { $0.date > $1.date }
                let compact = geo.size.height < 700
                ScrollView {
                    VStack(alignment: .leading, spacing: compact ? 12 : 16) {
                        header(now)
                        if store.needsLogin {
                            Button { resume = true } label: { syncLabel }
                                .sheet(isPresented: $resume) { AccountView(flow: .resume) }
                        } else if store.book.sync.familyID != nil {
                            NavigationLink { AccountSettingsView() } label: { syncLabel }
                        }
                        LatestPage(now: now, compact: compact)
                        if let start = store.book.timer {
                            Button { endingSleep = true } label: {
                                HStack(spacing: 10) {
                                    if !type.isAccessibilitySize { LogKind.sleep.art(44) }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("睡眠计时").font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline))
                                        Text(start, style: .timer).font(.system(.title3, design: .rounded, weight: .bold))
                                            .monospacedDigit().minimumScaleFactor(0.75)
                                    }
                                    Spacer(minLength: 0)
                                    Text("结束").font(.custom("LXGW975YuanSC-700W", size: 15, relativeTo: .subheadline))
                                        .padding(.horizontal, 14).padding(.vertical, 7).background(.white, in: Capsule())
                                }.padding(.horizontal, 16).padding(.vertical, 10)
                                    .background(Color.lavender.opacity(0.22), in: RoundedRectangle(cornerRadius: 24))
                            }
                        }
                        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                            Text("记一笔").font(.custom("LXGW975YuanSC-700W", size: 20, relativeTo: .title3)).accessibilityAddTraits(.isHeader)
                            let columns = type.isAccessibilitySize ? 2 : type >= .xxLarge ? 3 : 5
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 12) {
                                ForEach(LogKind.allCases) { kind in
                                    Button(kind.rawValue) { compose = kind }
                                        .buttonStyle(Stamp(kind: kind))
                                        .accessibilityLabel("记录" + kind.rawValue)
                                }
                            }
                        }.padding(.top, 4)
                        VStack(spacing: 0) {
                            diaryHeader(day)
                            filters.padding(.bottom, 4)
                            diary(events, day: day)
                                .frame(minHeight: min(reservedDiaryHeight, geo.size.height), alignment: .top)
                                .onGeometryChange(for: CGFloat.self) { proxy in
                                    let frame = proxy.frame(in: .scrollView)
                                    let height = proxy.bounds(of: .scrollView)?.height ?? 0
                                    return max(0, min(frame.height, height - max(0, frame.minY)))
                                } action: { visibleDiaryHeight = $0 }
                        }
                    }.padding(.horizontal, geo.size.width < 390 ? 16 : 20).padding(.top, 8).padding(.bottom, 44)
                }
            }
        }
        .buttonStyle(Press()).background(Color.paper).foregroundStyle(Color.ink)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $compose) { kind in
            LogEditor(kind: kind, day: selected)
        }
        .sheet(isPresented: $endingSleep) { LogEditor(kind: .sleep) }
        .sheet(isPresented: $calendar) {
            DayPicker(day: selected ?? .now, choose: selectDay)
        }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("-bottle") { compose = .bottle } }
        #endif
    }

    private func header(_ now: Date) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(profile.nickname).pageTitle()
                let age = Text(profile.age(at: now))
                let date = Text(now.label("M月d日 EEEE"))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { age; Text("·").accessibilityHidden(true); date }.fixedSize()
                    VStack(alignment: .leading, spacing: 4) { age; date }
                }.font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline)).foregroundStyle(Color.sub)
            }
            Spacer(minLength: 0)
            NavigationLink { SettingsView(profile: profile) } label: {
                Image(systemName: "gearshape").circleButton()
            }.accessibilityLabel("设置")
        }
    }

    private var syncLabel: some View {
        HStack {
            Label(store.syncSummary, systemImage: store.book.sync.familyKind == .personal ? "icloud" : "person.2.fill")
            Spacer(minLength: 4)
            Chevron()
        }
        .font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).padding(.horizontal, 16).padding(.vertical, 8)
        .frame(minHeight: 44).background(.white, in: Capsule()).contentShape(Capsule())
    }

    private func selectDay(_ date: Date) {
        // 列表缩短时保留已露出的空间，避免翻日和筛选按钮从指下滑走。
        reservedDiaryHeight = visibleDiaryHeight
        selected = Calendar.current.isDateInToday(date) ? nil : date
    }

    private func diaryHeader(_ day: Date) -> some View {
        let sameYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        let title = Text(selected == nil || Calendar.current.isDateInYesterday(day) ? day.day + "记录" : "当日记录")
            .font(.custom("LXGW975YuanSC-700W", size: 20, relativeTo: .title3)).accessibilityAddTraits(.isHeader)
        let dates = HStack(spacing: 0) {
            dayButton(-1, from: day)
            Button { calendar = true } label: {
                Label(day.label(sameYear ? "MM月dd日" : "yyyy/MM/dd"), systemImage: "calendar")
                    .font(.system(.footnote, design: .rounded, weight: .semibold))
                    .monospacedDigit().fixedSize().padding(.horizontal, 10).padding(.vertical, 7)
                    .background(.white, in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("选择日期，" + day.day)
            dayButton(1, from: day).disabled(selected == nil).opacity(selected == nil ? 0.3 : 1)
        }.dynamicTypeSize(...DynamicTypeSize.xxxLarge).fixedSize(horizontal: true, vertical: false)
        let today = Button { selectDay(.now) } label: {
            Text("今天").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel("回到今天").disabled(selected == nil).opacity(selected == nil ? 0 : 1)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { title; Spacer(minLength: 4); today; dates }
            VStack(spacing: 0) {
                HStack { title; Spacer(); today }
                dates
            }
        }.font(.custom("LXGW975YuanSC-700W", size: 13, relativeTo: .footnote))
    }

    private func dayButton(_ offset: Int, from day: Date) -> some View {
        Button {
            selectDay(Calendar.current.date(byAdding: .day, value: offset, to: day)!)
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(offset < 0 ? "前一天" : "后一天")
    }

    private var filters: some View {
        let columns = type.isAccessibilitySize ? 2 : type >= .xLarge ? 3 : 6
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: columns), spacing: 0) {
            filterButton(nil)
            ForEach(LogKind.allCases) { filterButton($0) }
        }
    }

    private func filterButton(_ kind: LogKind?) -> some View {
        let active = filter == kind
        return Button {
            reservedDiaryHeight = visibleDiaryHeight
            filter = kind
        } label: {
            Text(kind?.rawValue ?? "全部").segment(active)
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private func diary(_ events: [CareLog], day: Date) -> some View {
        if events.isEmpty {
            VStack(spacing: 8) {
                Text(day.day + "还没有" + (filter?.rawValue ?? "") + "记录").font(.custom("LXGW975YuanSC-700W", size: 17, relativeTo: .headline))
                if let filter {
                    Button { compose = filter } label: {
                        Label("添加" + filter.rawValue + "记录", systemImage: "plus")
                            .font(.custom("LXGW975YuanSC-700W", size: 15, relativeTo: .subheadline)).padding(.horizontal, 16).frame(minHeight: 44).background(Color.paper, in: Capsule())
                    }
                } else {
                    Text("点上面的图标，记下第一笔吧。").font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline)).foregroundStyle(Color.sub)
                }
            }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(24).page()
        } else {
            VStack(spacing: 10) {
                ForEach(events) { log in LogRow(log: log, diaryDay: day) }
            }
        }
    }
}

private struct Stamp: ButtonStyle {
    let kind: LogKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return VStack(spacing: 6) {
            kind.art(58)
                .brightness(pressed ? -0.07 : 0)
                .scaleEffect(pressed && !reduceMotion ? 0.9 : 1)
                .animation(reduceMotion ? nil : pressed ? SproutMotion.press : SproutMotion.stampRelease, value: pressed)
            configuration.label.font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline))
        }.frame(maxWidth: .infinity).contentShape(Rectangle())
    }
}

private struct LatestPage: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    let now: Date
    let compact: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var readingHeight = 76.0

    var body: some View {
        let feeding = store.book.logs.first { $0.kind.category == .bottle }
        let kinds: [LogKind] = [.sleep, .stool, .weight]
        let latest = kinds.compactMap { kind in store.book.logs.first { $0.kind == kind } }
        let rows = type >= .xLarge || latest.contains { !Calendar.current.isDate($0.moment, equalTo: now, toGranularity: .year) }
        let layout = rows ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        VStack(spacing: 12) {
            NavigationLink { HistoryView(category: .bottle) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("上次喂养").font(.custom("LXGW975YuanSC-700W", size: 17, relativeTo: .headline))
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.subheadline.bold()).accessibilityHidden(true)
                    }
                    if let feeding {
                        Reading(value: feeding.date.ago(now)).monospacedDigit()
                            .lineLimit(type.isAccessibilitySize ? nil : 1).frame(minHeight: readingHeight)
                        Text("\(feeding.date.time)  ·  \(feeding.kind.rawValue) \(feeding.summary)")
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("还没有记录").font(.custom("LXGW975YuanSC-700W", size: 28, relativeTo: .title)).padding(.vertical, 12)
                        Text("奶瓶和亲喂都会记在这里。").font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline))
                    }
                }
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, type >= .xxLarge ? 72 : 40)
                .background(alignment: .bottom) { Hills(onFeedingCard: true).frame(height: 72) }
                .page(.feedingCard).contentShape(Rectangle())
            }.accessibilityElement(children: .combine).accessibilityHint("查看喂养历史")
            layout {
                ForEach(kinds) { kind in
                    let last = latest.first { $0.kind == kind }
                    NavigationLink { HistoryView(category: kind) } label: {
                        let title = HStack(spacing: 4) {
                            Text("上次" + kind.rawValue).font(.custom("LXGW975YuanSC-700W", size: 13, relativeTo: .footnote))
                            Chevron()
                        }.foregroundStyle(Color.sub)
                        let value = VStack(alignment: .leading, spacing: 4) {
                            if let last {
                                Text(reading(last)).font(.system(.headline, design: .rounded, weight: .bold))
                                    .lineLimit(rows || kind == .sleep ? nil : 1).minimumScaleFactor(0.75)
                                let detail = caption(last)
                                ViewThatFits(in: .horizontal) {
                                    Text(detail).fixedSize()
                                    Text(kind == .stool && !rows ? last.date.time : detail)
                                }.font(.caption).monospacedDigit().foregroundStyle(Color.sub).accessibilityLabel(detail)
                            } else {
                                Text("未记录").font(.custom("LXGW975YuanSC-400W", size: 16, relativeTo: .callout)).foregroundStyle(Color.sub)
                            }
                        }
                        ViewThatFits(in: .horizontal) {
                            if rows { HStack(spacing: 16) { title.fixedSize(); value.fixedSize() } }
                            VStack(alignment: .leading, spacing: 4) { title; value }
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.accessibilityElement(children: .combine).accessibilityHint("查看" + kind.categoryName + "历史")
                }
            }.padding(.horizontal, 16).padding(.vertical, compact ? 12 : 16).page()
        }
    }

    private func reading(_ item: CareLog) -> String {
        switch item.kind {
        case .weight: item.summary
        case .sleep: item.moment.day + " " + item.moment.time
        default: item.date.ago(now).replacingOccurrences(of: " ", with: "")
        }
    }
    private func caption(_ item: CareLog) -> String {
        switch item.kind {
        case .weight: item.date.day + " " + item.date.time + " 测量"
        case .sleep: "睡了 " + item.summary
        default: item.date.time + (item.detail.isEmpty ? "" : " · " + item.detail)
        }
    }
}

struct DayPicker: View {
    @Environment(\.dismiss) var dismiss
    @State var day: Date
    var choose: (Date) -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("日期", selection: $day, in: ...Date.now, displayedComponents: .date)
                    .datePickerStyle(.graphical).padding().page().padding(20)
            }.background(Color.paper).navigationTitle("选择日期").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("查看") { choose(day); dismiss() } }
                }
        }.presentationDetents([.height(490), .large])
    }
}
