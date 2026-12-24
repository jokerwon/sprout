import SwiftUI

struct StartView: View {
    @Environment(SproutStore.self) private var store
    @State private var showAccount = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                Spacer()
                Image(decorative: "Meadow")
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                VStack(alignment: .leading, spacing: 10) {
                    Text("欢迎来到稚芽").font(.title.bold())
                    Text("记录宝宝的一天。可以登录账号，在新设备恢复数据；也可以只保存在这台设备。")
                        .font(.subheadline).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 12) {
                    Button("登录或注册") { showAccount = true }
                        .primaryAction().buttonStyle(Press())
                    Button("纯本地使用") {
                        store.completeStart()
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                Text("纯本地模式无需网络，记录只保存在本机。登录不会自动上传数据。")
                    .font(.footnote).foregroundStyle(Color.sub)
                Spacer()
            }
            .padding(24)
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showAccount) {
                AccountView(flow: .initial) { _ in }
            }
        }
    }
}

