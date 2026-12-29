import SwiftUI

struct StartView: View {
    @Environment(SproutStore.self) private var store
    @State private var flow: AccountFlow?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Image(decorative: "Meadow")
                        .resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                    VStack(alignment: .leading, spacing: 10) {
                        Text("欢迎来到稚芽").font(.title.bold())
                        Text("和家人一起，记下宝宝的每一天。")
                            .font(.subheadline).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(spacing: 12) {
                        Button("开始记录") { store.completeStart() }
                            .primaryAction().buttonStyle(Press())
                        Button("已有账号？登录") { flow = .login }.frame(maxWidth: .infinity, minHeight: 44)
                        Button("收到邀请？加入家庭") { flow = .join }.frame(maxWidth: .infinity, minHeight: 44)
                        RestoreButton().frame(maxWidth: .infinity, minHeight: 44)
                    }
                    Text("无需注册。开启同步前，记录只保存在本机。")
                        .font(.footnote).foregroundStyle(Color.sub)
                }.padding(24)
            }.defaultScrollAnchor(.center, for: .alignment)
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $flow) { AccountView(flow: $0) }
        }
    }
}

