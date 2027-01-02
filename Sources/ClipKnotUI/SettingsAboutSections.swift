import AppKit
import ClipKnotCore
import SwiftUI

// The sections of the "About" pane.

/// One section of the pane. None of them needs the database.
struct SettingsAboutSection: View {
    let section: SettingsSection

    var body: some View {
        switch section {
        case .appInfo: SettingsAppInfoSection()
        case .projectLinks: SettingsProjectLinksSection()
        case .privacy: SettingsPrivacyNoteSection()
        case .licenses: SettingsLicensesSection()
        default: EmptyView()
        }
    }
}

/// The pane on its own, for a window whose database is not open.
struct AboutForm: View {
    var body: some View {
        Form {
            ForEach(SettingsPane.about.sections, id: \.self) { SettingsAboutSection(section: $0) }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

/// The icon, name and version of the running app, and the button that copies them for a report.
private struct SettingsAppInfoSection: View {
    private let version = AppVersion(infoDictionary: Bundle.main.infoDictionary)

    var body: some View {
        Section {
            HStack(spacing: AreaSpacing.section) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 48, height: 48)
                    .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(AppInfo.name).font(AreaFont.heading)
                    Text(versionLabel).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button("Copy") { copyDiagnostics() }
                    .accessibilityLabel(Text("Copy version information"))
                    .help(Text("Copy version information"))
            }
        }
    }

    private var versionLabel: String {
        guard let number = version.number else { return String(localized: "Development build") }
        return String(localized: "Version \(number)")
    }

    private func copyDiagnostics() {
        let text = version.diagnosticText(
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersion,
            architecture: AppVersion.currentArchitecture)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct SettingsProjectLinksSection: View {
    var body: some View {
        Section("Project") {
            ForEach(ProjectLink.allCases, id: \.self) { link in
                Link(destination: link.url) {
                    HStack {
                        Text(link.title)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
            }
        }
    }
}

private struct SettingsPrivacyNoteSection: View {
    var body: some View {
        Section("Privacy") {
            Text("ClipKnot itself makes no network connections. Links open in your browser.")
        }
    }
}

private struct SettingsLicensesSection: View {
    @State private var shown: LicenseDocument?

    var body: some View {
        Section("Licenses") {
            ForEach(LicenseDocument.allCases) { document in
                LabeledContent(document.title) {
                    Button("Show …") { shown = document }
                }
            }
        }
        .sheet(item: $shown) { LicenseSheet(document: $0) }
    }
}

private struct LicenseSheet: View {
    let document: LicenseDocument
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: AreaSpacing.section) {
            Text(document.title).font(AreaFont.heading)
            if let text = document.text(in: Bundle.main.resourceURL) {
                ScrollView {
                    Text(text)
                        .font(AreaFont.note)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("The license text is only part of the app bundle.")
                Link("Read it online", destination: document.onlineURL)
                Spacer()
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(AreaSpacing.inset)
        .frame(width: 520, height: 420)
    }
}
