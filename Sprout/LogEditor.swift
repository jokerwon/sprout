import SwiftUI

struct LogEditor: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var log: CareLog
    @State private var number: String
    @State private var manual = false
    @State private var dirty = false
    @State private var discard = false
    @State private var failed = false
    @State private var saving = false
    @State private var cancelTimer = false
    @State private var error = ""
    @State private var loaded = false
    @State private var openedRevision: Int?
    @State private var openedTimerID: UUID?
    @State private var stale = false
    @State private var prepared: Item?
    @FocusState private var keyboard: Bool
    let editing: Bool
    let conflict: SyncConflict?
    private var kind: LogKind { log.kind }
    private var activeTimerID: UUID? { loaded ? openedTimerID : store.book.sleepTimer?.id }
    private var timer: Date? {
        guard kind == .sleep && !editing && !manual, let id = activeTimerID else { return nil }
        return store.book.timers.first { $0.id == id && $0.endedAt == nil }?.start
    }
    private var timed: Bool { kind == .sleep && !manual && !editing }

    init(kind: LogKind, day: Date? = nil, original: CareLog? = nil, copy: Bool = false, conflict: SyncConflict? = nil) {
        let now = Date.now
        let target = day.flatMap { Calendar.current.date(bySettingHour: Calendar.current.component(.hour, from: now), minute: Calendar.current.component(.minute, from: now), second: 0, of: $0) } ?? now
        var draft = original ?? CareLog(kind: kind, date: target)
        if copy { draft.id = UUID(); draft.date = now; draft.created = now; draft.timeZone = TimeZone.current.identifier }
        if kind == .bottle, original == nil || copy, !["母乳", "配方奶", "混合"].contains(draft.detail) {
            draft.detail = UserDefaults.standard.string(forKey: "SproutLastMilk") ?? ""
        }
        if kind == .sleep, original == nil || copy {
            draft.end = target
            draft.date = target.addingTimeInterval(-(original.map { $0.moment.timeIntervalSince($0.date) } ?? 3600))
        }
        editing = original != nil && !copy
        self.conflict = conflict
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
                        LabeledContent {
                            DatePicker("", selection: $log.date, in: ...Date.now, displayedComponents: [.date, .hourAndMinute])
                                .labelsHidden()
                        } label: {
                            Text(kind == .nurse ? "开始时间" : kind == .weight ? "测量时间" : "发生时间")
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .padding(14).page()
                        switch kind {
                        case .bottle: choices(["母乳", "配方奶", "混合"], title: "奶液类型")
                        case .nurse: choices(["左侧", "右侧", "双侧"], title: "亲喂侧别")
                        case .stool:
                            DisclosureGroup("补充详情（选填）") {
                                TextField("颜色、性状、量", text: $log.detail).padding(.top, 12)
                            }.padding(16).page()
                        default: EmptyView()
                        }
                    }
                    if !timed || timer != nil {
                        TextField("备注（选填）", text: $log.note, axis: .vertical).lineLimit(1...4).padding(16).page()
                    }
                    if !error.isEmpty { Text(error).foregroundStyle(.red).font(.custom("LXGW975YuanSC-400W", size: 16, relativeTo: .callout)) }
                }.padding(20).padding(.bottom, 16).foregroundStyle(Color.ink)
            }
            .scrollDismissesKeyboard(.interactively).background(Color.paper)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button { submit() } label: {
                    Text(timed ? (activeTimerID == nil ? "开始计时" : "结束并保存") : (conflict != nil ? "保存整理" : editing ? "保存修改" : "保存记录")).primaryAction()
                }.buttonStyle(Press()).disabled(saving).bottomBar()
            }
            .navigationTitle((conflict != nil ? "整理" : editing ? "编辑" : "记录") + kind.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { if dirty { discard = true } else { dismiss() } } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成") { keyboard = false } }
            }
            .confirmationDialog("放弃这次更改？", isPresented: $discard, titleVisibility: .visible) {
                Button("放弃更改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }.saveAlert($failed)
            .alert("记录已发生变化", isPresented: $stale) {
                Button("好") {}
            } message: {
                Text(conflict != nil ? "这条记录的远端版本已在核对期间变化，本次整理没有保存。请关闭后重新打开核对。" : "这条记录已在其他设备更新或删除，本次修改没有保存。表单内容仍然保留，请关闭后重新打开核对。")
            }
            .confirmationDialog("确认保存整理结果？", isPresented: Binding(get: { prepared != nil }, set: { if !$0 { prepared = nil } }), titleVisibility: .visible) {
                Button("确认保存") {
                    guard let choice = prepared else { return }
                    prepared = nil
                    commitResolution(choice)
                }
                Button("继续整理", role: .cancel) {}
            } message: {
                Text("保存后将解决这个冲突，并把整理结果作为新版本记录。")
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            openedTimerID = kind == .sleep && !editing && !manual ? store.book.sleepTimer?.id : nil
            if let conflict { openedRevision = store.book.sync.confirmed[conflict.id]?.revision }
            else if editing { openedRevision = store.book.sync.confirmed[log.id]?.revision }
            else if kind == .sleep, !manual, let id = store.book.sleepTimer?.id {
                openedRevision = store.book.sync.confirmed[id]?.revision
            }
        }
        .onChange(of: log) { dirty = true; error = "" }
        .onChange(of: number) { dirty = true; error = "" }
        .interactiveDismissDisabled(dirty)
        .presentationDetents([.height(kind == .stool ? 425 : 572), .large]).presentationDragIndicator(.visible)
    }

    private var amountFields: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                kind.art(62)
                TextField("输入" + (kind == .bottle ? "奶量" : kind == .weight ? "体重" : "时长"), text: $number)
                    .keyboardType(kind == .weight ? .decimalPad : .numberPad).focused($keyboard)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit().multilineTextAlignment(.trailing).minimumScaleFactor(0.65)
                Text(kind.unit).font(.custom("LXGW975YuanSC-700W", size: 17, relativeTo: .headline)).foregroundStyle(Color.sub)
            }
            if kind != .weight {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: type.isAccessibilitySize ? 2 : 4)) {
                    ForEach(kind == .bottle ? [60, 90, 120, 150] : [5, 10, 15, 20], id: \.self) { n in
                        Button { number = String(n); keyboard = false } label: {
                            Text(String(n)).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(number == String(n) ? .white : Color.ink)
                                .background(number == String(n) ? Color.ink : Color.paper, in: Capsule())
                        }.accessibilityLabel("\(n) " + kind.unit)
                    }
                }
            }
        }.padding(16).page()
    }

    private func choices(_ options: [String], title: String) -> some View {
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(title).font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline)).foregroundStyle(Color.sub)
            if !stacked { Spacer(minLength: 0) }
            ForEach(options, id: \.self) { item in
                Button { log.detail = log.detail == item ? "" : item } label: {
                    Text(item).font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline)).padding(.horizontal, 9).frame(minHeight: 44)
                        .foregroundStyle(log.detail == item ? .white : Color.ink)
                        .background(log.detail == item ? Color.ink : .clear, in: Capsule())
                }.accessibilityAddTraits(log.detail == item ? .isSelected : [])
            }
        }.padding(10).page()
    }

    @ViewBuilder private var sleepFields: some View {
        if !editing {
            Segments(selection: $manual, options: [(false, "睡眠计时"), (true, "手动补录")])
        }
        if timed {
            LogKind.sleep.art(78).padding(.top)
            if let timer {
                Text(timer, style: .timer).font(.largeTitle.bold()).monospacedDigit()
                Text("从 \(timer.day) \(timer.time) 开始").foregroundStyle(Color.sub)
                Button("取消这次计时", role: .destructive) { cancelTimer = true }.frame(minHeight: 44)
                    .confirmationDialog("取消后不会生成睡眠记录", isPresented: $cancelTimer, titleVisibility: .visible) {
                        Button("取消计时", role: .destructive) {
                            guard let id = openedTimerID,
                                  store.book.timers.contains(where: { $0.id == id && $0.endedAt == nil }),
                                  store.book.sync.confirmed[id]?.revision == openedRevision,
                                  !store.book.conflicts.contains(where: { $0.id == id }) else {
                                stale = true
                                return
                            }
                            do { try store.save { try $0.finishTimer(id, log: nil) }; dismiss() } catch { failed = true }
                        }
                        Button("继续计时", role: .cancel) {}
                    }
            } else if activeTimerID != nil {
                Text("这次计时已在其他设备更新，请关闭后重新核对。").foregroundStyle(Color.sub)
            } else { Text("离开页面后，计时会继续。").foregroundStyle(Color.sub) }
        } else {
            VStack(spacing: 16) {
                DatePicker("开始", selection: $log.date, in: ...Date.now)
                DatePicker("结束", selection: Binding(get: { log.moment }, set: { log.end = $0 }), in: ...Date.now)
                if log.moment > log.date { Text(log.summary).font(.title2.bold()).foregroundStyle(Color.ink) }
            }.padding(16).page()
        }
    }

    private func commitResolution(_ choice: Item) {
        guard let conflict,
              store.book.conflicts.contains(where: { $0.id == conflict.id }),
              let current = store.book.sync.confirmed[conflict.id],
              current.revision == openedRevision else {
            stale = true
            return
        }
        saving = true
        do {
            try store.save { try $0.resolve(conflict, keeping: choice) }
            store.notice = "已整理并保存"
            dismiss()
        } catch {
            saving = false
            failed = true
        }
    }

    private func submit() {
        guard !saving else { return }
        var entry = log
        if kind == .bottle, ["母乳", "配方奶", "混合"].contains(entry.detail) { UserDefaults.standard.set(entry.detail, forKey: "SproutLastMilk") }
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
        let startingTimer = timed && openedTimerID == nil
        if timed {
            if let id = openedTimerID {
                guard let current = store.book.timers.first(where: { $0.id == id && $0.endedAt == nil }),
                      store.book.sync.confirmed[id]?.revision == openedRevision,
                      !store.book.conflicts.contains(where: { $0.id == id }) else {
                    stale = true
                    return
                }
                entry.date = current.start
                entry.end = .now
            } else if store.book.sleepTimer != nil {
                stale = true
                return
            }
        }
        if kind == .sleep && !startingTimer && entry.moment <= entry.date {
            error = "结束时间要晚于开始时间。"
            return
        }
        if let conflict {
            guard store.book.conflicts.contains(where: { $0.id == conflict.id }) else {
                stale = true
                return
            }
            guard let current = store.book.sync.confirmed[conflict.id], current.revision == openedRevision else {
                stale = true
                return
            }
            entry.id = conflict.id
            var choice = Item(log: entry)
            if let base = conflict.local.submission.timer ?? conflict.remote.item.timer {
                var timer = base
                timer.id = conflict.id
                timer.start = entry.date
                timer.end = entry.end
                if entry.end != nil, timer.endedAt == nil {
                    timer.endedAt = .now
                    timer.endedBy = store.book.sync.memberID
                }
                choice.timer = timer
            }
            prepared = choice
            return
        }
        if editing {
            let confirmed = store.book.sync.confirmed[entry.id]
            guard confirmed?.revision == openedRevision, confirmed?.item.deleted != true,
                  !store.book.conflicts.contains(where: { $0.id == entry.id }) else {
                stale = true
                return
            }
        }
        saving = true
        do {
            try store.save { book in
                if timed {
                    if let id = openedTimerID { try book.finishTimer(id, log: entry) }
                    else {
                        guard book.sleepTimer == nil else { throw CocoaError(.fileWriteUnknown) }
                        book.startTimer()
                    }
                } else {
                    guard book.canChange(entry.id) else { throw CocoaError(.fileWriteUnknown) }
                    book.put(entry)
                }
            }
            store.notice = startingTimer ? "计时已开始" : editing ? "已更新" : "已记录 · " + kind.rawValue
            dismiss()
        } catch {
            saving = false
            failed = true
        }
    }
}
