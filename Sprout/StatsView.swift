import SwiftUI

struct StatsView: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var days = 7
    @State private var compose: LogKind?

    var body: some View {
        let interval = period(days)
        let logs = store.book.logs.filter { $0.matches(interval) }
        let sleep = logs.filter { $0.kind == .sleep }
        let weights = logs.filter { $0.kind == .weight }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("统计时间", selection: $days) {
                    Text("最近 7 天").tag(7); Text("最近 30 天").tag(30); Text("全部").tag(0)
                }.pickerStyle(.segmented)
                Text("只统计已记录的事件，未记录不等于没有发生。")
                    .font(.footnote).foregroundStyle(Color.sub)
                section("喂养") {
                    ForEach([LogKind.bottle, .nurse]) { kind in
                        let items = logs.filter { $0.kind == kind }
                        let sum = Int(items.compactMap(\.value).reduce(0, +))
                        row(kind, kind == .bottle ? "已记录瓶喂量" : "亲喂", items.isEmpty ? nil : "\(sum) \(kind.unit) · \(items.count) 次")
                        if kind == .bottle { Divider() }
                    }
                }
                section("睡眠") {
                    let disputed = store.book.disputedSleepIDs
                    let eligible = sleep.filter { !disputed.contains($0.id) }
                    let seconds = SleepStats.totalSeconds(eligible, in: interval)
                    let starts = SleepStats.sleepCount(eligible, in: interval)
                    row(.sleep, "总时长", eligible.isEmpty ? nil : minutesText(Int(seconds / 60)) + " · \(starts) 次")
                    if eligible.count != sleep.count { Text("有待核对的计时，未计入统计。").font(.footnote) }
                    let overlaps = eligible.overlappingIDs
                    if !overlaps.isEmpty {
                        Divider()
                        Text("有 \(overlaps.count) 条睡眠记录时间重叠，重叠时段未计入统计。")
                            .font(.footnote).foregroundStyle(Color.sub).padding(.vertical, 6)
                    }
                    if !eligible.isEmpty {
                        Divider()
                        DisclosureGroup("每天睡了多久") {
                            let daily = SleepStats.dailySeconds(eligible, in: interval)
                            ForEach(daily.keys.sorted(by: >), id: \.self) { date in
                                LabeledContent(date.label("M月d日"), value: minutesText(daily[date]! / 60)).padding(.vertical, 6)
                            }
                            Text("跨夜按天拆分，次数只算在开始那天。重叠时段未计入。未列出的日期未记录。")
                                .font(.footnote).foregroundStyle(Color.sub)
                        }.font(.subheadline).padding(.vertical, 10)
                    }
                }
                section("体重变化") {
                    if let last = weights.first {
                        NavigationLink { DetailView(id: last.id) } label: {
                            HStack {
                                LogKind.weight.art(44)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(last.summary).font(.title2.bold())
                                    Text(last.date.label("M月d日 HH:mm")).font(.footnote).foregroundStyle(Color.sub)
                                }
                                Spacer()
                                if weights.count > 1, let a = last.value, let b = weights[1].value {
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text(String(format: "%+.2f kg", a - b)).font(.headline)
                                        Text("较上次").font(.footnote).foregroundStyle(Color.sub)
                                    }
                                }
                                Chevron()
                            }.padding(.vertical, 12).contentShape(Rectangle())
                        }.buttonStyle(Press())
                        if weights.count == 1 { Text("目前只有一次测量").font(.subheadline) }
                        else {
                            Divider()
                            ForEach(weights.dropFirst().prefix(3)) { item in LogRow(log: item, date: true) }
                        }
                        NavigationLink("查看测量记录") { HistoryView(category: .weight, range: days) }.frame(minHeight: 44)
                        Text("仅记录测量值，不提供健康判断。").font(.footnote).foregroundStyle(Color.sub)
                    } else { row(.weight, "测量值", nil) }
                }
            }.padding(20)
        }.background(Color.paper).navigationTitle("统计").foregroundStyle(Color.ink)
            .sheet(item: $compose) { LogEditor(kind: $0) }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).heading()
            VStack(alignment: .leading, spacing: 3, content: content)
                .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).page()
        }
    }

    @ViewBuilder private func row(_ kind: LogKind, _ name: String, _ value: String?) -> some View {
        if let value {
            NavigationLink {
                HistoryView(category: kind.category, range: days, feeding: kind.category == .bottle ? kind : nil)
            } label: {
                HStack(spacing: 10) {
                    kind.art(36)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.footnote).foregroundStyle(Color.sub)
                        Text(value).font(.headline).monospacedDigit()
                            .contentTransition(.opacity)
                            .animation(reduceMotion ? nil : SproutMotion.content, value: days)
                    }
                    Spacer(); Chevron()
                }.padding(.vertical, 10).contentShape(Rectangle())
            }.buttonStyle(Press())
        } else {
            HStack {
                kind.art(36); Text(kind.rawValue); Text("未记录").foregroundStyle(Color.sub)
                Spacer(); Button("去记录") { compose = kind }.frame(minHeight: 44)
            }.font(.subheadline)
        }
    }
}
