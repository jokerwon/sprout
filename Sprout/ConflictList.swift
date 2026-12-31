import SwiftUI

struct ConflictList: View {
    @Environment(SproutStore.self) private var store
    @State private var pending: Pending?
    @State private var manual: Manual?
    @State private var failed = false

    private struct Pending: Identifiable {
        let id = UUID()
        let conflict: SyncConflict
        let choice: Item
        let title: String
        let message: String
        let confirm: String
        let destructive: Bool
        let notice: String
    }

    private struct Manual: Identifiable {
        let id = UUID()
        let conflict: SyncConflict
        let original: CareLog
    }

    private struct OverlapRow: Identifiable {
        let log: CareLog
        let other: CareLog
        var id: String { log.id.uuidString + other.id.uuidString }
    }

    var body: some View {
        Group {
            if !store.book.conflicts.isEmpty {
                Section {
                    ForEach(store.book.conflicts) { conflict in
                        card(conflict)
                    }
                } header: {
                    Text("需要核对的冲突")
                } footer: {
                    Text(store.book.sync.inactive == true ? "已退出家庭：核对结果只保存在本机，不会上传。" : "核对前不会用任一版本覆盖记录。")
                }
            }
            if !overlaps.isEmpty {
                Section("重叠的睡眠记录") {
                    ForEach(overlaps) { row in
                        overlapLink(row)
                    }
                }
            }
        }
        .alert(pending?.title ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { item in
            if item.destructive {
                Button(item.confirm, role: .destructive) { apply(item) }
            } else {
                Button(item.confirm) { apply(item) }
            }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text(item.message)
        }
        .sheet(item: $manual) { item in
            LogEditor(kind: item.original.kind, original: item.original, conflict: item.conflict)
        }
        .saveAlert($failed)
    }

    @ViewBuilder
    private func card(_ conflict: SyncConflict) -> some View {
        let localItem = conflict.local.submission
        let remote = conflict.remote
        let confirmed = store.book.sync.confirmed[conflict.id]
        let remoteDeleted = remote.item.deleted || confirmed?.item.deleted == true
        VStack(alignment: .leading, spacing: 12) {
            ConflictSide(
                title: remote.alternative?.item == localItem ? "另一份提交" : "本地版本",
                item: localItem,
                audit: "\(conflict.local.author) · 基于版本 \(conflict.local.baseRevision) · 操作 \(short(conflict.local.id))"
            )
            ConflictSide(
                title: "远端版本 \(remote.revision)",
                item: remote.item,
                audit: "记录人 \(remote.createdBy) · 修改人 \(remote.updatedBy) · 操作 \(short(remote.operationID))"
            )
            if let alternative = remote.alternative, alternative.item != localItem {
                ConflictSide(
                    title: "同版本另一份提交",
                    item: alternative.item,
                    audit: "提交人 \(alternative.author) · 版本 \(remote.revision)"
                )
            }
            if remoteDeleted {
                Text("远端已删除这条记录，不能恢复。本地内容仅供核对。")
                    .font(.custom("LXGW975YuanSC-400W", size: 12, relativeTo: .caption)).foregroundStyle(Color.sub)
                choice("保持删除", destructive: true) {
                    ask(conflict, choice: Item(), label: "保留远端删除",
                        message: "远端已删除这条记录，确认后记录保持删除，本机编辑不会覆盖。",
                        notice: "已保持删除")
                }
            } else {
                HStack(spacing: 10) {
                    choice(localItem.deleted ? "保留本地删除" : "保留本地", destructive: localItem.deleted) {
                        ask(conflict, choice: localItem, label: localItem.deleted ? "保留本地删除" : "保留本地",
                            message: localItem.deleted ? "确认保留本地删除？远端版本将被删除。" : "确认保留本地版本？远端版本 \(remote.revision) 将被本地内容取代。",
                            notice: "已保留本地")
                    }
                    choice(remote.item.deleted ? "保留远端删除" : "保留远端", destructive: remote.item.deleted) {
                        ask(conflict, choice: remote.item, label: remote.item.deleted ? "保留远端删除" : "保留远端",
                            message: remote.item.deleted ? "远端已删除，确认后记录保持删除。" : "确认采用远端版本？本地未确认的改动将被放弃。",
                            notice: "已保留远端")
                    }
                }
                if let original = localItem.log ?? remote.item.log {
                    choice("手动整理") {
                        manual = Manual(conflict: conflict, original: original)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func short(_ id: UUID) -> String { String(id.uuidString.prefix(8)) }

    private func choice(_ title: String, destructive: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(role: destructive ? .destructive : nil, action: action) {
            Text(title).font(.custom("LXGW975YuanSC-700W", size: 15, relativeTo: .subheadline))
                .foregroundStyle(destructive ? Color.red : Color.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background((destructive ? Color.red.opacity(0.1) : Color.paper), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    private func ask(_ conflict: SyncConflict, choice: Item, label: String, message: String, notice: String) {
        pending = Pending(conflict: conflict, choice: choice, title: "确认\(label)？", message: message,
                          confirm: label, destructive: choice.deleted, notice: notice)
    }

    private func apply(_ item: Pending) {
        do {
            try store.save { try $0.resolve(item.conflict, keeping: item.choice) }
            store.notice = item.notice
        } catch { failed = true }
    }

    private var overlaps: [OverlapRow] {
        let sleeps = store.book.logs.filter { $0.kind == .sleep && $0.end != nil && $0.valid }
        var rows: [OverlapRow] = []
        for i in sleeps.indices {
            for j in sleeps.indices where j > i {
                let a = sleeps[i], b = sleeps[j]
                guard a.id != b.id, let ae = a.end, let be = b.end else { continue }
                guard max(a.date, b.date) < min(ae, be) else { continue }
                rows.append(OverlapRow(log: a, other: b))
                rows.append(OverlapRow(log: b, other: a))
            }
        }
        return rows
    }

    private func overlapLink(_ row: OverlapRow) -> some View {
        NavigationLink { DetailView(id: row.log.id) } label: {
            HStack(spacing: 10) {
                row.log.kind.art(28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(rangeText(row.log)).font(.subheadline.weight(.medium)).monospacedDigit()
                    Text("与 " + rangeText(row.other) + " 的睡眠重叠").font(.custom("LXGW975YuanSC-400W", size: 12, relativeTo: .caption)).foregroundStyle(Color.sub)
                }
                Spacer(minLength: 1)
                Chevron()
            }.foregroundStyle(Color.ink).frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(Press())
    }

    private func rangeText(_ log: CareLog) -> String {
        log.date.label("M月d日 HH:mm") + (log.end.map { " 至 " + $0.label("M月d日 HH:mm") } ?? "")
    }
}

private struct ConflictSide: View {
    let title: String
    let item: Item
    let audit: String
    var body: some View {
        let lines = ConflictText.lines(item)
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.custom("LXGW975YuanSC-700W", size: 15, relativeTo: .subheadline)).foregroundStyle(Color.ink)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.custom("LXGW975YuanSC-400W", size: 16, relativeTo: .callout)).foregroundStyle(Color.ink)
            }
            Text(audit).font(.custom("LXGW975YuanSC-400W", size: 12, relativeTo: .caption)).foregroundStyle(Color.sub)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private enum ConflictText {
    static func lines(_ item: Item) -> [String] {
        if item.deleted { return ["已删除（永久墓碑）"] }
        var lines: [String] = []
        if let log = item.log {
            let range = log.date.label("yyyy年M月d日 HH:mm") + (log.end.map { " 至 " + $0.label("M月d日 HH:mm") } ?? "")
            lines.append("\(log.kind.rawValue) · \(range)")
            var content = "内容：\(log.summary)"
            if !log.detail.isEmpty { content += " · \(log.detail)" }
            lines.append(content)
            if !log.note.isEmpty { lines.append("备注：\(log.note)") }
            lines.append("录入时间：\(log.created.label("M月d日 HH:mm"))")
        }
        if let timer = item.timer {
            if item.log == nil {
                lines.append(timer.endedAt == nil ? "状态：进行中的计时" : "状态：已取消的计时")
                lines.append("开始：\(timer.start.label("M月d日 HH:mm"))")
            }
            var operations: [String] = []
            if let by = timer.startedBy { operations.append("开始人 \(by)") }
            if let by = timer.endedBy { operations.append("结束人 \(by)") }
            if let at = timer.endedAt { operations.append("结束于 \(at.label("M月d日 HH:mm"))") }
            if !operations.isEmpty { lines.append(operations.joined(separator: " · ")) }
        }
        return lines.isEmpty ? ["空记录"] : lines
    }
}
