import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section("Your name") {
                TextField("Name", text: $model.profile.displayName)
            }

            Section {
                ForEach(model.profile.variants.indices, id: \.self) { index in
                    HStack {
                        TextField("Variant", text: variant(at: index))
                        Button {
                            model.profile.variants.remove(at: index)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove variant")
                    }
                }
                Button("Add variant") { model.profile.variants.append("") }
            } header: {
                Text("Variants")
            } footer: {
                Text("Nicknames and spellings people use, e.g. a short form or how it is often misheard.")
            }

            Section("Alerts") {
                Stepper(value: $model.cooldown, in: 0...300, step: 5) {
                    Text("Cooldown: \(Int(model.cooldown)) s")
                }
                Toggle("Play sound", isOn: $model.soundEnabled)
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .frame(minHeight: 360)
    }

    private func variant(at index: Int) -> Binding<String> {
        Binding(
            get: { model.profile.variants.indices.contains(index) ? model.profile.variants[index] : "" },
            set: { if model.profile.variants.indices.contains(index) { model.profile.variants[index] = $0 } }
        )
    }
}
