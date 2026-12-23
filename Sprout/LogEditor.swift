import SwiftUI

struct LogEditor: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var log: CareLog
    @State private var number: String
    @State private var manual = false
    @State private var dirty = false
    @State private var discard = false
    @State private var failed = false
    @State private var saving = false
    @State private var cancelTimer = false
    @State private var error = ""
    @FocusState private var keyboard: Bool
    let editing: Bool
    private var kind: LogKind { log.kind }
    private var timer: Date? { kind == .sleep && !editing && !manual ? store.book.timer : nil }
    private var timed: Bool { kind == .sleep && !manual && !editing }

    init(kind: LogKind, day: Date? = nil, original: CareLog? = nil, copy: Bool = false) {
        let now = Date.now
        let target = day.flatMap { Calendar.current.date(bySettingHour: Calendar.current.component(.hour, from: now), minute: Calendar.current.component(.minute, from: now), second: 0, of: $0) } ?? now
        var draft = original ?? CareLog(kind: kind, date: target)
        if copy { draft.id = UUID(); draft.date = now; draft.created = now; draft.timeZone = TimeZone.current.identifier }
        if kind == .sleep, original == nil || copy {
            draft.end = target
            draft.date = target.addingTimeInterval(-(original.map { $0.moment.timeIntervalSince($0.date) } ?? 3600))
        }
        editing = original != nil && !copy
        _manual = State(initialValue: original != nil || day != nil)
        _log = State(initialValue: draft)
        _number = State(initialValue: draft.number)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if kind == .sleep { sleepFields }
                    else {
                        if kind != .stool { amountFields }
                        DatePicker(kind == .nurse ? "开始时间" : kind == .weight ? "测量时间" : "发生时间", selection: $log.date, in: ...Date.now)
                            .padding(14).page(18)
                        switch kind {
                        case .bottle: choices(["母乳", "配方奶", "混合"], title: "奶液类型")
                        case .nurse: choices(["左侧", "右侧", "双侧"], title: "亲喂侧别")
                        case .stool:
                            DisclosureGroup("补充详情（选填）") {
                                TextField("颜色、性状、量", text: $log.detail).padding(.top, 12)
                            }.padding(16).page(18)
                        default: EmptyView()
                        }
                    }
                    if !timed || timer != nil {
                        TextField("备注（选填）", text: $log.note, axis: .vertical).lineLimit(1...4).padding(16).page(18)
                    }
                    if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout) }
                }.padding(20)
            }
            .scrollDismissesKeyboard(.interactively).background(Color.paper)
            .safeAreaInset(edge: .bottom) {
                Button { submit() } label: {
                    Text(timed ? (timer == nil ? "开始计时" : "结束并保存") : (editing ? "保存修改" : "保存记录")).primaryAction()
                }.buttonStyle(Press()).disabled(saving).padding(.horizontal, 20).padding(.vertical, 10).background(Color.paper)
            }
            .navigationTitle((editing ? "编辑" : "记录") + kind.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { if dirty { discard = true } else { dismiss() } } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成") { keyboard = false } }
            }
            .confirmationDialog("放弃这次更改？", isPresented: $discard, titleVisibility: .visible) {
                Button("放弃更改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }.saveAlert($failed)
        }
        .onChange(of: log) { dirty = true; error = "" }
        .onChange(of: number) { dirty = true; error = "" }
        .interactiveDismissDisabled(dirty)
        .presentationDetents([.height(kind == .stool ? 425 : 572), .large]).presentationDragIndicator(.visible)
    }

    private var amountFields: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                kind.art(50).padding(6).background(kind.wash, in: RoundedRectangle(cornerRadius: 18))
                TextField("输入" + (kind == .bottle ? "奶量" : kind == .weight ? "体重" : "时长"), text: $number)
                    .keyboardType(kind == .weight ? .decimalPad : .numberPad).focused($keyboard)
                    .font(.title.bold()).monospacedDigit().multilineTextAlignment(.trailing).minimumScaleFactor(0.65)
                Text(kind.unit).font(.headline).foregroundStyle(Color.sub)
            }
            if kind != .weight {
                HStack {
                    ForEach(kind == .bottle ? [60, 90, 120, 150] : [5, 10, 15, 20], id: \.self) { n in
                        Button { number = String(n); keyboard = false } label: {
                            Text(String(n)).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(number == String(n) ? .white : Color.leaf)
                                .background(number == String(n) ? Color.leaf : Color.wash, in: RoundedRectangle(cornerRadius: 12))
                        }.accessibilityLabel("\(n) " + kind.unit)
                    }
                }
            }
        }.padding(16).page(18)
    }

    private func choices(_ options: [String], title: String) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(Color.sub)
            Spacer()
            ForEach(options, id: \.self) { item in
                Button { log.detail = log.detail == item ? "" : item } label: {
                    Text(item).font(.subheadline.weight(.medium)).padding(.horizontal, 9).frame(minHeight: 44)
                        .background(log.detail == item ? Color.wash : .clear, in: Capsule())
                }.accessibilityAddTraits(log.detail == item ? .isSelected : [])
            }
        }.padding(10).page(18)
    }

    @ViewBuilder private var sleepFields: some View {
        if !editing {
            Picker("方式", selection: $manual) {
                Text("睡眠计时").tag(false); Text("手动补录").tag(true)
            }.pickerStyle(.segmented)
        }
        if timed {
            LogKind.sleep.art(78).padding(.top)
            if let timer {
                Text(timer, style: .timer).font(.largeTitle.bold()).monospacedDigit()
                Text("从 \(timer.day) \(timer.time) 开始").foregroundStyle(Color.sub)
                Button("取消这次计时", role: .destructive) { cancelTimer = true }.frame(minHeight: 44)
                    .confirmationDialog("取消后不会生成睡眠记录", isPresented: $cancelTimer, titleVisibility: .visible) {
                        Button("取消计时", role: .destructive) {
                            do { try store.save { $0.timer = nil }; dismiss() } catch { failed = true }
                        }
                        Button("继续计时", role: .cancel) {}
                    }
            } else { Text("离开页面后，计时会继续。").foregroundStyle(Color.sub) }
        } else {
            VStack(spacing: 16) {
                DatePicker("开始", selection: $log.date, in: ...Date.now)
                Divider()
                DatePicker("结束", selection: Binding(get: { log.moment }, set: { log.end = $0 }), in: ...Date.now)
                if log.moment > log.date { Text(log.summary).font(.title2.bold()).foregroundStyle(Color.leaf) }
            }.padding(16).page(18)
        }
    }

    private func submit() {
        guard !saving else { return }
        var entry = log
        if kind == .bottle || kind == .nurse || kind == .weight {
            let raw = number.replacingOccurrences(of: ",", with: ".")
            let limit = kind == .bottle ? 2000.0 : kind == .weight ? 100 : 1440
            guard let value = Double(raw), value > 0, value <= limit,
                  raw.allSatisfy({ $0.isNumber || (kind == .weight && $0 == ".") }),
                  !raw.contains(".") || raw.split(separator: ".", omittingEmptySubsequences: false).last!.count <= 2 else {
                error = "请输入大于 0 且不超过 \(Int(limit)) \(kind.unit) 的" + (kind == .weight ? "数值，最多两位小数。" : "整数。")
                return
            }
            entry.value = value
        }
        let start = timed && timer == nil
        if let timer { entry.date = timer; entry.end = .now }
        if kind == .sleep && !start && entry.moment <= entry.date { error = "结束时间要晚于开始时间。"; return }
        saving = true
        do {
            try store.save { book in
                if start { book.timer = .now }
                else {
                    if timed { book.timer = nil }
                    book.put(entry)
                }
            }
            store.notice = start ? "计时已开始" : editing ? "已更新" : "已记录 · " + kind.rawValue
            dismiss()
        } catch { saving = false; failed = true }
    }
}
