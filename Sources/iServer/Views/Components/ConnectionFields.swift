import SwiftUI

/// Shared by the optional setup step and the connection editor in Settings.
struct PanelConnectionFields: View {
    @Binding var address: String
    @Binding var username: String
    @Binding var password: String

    var body: some View {
        ConnectionFieldGroup {
            FlatSheetField(label: "面板地址", placeholder: "https://panel.example.com:2053", text: $address, symbol: "network")
            FlatSheetField(label: "用户名", placeholder: "面板用户名", text: $username, symbol: "person")
            FlatSheetField(label: "密码", placeholder: "面板密码", text: $password, isSecure: true, symbol: "lock")
        }
    }
}
