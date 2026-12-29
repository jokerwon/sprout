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
                            VStack(spacing: 6) {
                                diaryHeader(day)
                                filters
                                diary(events, day: day)
                                    .frame(minHeight: min(reservedDiaryHeight, geo.size.height), alignment: .top)
                                    .onGeometryChange(for: CGFloat.self) { proxy in
                                        let frame = proxy.frame(in: .scrollView)
                                        let height = proxy.bounds(of: .scrollView)?.height ?? 0
                                        return max(0, min(frame.height, height - max(0, frame.minY)))
                                    } action: { visibleDiaryHeight = $0 }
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
            DayPicker(day: selected ?? .now, choose: selectDay)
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

    private func selectDay(_ date: Date) {
        // 列表缩短时保留已露出的空间，避免翻日和筛选按钮从指下滑走。
        reservedDiaryHeight = visibleDiaryHeight
        selected = Calendar.current.isDateInToday(date) ? nil : date
    }

    private func diaryHeader(_ day: Date) -> some View {
        let sameYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        let title = Text(selected == nil || Calendar.current.isDateInYesterday(day) ? day.day + "记录" : "当日记录")
            .heading().accessibilityAddTraits(.isHeader)
        let dates = HStack(spacing: 0) {
            dayButton(-1, from: day)
            Button { calendar = true } label: {
                Label(day.label(sameYear ? "MM月dd日" : "yyyy/MM/dd"), systemImage: "calendar")
                    .monospacedDigit().fixedSize().padding(.horizontal, 8).padding(.vertical, 7)
                    .background(Color.wash, in: RoundedRectangle(cornerRadius: 16))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("选择日期，" + day.day)
            dayButton(1, from: day).disabled(selected == nil).opacity(selected == nil ? 0.3 : 1)
        }.dynamicTypeSize(...DynamicTypeSize.xxxLarge).fixedSize(horizontal: true, vertical: false)
        let today = Button { selectDay(.now) } label: {
            Text("今天").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel("回到今天").disabled(selected == nil).opacity(selected == nil ? 0 : 1)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                title
                Spacer(minLength: 4)
                today
                dates
            }
            VStack(spacing: 0) {
                HStack { title; Spacer(); today }
                dates
            }
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.leaf).buttonStyle(Press())
    }

    private func dayButton(_ offset: Int, from day: Date) -> some View {
        Button {
            selectDay(Calendar.current.date(byAdding: .day, value: offset, to: day)!)
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(offset < 0 ? "前一天" : "后一天")
    }

    @ViewBuilder private var filterOptions: some View {
        filterButton(nil)
        ForEach(LogKind.allCases) { filterButton($0) }
    }

    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) { filterOptions }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: type.isAccessibilitySize ? 2 : 3), spacing: 0) {
                filterOptions
            }
        }
    }

    private func filterButton(_ kind: LogKind?) -> some View {
        let active = filter == kind
        return Button {
            reservedDiaryHeight = visibleDiaryHeight
            filter = kind
        } label: {
            Text(kind?.rawValue ?? "全部").font(.subheadline.weight(active ? .semibold : .regular))
                .fixedSize().padding(.horizontal, 7).padding(.vertical, 6)
                .frame(minWidth: 44, maxWidth: .infinity)
                .foregroundStyle(active ? .white : Color.ink)
                .background(active ? Color.leaf : .clear, in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private func diary(_ events: [CareLog], day: Date) -> some View {
        if events.isEmpty {
            VStack(spacing: 8) {
                Text(day.day + "还没有" + (filter?.rawValue ?? "") + "记录").font(.headline)
                if let filter {
                    Button { compose = filter } label: {
                        Label("添加" + filter.rawValue + "记录", systemImage: "plus")
                            .font(.subheadline.bold()).foregroundStyle(Color.leaf)
                            .padding(.horizontal, 16).frame(minHeight: 44).background(Color.wash, in: Capsule())
                    }.buttonStyle(Press())
                } else {
                    Text("点上面的图标，记下第一笔吧。").font(.subheadline).foregroundStyle(Color.sub)
                }
            }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(24).page()
        } else {
            VStack(spacing: 0) {
                ForEach(events) { log in
                    NavigationLink { DetailView(id: log.id) } label: {
                        timelineRow(log, day: day, first: log.id == events.first?.id, last: log.id == events.last?.id)
                    }.buttonStyle(Press()).accessibilityElement(children: .combine)
                }
            }.padding(.horizontal, 14).padding(.vertical, 4).page()
        }
    }

    private func timelineRow(_ log: CareLog, day: Date, first: Bool, last: Bool) -> some View {
        let stacked = type >= .xxLarge
        let time = Text(log.date.time).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
        return HStack(spacing: 10) {
            if !stacked { time.frame(minWidth: 48, alignment: .trailing) }
            log.kind.art(28).padding(5).background(log.kind.wash, in: Circle())
                .frame(maxHeight: .infinity)
                .background {
                    VStack(spacing: 0) {
                        (first ? Color.clear : Color.wash)
                        (last ? Color.clear : Color.wash)
                    }.frame(width: 2)
                }
            VStack(alignment: .leading, spacing: 3) {
                if stacked { time }
                Text(log.kind.rawValue).font(.body.weight(.medium))
                if let end = log.end {
                    let startDay = Calendar.current.isDate(log.date, inSameDayAs: day) ? "" : log.date.day + "开始，"
                    let endDay = Calendar.current.isDate(end, inSameDayAs: day) ? "" : end.day + " "
                    Text(startDay + "至 " + endDay + end.time)
                        .font(.caption).foregroundStyle(Color.sub)
                } else if !log.detail.isEmpty && log.kind != .stool {
                    Text(log.detail).font(.caption).foregroundStyle(Color.sub)
                }
                if stacked { Text(log.summary).font(.subheadline.weight(.semibold)) }
            }.padding(.vertical, 12).frame(minHeight: 68)
            Spacer(minLength: 0)
            if !stacked { Text(log.summary).font(.subheadline.weight(.semibold)).monospacedDigit() }
            Chevron()
        }
        .fixedSize(horizontal: false, vertical: true).foregroundStyle(Color.ink).contentShape(Rectangle())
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
