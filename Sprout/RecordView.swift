import SwiftUI

struct RecordView: View {
    let profile: BabyProfile
    @Environment(SproutStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                let events = store.book.logs.filter { $0.matches(interval) }
                let compact = geo.size.height < 700
                ScrollView {
                    VStack(spacing: 0) {
                        MeadowHeader(profile: profile, now: now, topInset: geo.safeAreaInsets.top)
                        VStack(alignment: .leading, spacing: compact ? 16 : 20) {
                            VStack(spacing: 0) {
                                if store.needsLogin {
                                    Button { resume = true } label: { syncLabel }
                                        .sheet(isPresented: $resume) { AccountView(flow: .resume) }
                                } else if store.book.sync.familyID != nil {
                                    NavigationLink { AccountSettingsView() } label: { syncLabel }
                                }
                                LatestPage(now: now)
                            }.buttonStyle(Press()).page()
                            if let start = store.book.timer {
                                Button { endingSleep = true } label: {
                                    HStack(spacing: 10) {
                                        if !type.isAccessibilitySize { LogKind.sleep.art(36) }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("睡眠计时").font(.subheadline.weight(.medium))
                                            Text(start, style: .timer).font(.system(.title3, design: .rounded, weight: .bold))
                                                .monospacedDigit().minimumScaleFactor(0.75)
                                        }
                                        Spacer(minLength: 0)
                                        Text("结束").font(.subheadline.bold())
                                            .padding(.horizontal, 14).padding(.vertical, 7).background(.white, in: Capsule())
                                    }.padding(.horizontal, 16).padding(.vertical, 10)
                                        .background(LogKind.sleep.wash, in: RoundedRectangle(cornerRadius: 20))
                                }.buttonStyle(Press())
                            }
                            VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                                Text("记一笔").heading().accessibilityAddTraits(.isHeader)
                                let columns = type.isAccessibilitySize ? 2 : type >= .xxLarge ? 3 : 5
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 12) {
                                    ForEach(LogKind.allCases) { kind in
                                        Button(kind.rawValue) { compose = kind }
                                            .buttonStyle(Stamp(kind: kind))
                                            .accessibilityLabel("记录" + kind.rawValue)
                                    }
                                }
                            }
                            VStack(spacing: 4) {
                                diaryHeader(day)
                                ZStack(alignment: .top) {
                                    diary(events, day: day)
                                        .id(interval.start)
                                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                                }.animation(reduceMotion ? nil : SproutMotion.content, value: selected)
                            }
                        }.padding(.horizontal, compact ? 16 : 20).padding(.bottom, 28)
                    }
                }.ignoresSafeArea(edges: .top)
            }
        }
        .background(Color.paper).foregroundStyle(Color.ink).toolbar(.hidden, for: .navigationBar)
        .sheet(item: $compose) { kind in
            LogEditor(kind: kind, day: selected)
        }
        .sheet(isPresented: $endingSleep) { LogEditor(kind: .sleep) }
        .sheet(isPresented: $calendar) {
            DayPicker(day: selected ?? .now) { selected = Calendar.current.isDateInToday($0) ? nil : $0 }
        }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("-bottle") { compose = .bottle } }
        #endif
    }

    private var syncLabel: some View {
        HStack {
            Label(store.syncSummary, systemImage: store.book.sync.familyKind == .personal ? "icloud" : "person.2.fill")
            Spacer(minLength: 4)
            Chevron()
        }
        .font(.footnote.weight(.medium)).foregroundStyle(Color.leaf)
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 44).contentShape(Rectangle())
        .overlay(alignment: .bottom) { Color.rule.frame(height: 1).padding(.horizontal, 16) }
    }

    private func diaryHeader(_ day: Date) -> some View {
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        let sameYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        return layout {
            Text(selected == nil || Calendar.current.isDateInYesterday(day) ? day.day + "记录" : "当日记录")
                .heading().accessibilityAddTraits(.isHeader)
            if !stacked { Spacer(minLength: 0) }
            if selected != nil {
                Button { selected = nil } label: {
                    Text("今天").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel("回到今天")
            }
            Button { calendar = true } label: {
                Label(day.label(sameYear ? "M月d日" : "yyyy/M/d"), systemImage: "calendar")
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.wash, in: RoundedRectangle(cornerRadius: 16))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("选择日期，" + day.day)
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.leaf).buttonStyle(Press())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func diary(_ events: [CareLog], day: Date) -> some View {
        if events.isEmpty {
            VStack(spacing: 8) {
                Text(day.day + "还没有记录").font(.headline)
                Text("点上面的图标，记下第一笔吧。").font(.subheadline).foregroundStyle(Color.sub)
            }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(24).page()
        } else {
            LazyVStack(spacing: 0) {
                ForEach(events) { log in
                    LogRow(log: log, date: false)
                    if log.id != events.last?.id { Divider().padding(.leading, type >= .xxLarge ? 0 : 58) }
                }
            }.padding(.horizontal, 16).page()
        }
    }
}

private struct Stamp: ButtonStyle {
    let kind: LogKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return VStack(spacing: 6) {
            kind.art(44)
                .scaleEffect(pressed && !reduceMotion ? 0.88 : 1)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background(kind.wash, in: RoundedRectangle(cornerRadius: 20))
                .brightness(pressed ? -0.07 : 0)
                .scaleEffect(pressed && !reduceMotion ? 0.96 : 1)
                .animation(reduceMotion ? nil : pressed ? SproutMotion.press : SproutMotion.stampRelease, value: pressed)
            configuration.label.font(.subheadline.weight(.medium))
        }.contentShape(Rectangle())
    }
}

