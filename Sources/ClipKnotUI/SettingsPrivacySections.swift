import SwiftUI

/// Which apps and contents are not recorded.
struct SettingsIgnoringSection: View {
    @Bindable var model: SettingsModel
    @State private var newRule = ""

    var body: some View {
        Section("Ignore") {
            ForEach(model.ignoredApps) { app in
                HStack {
                    Text(app.name)
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") {
                        model.stopIgnoringApp(app.id)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Stop ignoring “\(app.name)”")
                }
            }
            Menu("Ignore app …") {
                let apps = model.ignorableApps()
                if apps.isEmpty { Text("No other running apps") }
                ForEach(apps) { app in
                    Button(app.name) { model.ignoreApp(app.id) }
                }
            }
            ForEach(model.patterns, id: \.self) { pattern in
                HStack {
                    Text("/\(pattern)/").font(AreaFont.code)
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") {
                        model.removeRule(pattern)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Remove rule")
                }
            }
            VStack(alignment: .leading, spacing: AreaSpacing.heading) {
                Text("Content rule")
                HStack {
                    InputField(
                        text: $newRule, prompt: String(localized: "e.g. ^internal-"),
                        accessibilityTitle: String(localized: "Content rule")
                    )
                    .onSubmit(addRule)
                    Button("Add", action: addRule)
                        .disabled(newRule.isEmpty)
                }
            }
            if let ruleMessage = model.ruleMessage {
                ToneLabel(tone: .failure, text: ruleMessage, font: AreaFont.note)
            }
            Text(
                "Copies matched by a rule are not stored (the first 20 000 characters are checked)."
            )
            .font(AreaFont.note).foregroundStyle(.secondary)
        }
    }

    private func addRule() {
        guard !newRule.isEmpty else { return }
        if model.addRule(newRule) { newRule = "" }
    }
}

/// Which texts are not treated as secrets.
struct SettingsSecretsSection: View {
    @Bindable var model: SettingsModel
    @State private var exceptionText = ""

    var body: some View {
        Section("Secrets") {
            VStack(alignment: .leading, spacing: AreaSpacing.heading) {
                Text("Text that is not a secret")
                HStack {
                    InputField(
                        text: $exceptionText, prompt: String(localized: "Enter text"),
                        accessibilityTitle: String(localized: "Text that is not a secret"),
                        isSecure: true)
                    Button("Add as exception") {
                        if model.addException(text: exceptionText) { exceptionText = "" }
                    }
                    .disabled(
                        exceptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Text(
                "Copies of exactly this text are no longer secured as a secret. Only a fingerprint is stored, never the text."
            )
            .font(AreaFont.detail).foregroundStyle(.secondary)
            if model.exceptions.isEmpty {
                Text("No exceptions").foregroundStyle(.secondary)
            }
            ForEach(model.exceptions, id: \.id) { exception in
                HStack {
                    VStack(alignment: .leading) {
                        Text(exception.label)
                        Text("Remove exception: the clipboard entry stays")
                            .font(AreaFont.detail).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove exception", systemImage: "minus.circle") {
                        model.removeException(exception.id)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }
        }
        // A kept area must not hold on to a text that was treated as a secret.
        .onAreaVisit(leave: { exceptionText = "" })
    }
}
