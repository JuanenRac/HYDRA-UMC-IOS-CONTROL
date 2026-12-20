// HYDRA-UMC-IOS-CONTROL - the field for a password, PIN or key: hidden at first, with an eye to show what was typed and hide it again.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. GPL-3.0-or-later.
//
// Every field that hides what is typed goes through this one (a check in the tests fails when another one appears), so the person can always see what was typed.
import SwiftUI

struct SecretField: View {
    @EnvironmentObject var model: AppModel
    private let title: String
    private let text: Binding<String>
    @State private var revealed = false

    init(_ title: String, text: Binding<String>) {
        self.title = title
        self.text = text
    }

    var body: some View {
        HStack {
            if revealed {
                TextField(title, text: text).textInputAutocapitalization(.never).autocorrectionDisabled()
            } else {
                SecureField(title, text: text)
            }
            Button { revealed.toggle() } label: { Image(systemName: revealed ? "eye.slash" : "eye") }
                .buttonStyle(.borderless)
                .accessibilityLabel(model.tr(revealed ? "loginHidePassword" : "loginShowPassword"))
        }
    }
}