private struct LatestPage: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var readingHeight = 46
    let now: Date

    var body: some View {
        let columns = type >= .xxLarge ? 1 : 2
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            let kinds: [LogKind] = [.bottle, .sleep, .stool, .weight]
            ForEach(0..<(4 / columns), id: \.self) { row in
                if row > 0 { Color.rule.frame(height: 1).padding(.horizontal, 16).gridCellColumns(columns * 2 - 1) }
                GridRow(alignment: .top) {
                    ForEach(0..<columns, id: \.self) { column in
                        if column > 0 { Color.rule.frame(width: 1).padding(.vertical, 13).gridCellUnsizedAxes(.vertical) }
                        let kind = kinds[row * columns + column]
                        let last = store.book.logs.first { $0.kind.category == kind }
                        NavigationLink { HistoryView(category: kind) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    (last?.kind ?? kind).art(22)
                                    Text("上次" + kind.categoryName).font(.subheadline.weight(.medium))
                                    Spacer(minLength: 1)
                                    Chevron()
                                }
                                if let last {
                                    let value = reading(last)
                                    let detail = caption(last)
                                    Text(value).font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                                        .lineLimit(type.isAccessibilitySize || last.kind == .sleep ? nil : 1)
                                        .minimumScaleFactor(0.75)
                                        .contentTransition(.numericText())
                                        .animation(reduceMotion ? nil : SproutMotion.content, value: value)
                                    ViewThatFits(in: .horizontal) {
                                        if last.kind == .stool { Text(detail).fixedSize() }
                                        Text(last.kind == .stool ? last.date.time : detail)
                                    }
                                    .foregroundStyle(Color.sub).font(.footnote).monospacedDigit()
                                    .accessibilityLabel(detail)
                                } else {
                                    Text("还没有记录").foregroundStyle(Color.sub).font(.body).frame(minHeight: readingHeight)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }.accessibilityElement(children: .combine).accessibilityHint("查看" + kind.categoryName + "历史")
                    }
                }
            }
        }
    }
    private func reading(_ item: CareLog) -> String {
        switch item.kind {
        case .weight: item.summary
        case .sleep: item.moment.day + " " + item.moment.time
        default: item.date.ago(now)
        }
    }
    private func caption(_ item: CareLog) -> String {
        switch item.kind {
        case .weight: item.date.day + " " + item.date.time + " 测量"
        case .stool: item.date.time + (item.detail.isEmpty ? "" : " · " + item.detail)
        case .sleep: "睡了 " + item.summary
        default: item.date.time + " · " + item.kind.rawValue + " " + item.summary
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
                    .datePickerStyle(.graphical).padding()
            }.navigationTitle("选择日期").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("查看") { choose(day); dismiss() } }
                }
        }.presentationDetents([.height(470), .large])
    }
}
