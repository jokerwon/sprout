import SwiftUI

struct StartView: View {
    @Environment(SproutStore.self) private var store
    @State private var flow: AccountFlow?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Image(decorative: "Logo").resizable().scaledToFit().frame(width: 84, height: 76)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("欢迎来到稚芽").pageTitle()
                        Text("和家人一起，记下宝宝的每一天。")
                            .font(.custom("LXGW975YuanSC-400W", size: 16, relativeTo: .callout)).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        ForEach(LogKind.allCases) { kind in
                            kind.art(52).frame(maxWidth: .infinity)
                        }
                    }.accessibilityHidden(true)
                    VStack(spacing: 8) {
                        Button { store.completeStart() } label: { Text("开始记录").primaryAction() }.buttonStyle(Press())
                        Button("已有账号？登录") { flow = .login }.frame(maxWidth: .infinity, minHeight: 44)
                        Button("收到邀请？加入家庭") { flow = .join }.frame(maxWidth: .infinity, minHeight: 44)
                        RestoreButton().frame(maxWidth: .infinity, minHeight: 44)
                    }.font(.custom("LXGW975YuanSC-400W", size: 16, relativeTo: .callout))
                    Text("无需注册。开启同步前，记录只保存在本机。")
                        .font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub).frame(maxWidth: .infinity)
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
