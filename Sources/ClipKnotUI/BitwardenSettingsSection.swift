import SwiftUI

/// The Bitwarden vault: status, unlocking and moving the parked secrets over.
struct BitwardenSettingsSection: View {
    @Bindable var model: BitwardenSettingsModel
    @State private var asksForPassword = false
    @State private var masterPassword = ""
    @State private var confirmsInstall = false

    var body: some View {
        Section("Bitwarden") {
            ToneLabel(tone: model.isUnlocked ? .success : .warning, text: model.statusText)
                .font(AreaFont.note)
            if let progress = model.progressText {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(progress).foregroundStyle(.secondary)
                }
            }
            if let message = model.message {
                Text(message).font(AreaFont.note).foregroundStyle(.secondary)
            }
            WrappingLayout {
                if model.canInstall {
                    Button("Install the Bitwarden CLI …") { confirmsInstall = true }
                }
                Button("Unlock and transfer secrets …") { asksForPassword = true }
                    .disabled(!model.unlockEnabled)
                Button("Transfer parked secrets now") { model.transfer() }
                    .disabled(!model.transferEnabled)
                Button("Lock") { model.lock() }
                    .disabled(!model.lockEnabled)
            }
        }
        .sheet(isPresented: $asksForPassword, onDismiss: { masterPassword = "" }) {
            passwordSheet
        }
        .confirmationDialog(
            "Install the Bitwarden CLI", isPresented: $confirmsInstall
        ) {
            Button("Install") { model.install() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("ClipKnot runs “brew install bitwarden-cli”. This can take a few minutes.")
        }
        .onAreaVisit(leave: {
            asksForPassword = false
            masterPassword = ""
            confirmsInstall = false
        })
    }

    private var passwordSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Unlock Bitwarden").font(AreaFont.heading)
            Text("The master password is only handed to Bitwarden and is not stored.")
                .font(AreaFont.note).foregroundStyle(.secondary)
            InputField(
                text: $masterPassword, prompt: String(localized: "Master password"), isSecure: true
            )
            .onSubmit(unlock)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { asksForPassword = false }
                    .keyboardShortcut(.cancelAction)
                Button("Unlock", action: unlock)
                    .keyboardShortcut(.defaultAction)
                    .disabled(masterPassword.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func unlock() {
        guard !masterPassword.isEmpty else { return }
        let password = masterPassword
        masterPassword = ""
        asksForPassword = false
        model.unlock(masterPassword: password)
    }
}
