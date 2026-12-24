import ClipKnotCore
import Observation
import os

/// The Bitwarden part of the settings: the vault status, unlocking with the master password,
/// moving the parked secrets over and locking again. The password is handed on once and kept
/// nowhere.
@MainActor @Observable
public final class BitwardenSettingsModel {
    private let sync: BitwardenSync?
    private let installer: any BitwardenInstalling

    /// False without a vault integration; the section is then hidden.
    public var isAvailable: Bool { sync != nil }

    public private(set) var statusText = ""
    public private(set) var message: String?
    public private(set) var canInstall = false
    public private(set) var isInstalling = false
    public private(set) var work: BitwardenWork?
    /// True while the vault is unlocked; the section shows that state as a success.
    public private(set) var isUnlocked = false
    private var canUnlock = false
    /// The running status read or action; tests wait for it.
    var currentTask: Task<Void, Never>?

    init(services: SettingsServices) {
        sync = services.bitwarden
        installer = services.installer
    }

    private var availability: BitwardenMenuAvailability {
        BitwardenMenuAvailability(unlocked: isUnlocked, canUnlock: canUnlock, work: work)
    }

    public var unlockEnabled: Bool { availability.unlockEnabled && !isInstalling }
    public var transferEnabled: Bool { availability.transferEnabled }
    public var lockEnabled: Bool { availability.lockEnabled }
    public var progressText: String? { availability.progressText }

    // MARK: - Status

    public func refresh() {
        guard let sync else { return }
        currentTask = Task { [weak self] in
            let result = await sync.status()
            self?.show(result)
        }
    }

    private func show(_ result: Result<BitwardenStatus, BitwardenError>) {
        var unlocked = false
        var canUnlock = false
        var canInstall = false
        switch result {
        case .success(.unlocked):
            statusText = String(localized: "Unlocked")
            unlocked = true
        case .success(.locked):
            statusText = String(localized: "Locked – parked secrets wait in the keychain")
            canUnlock = true
        case .success(.loggedOut):
            statusText = String(localized: "Not logged in (run “bw login” in the terminal)")
        case .failure(let error):
            statusText = Self.describe(error)
            canUnlock = error != .notInstalled && error != .loggedOut
            // Only offered when Homebrew can do it; otherwise the status stays as it is.
            canInstall = error == .notInstalled && installer.isAvailable
        }
        self.canInstall = canInstall
        isUnlocked = unlocked
        self.canUnlock = canUnlock
    }

    static func describe(_ error: BitwardenError) -> String {
        switch error {
        case .notInstalled:
            String(
                localized:
                    "Bitwarden CLI (“bw”) not installed – parked secrets stay in the keychain")
        case .loggedOut: String(localized: "Not logged in (run “bw login” in the terminal)")
        case .locked: String(localized: "Locked")
        case .invalidMasterPassword: String(localized: "Wrong master password")
        case .offline: String(localized: "No connection – parked secrets stay in the keychain")
        case .timedOut: String(localized: "No response – parked secrets stay in the keychain")
        case .busy: String(localized: "A transfer is already running")
        case .unexpectedOutput, .commandFailed:
            String(localized: "Unreachable – parked secrets stay in the keychain")
        }
    }

    static func describe(_ report: TransferReport) -> String {
        var parts: [String] = []
        if report.transferred > 0 {
            parts.append(String(localized: "\(report.transferred) secret(s) transferred"))
        }
        if let failure = report.failure {
            parts.append(
                String(localized: "\(report.remaining) still waiting: ") + describe(failure))
        } else if report.transferred == 0 {
            parts.append(String(localized: "No secrets to transfer"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Actions

    /// Unlocks the vault, then moves everything that is waiting. The password is not kept.
    public func unlock(masterPassword: String) {
        guard let sync, work == nil, !masterPassword.isEmpty else { return }
        work = .unlocking
        message = nil
        currentTask = Task { [weak self] in
            do {
                let report = try await sync.unlock(masterPassword: masterPassword)
                self?.message = Self.describe(report)
            } catch let error as BitwardenError {
                self?.message = Self.describe(error)
            } catch {
                self?.message = Self.describe(.commandFailed)
            }
            self?.finishWork()
        }
    }

    public func transfer() {
        guard let sync, work == nil else { return }
        work = .transferring
        message = nil
        currentTask = Task { [weak self] in
            do {
                self?.message = Self.describe(try await sync.transferPending())
            } catch {
                self?.message = Self.describe(.commandFailed)
            }
            self?.finishWork()
        }
    }

    public func lock() {
        guard let sync else { return }
        currentTask = Task { [weak self] in
            await sync.lock()
            self?.refresh()
        }
    }

    /// Installs the CLI with Homebrew.
    public func install() {
        guard canInstall, !isInstalling else { return }
        let installer = installer
        isInstalling = true
        message = nil
        statusText = String(localized: "Installing the Bitwarden CLI …")
        currentTask = Task { [weak self] in
            do {
                try await installer.install()
            } catch BitwardenInstallError.timedOut {
                self?.message = String(localized: "Installing the Bitwarden CLI takes too long")
            } catch {
                self?.message = String(localized: "Installing the Bitwarden CLI failed")
            }
            self?.isInstalling = false
            self?.refresh()
        }
    }

    /// Ends the busy state and reloads the status, so the section is right the moment work is done.
    private func finishWork() {
        work = nil
        refresh()
    }
}
