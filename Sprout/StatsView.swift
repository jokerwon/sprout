import Charts
import SwiftUI

struct StatsView: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @State private var days = 7
    @State private var selection: LogKind?
    @State private var compose: LogKind?

    private let metrics: [LogKind] = [.bottle, .nurse, .sleep, .weight]

    var body: some View {
        let interval = period(days)
        let logs = Dictionary(grouping: store.book.logs.filter { $0.matches(interval) }, by: \.kind)
        let disputed = store.book.disputedSleepIDs
        let sleep = (logs[.sleep] ?? []).filter { !disputed.contains($0.id) }
        let daily = SleepStats.dailySeconds(sleep, in: interval)
        let active = selection ?? metrics.first { logs[$0] != nil } ?? .bottle
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("统计").pageTitle()
                Segments(selection: $days, options: [(7, "最近 7 天"), (30, "最近 30 天"), (0, "全部")])
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: type.isAccessibilitySize ? 2 : 4)) {
                    ForEach(metrics) { kind in
                        Button { selection = kind } label: {
                            VStack(spacing: 6) {
                                kind.art(52).overlay { if kind == active { Circle().stroke(Color.ink, lineWidth: 2) } }
                                Text(kind.rawValue).font(.custom(active == kind ? "LXGW975YuanSC-700W" : "LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline))
                            }.frame(maxWidth: .infinity).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active == kind ? .isSelected : [])
                    }
                }
                trend(active, logs: active == .sleep ? sleep : logs[active] ?? [], daily: daily, interval: interval)
                    .padding(20).page()
                Text("只统计已记录的事件，未记录不等于没有发生。")
                    .font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub)
                Text("记录总览").heading()
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(metrics) { kind in
                        let items = kind == .sleep ? sleep : logs[kind] ?? []
                        if items.isEmpty {
                            addRow(kind)
                        } else if kind == .weight, let last = items.first {
                            weightRows(last, items: items)
                        } else {
                            let count = kind == .sleep ? SleepStats.sleepCount(items, in: interval) : items.count
                            NavigationLink {
                                HistoryView(category: kind.category, range: days, feeding: kind.category == .bottle ? kind : nil)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(kind.rawValue).font(.custom("LXGW975YuanSC-700W", size: 17, relativeTo: .headline))
                                        Text("\(count) 次").font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub)
                                    }
                                    Spacer()
                                    Text(total(kind, items, interval)).font(.headline).multilineTextAlignment(.trailing)
                                    Chevron()
                                }.padding(.vertical, 14).contentShape(Rectangle())
                            }.buttonStyle(Press())
                        }
                        if kind == .sleep {
                            sleepNotes(sleep, disputed: sleep.count != (logs[.sleep]?.count ?? 0), daily: daily)
                        }
                    }
                }.padding(.horizontal, 18).padding(.vertical, 6).page()
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 44)
        }
        .background(Color.paper).toolbar(.hidden, for: .navigationBar)
        .foregroundStyle(Color.ink)
        .sheet(item: $compose) { LogEditor(kind: $0) }
    }

    @ViewBuilder private func trend(_ kind: LogKind, logs: [CareLog], daily: [Date: Int], interval: DateInterval) -> some View {
        if let latest = logs.first, kind != .sleep || !daily.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(kind == .weight ? "最近体重" : kind == .bottle ? "累计瓶喂量" : "累计\(kind.rawValue)时长")
                    Spacer()
                    Text(kind == .weight ? latest.date.label("M月d日 HH:mm") : "共 \(logs.count) 条记录")
                }.font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline)).foregroundStyle(Color.sub)
                Reading(value: kind == .weight ? latest.summary : total(kind, logs, interval))
                Group {
                    if kind == .weight {
                        weightChart(logs, interval: interval)
                    } else {
                        dailyChart(kind, logs: logs, daily: daily, interval: interval)
                    }
                }.font(.system(.body, design: .rounded)).frame(height: 156).padding(.top, 4)
            }
        } else {
            VStack(spacing: 14) {
                Text("这段时间暂无可统计的\(kind.rawValue)记录").foregroundStyle(Color.sub)
                Sunrise().frame(width: 96, height: 48)
                Button { compose = kind } label: { Text("记录\(kind.rawValue)").primaryAction() }.buttonStyle(Press())
            }.frame(maxWidth: .infinity, minHeight: 210)
        }
    }

    private func dailyChart(_ kind: LogKind, logs: [CareLog], daily: [Date: Int], interval: DateInterval) -> some View {
        let cal = Calendar.current
        var values = [Date: Double]()
        if kind == .sleep {
            for (date, seconds) in daily {
                values[cal.startOfDay(for: date), default: 0] += Double(seconds) / 3600
            }
        } else {
            for log in logs {
                values[cal.startOfDay(for: log.date), default: 0] += log.value ?? 0
            }
        }
        let first = days == 0 ? values.keys.min() ?? interval.end : interval.start
        let span = max(1, cal.dateComponents([.day], from: first, to: interval.end).day ?? 1)
        let step = max(1, Int(ceil(Double(span) / 42)))
        var buckets = [Int: Double]()
        for (date, value) in values {
            let index = cal.dateComponents([.day], from: first, to: date).day! / step
            buckets[index, default: 0] += value
        }
        let count = (span + step - 1) / step
        let slots = (0..<count).map { String($0) }
        let tickCount = type.isAccessibilitySize ? 2 : (type >= .xLarge ? 4 : (count <= 7 ? 7 : 5))
        let ticks = count <= tickCount ? slots : (0..<tickCount).map { slots[$0 * (count - 1) / (tickCount - 1)] }
        let unit = kind == .sleep ? "小时" : kind.unit
        let latest = buckets.keys.max()
        return VStack(alignment: .leading, spacing: 8) {
            Text(step == 1 ? "每日\(kind == .bottle ? "瓶喂量" : kind.rawValue + "时长") · \(unit)" : "每 \(step) 天合计 · \(unit)")
                .font(.custom("LXGW975YuanSC-400W", size: 12, relativeTo: .caption)).foregroundStyle(Color.sub)
            Chart(buckets.keys.sorted(), id: \.self) { index in
                BarMark(x: .value("日期", String(index)), y: .value(unit, buckets[index]!), width: count <= 7 ? .fixed(16) : .ratio(0.62))
                    .cornerRadius(12).foregroundStyle(index == latest ? Color.chartHighlight : Color.chartBar)
                    .accessibilityLabel(cal.date(byAdding: .day, value: index * step, to: first)!.day)
                    .accessibilityValue("\(buckets[index]!.formatted(.number.precision(.fractionLength(0...2)))) \(unit)")
            }
            .chartXScale(domain: slots)
            .chartXAxis {
                AxisMarks(values: ticks) { mark in
                    if let slot = mark.as(String.self), let i = Int(slot), let date = cal.date(byAdding: .day, value: i * step, to: first) {
                        AxisValueLabel(anchor: .top) { Text(date.label(span > 365 ? "yy/M" : "M/d")).fixedSize() }
                            .foregroundStyle(Color.sub)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(Color.paper)
                    AxisValueLabel().foregroundStyle(Color.sub)
                }
            }
        }
    }

    private func weightChart(_ logs: [CareLog], interval: DateInterval) -> some View {
        let start = days == 0 ? Calendar.current.startOfDay(for: logs.last!.date) : interval.start
        let span = Calendar.current.dateComponents([.day], from: start, to: interval.end).day ?? 0
        let format = span > 365 ? "yy/M" : span <= 2 ? "HH:mm" : "M/d"
        return Chart(logs.reversed()) { log in
            if let value = log.value {
                LineMark(x: .value("测量时间", log.date), y: .value("kg", value))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                PointMark(x: .value("测量时间", log.date), y: .value("kg", value))
                    .symbolSize(70)
            }
        }
        .foregroundStyle(Color.chartHighlight)
        .chartXScale(domain: start...interval.end)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { mark in
                if let date = mark.as(Date.self) {
                    AxisValueLabel { Text(date.label(format)).fixedSize() }
                        .foregroundStyle(Color.sub)
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Color.paper)
                AxisValueLabel().foregroundStyle(Color.sub)
            }
        }
        .chartYAxisLabel { Text("kg").foregroundStyle(Color.sub) }
    }

    private func total(_ kind: LogKind, _ items: [CareLog], _ interval: DateInterval) -> String {
        if kind == .sleep { return minutesText(Int(SleepStats.totalSeconds(items, in: interval) / 60)) }
        return "\(Int(items.reduce(0) { $0 + ($1.value ?? 0) })) \(kind.unit)"
    }

    private func addRow(_ kind: LogKind) -> some View {
        HStack {
            Text(kind.rawValue).font(.custom("LXGW975YuanSC-700W", size: 17, relativeTo: .headline))
            Text("未记录").foregroundStyle(Color.sub)
            Spacer()
            Button("去记录") { compose = kind }.frame(minHeight: 44).foregroundStyle(Color.ink)
        }.font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline)).padding(.vertical, 6)
    }

    @ViewBuilder private func sleepNotes(_ sleep: [CareLog], disputed: Bool, daily: [Date: Int]) -> some View {
        let overlaps = sleep.overlappingIDs
        VStack(alignment: .leading, spacing: 8) {
            if disputed { Text("有待核对的计时，未计入统计。") }
            if !overlaps.isEmpty { Text("有 \(overlaps.count) 条睡眠记录时间重叠，重叠时段未计入统计。") }
            if !daily.isEmpty {
                DisclosureGroup("每天睡了多久") {
                    ForEach(daily.keys.sorted(by: >), id: \.self) { date in
                        LabeledContent(date.day, value: minutesText(daily[date]! / 60)).padding(.vertical, 6)
                    }
                    Text("跨夜按天拆分，次数只算在开始那天。未列出的日期未记录。")
                }.font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline)).padding(.bottom, 12)
            }
        }.font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub)
    }

    @ViewBuilder private func weightRows(_ last: CareLog, items: [CareLog]) -> some View {
        NavigationLink { DetailView(id: last.id) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("最近体重").font(.custom("LXGW975YuanSC-700W", size: 17, relativeTo: .headline))
                    Text(last.date.label("M月d日 HH:mm")).font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(last.summary).font(.headline)
                    if items.count > 1, let a = last.value, let b = items[1].value {
                        Text("较上次 " + String(format: "%+.2f kg", a - b)).font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub)
                    }
                }
                Chevron()
            }.padding(.vertical, 14).contentShape(Rectangle())
        }.buttonStyle(Press())
        if items.count == 1 { Text("目前只有一次测量").font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline)) }
        ForEach(items.dropFirst().prefix(3)) { item in
            NavigationLink { DetailView(id: item.id, showHistory: false) } label: {
                HStack {
                    Text("\(item.date.day) \(item.date.time)").foregroundStyle(Color.sub)
                    Spacer()
                    Text(item.summary)
                    Chevron()
                }.font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(Press())
        }
        NavigationLink("查看测量记录") { HistoryView(category: .weight, range: days) }
            .frame(minHeight: 44).foregroundStyle(Color.ink)
        Text("仅记录测量值，不提供健康判断。").font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub)
    }
}
