import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("許氏鍵盤").font(.largeTitle.bold())
            Text("Hsu Bopomofo keyboard for iOS")
                .foregroundStyle(.secondary)
            Divider()
            Text("安裝後請到 設定 → 一般 → 鍵盤 → 鍵盤 → 新增鍵盤，選擇「許氏鍵盤」。")
            Text("按 Q 或「中 / EN」切換中文與英文字母。聲調：空白(一聲)、d(二聲)、f(三聲)、j(四聲)、s(輕聲)。")
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
    }
}
