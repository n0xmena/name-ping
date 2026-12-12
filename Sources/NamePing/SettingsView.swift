import NamePingCore
import NamePingSpeech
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
                Text("Nicknames, spellings and other scripts people use, e.g. a short form, सायन्तन or সায়ন্তন.")
            }

            Section("Speech") {
                Picker("Engine", selection: $model.profile.engine) {
                    ForEach(SpeechEngine.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                ForEach(Language.allCases, id: \.self) { language in
                    Toggle(language.displayName, isOn: languageBinding(language))
                }
                if let reason = model.resolvedEngine?.fallbackReason {
                    Label(reason, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if model.resolvedEngine?.engine == .whisper {
                    whisperModelStatus
                }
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
        .frame(minHeight: 560)
    }

    @ViewBuilder private var whisperModelStatus: some View {
        switch model.modelState {
        case .ready:
            LabeledContent("Whisper model", value: "Ready")
        case let .downloading(fraction):
            LabeledContent("Whisper model") {
                ProgressView(value: fraction) { Text("Downloading \(Int(fraction * 100))%") }
                    .frame(width: 160)
            }
        case .notDownloaded:
            LabeledContent("Whisper model (488 MB)") {
                Button("Download") { download() }
            }
        case let .failed(message):
            LabeledContent("Whisper model") {
                Button("Retry") { download() }
            }
            Text(message).foregroundStyle(.red)
        }
    }

    private func download() {
        Task { try? await model.downloadWhisperModel() }
    }

    /// At least one language stays selected.
    private func languageBinding(_ language: Language) -> Binding<Bool> {
        Binding(
            get: { model.profile.languages.contains(language) },
            set: { isOn in
                if isOn {
                    model.profile.languages.insert(language)
                } else if model.profile.languages.count > 1 {
                    model.profile.languages.remove(language)
                }
            }
        )
    }

    private func variant(at index: Int) -> Binding<String> {
        Binding(
            get: { model.profile.variants.indices.contains(index) ? model.profile.variants[index] : "" },
            set: { if model.profile.variants.indices.contains(index) { model.profile.variants[index] = $0 } }
        )
    }
}
