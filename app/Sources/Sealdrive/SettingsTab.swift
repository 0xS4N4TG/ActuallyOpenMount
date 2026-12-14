import AppKit
import SwiftUI

struct SettingsTab: View {
    @EnvironmentObject var model: AppModel
    @State private var showPassword = false
    @State private var newRecoveryKey: String?
    @State private var confirmNewKey = false
    @State private var confirmSignOut = false
    @State private var error: String?
    @State private var confirmClear = false
    @State private var confirmRemove = false

    var body: some View {
        Form {
            Section("Account") {
                LabeledContent("Google account", value: model.account?.email ?? "—")
                if let a = model.account, !a.name.isEmpty { LabeledContent("Name", value: a.name) }
                if let a = model.account {
                    LabeledContent("Google Drive used",
                                   value: a.limitBytes > 0 ? "\(Fmt.bytes(a.usageBytes)) of \(Fmt.bytes(a.limitBytes))" : Fmt.bytes(a.usageBytes))
                }
                HStack {
                    Spacer()
                    Button("Sign Out…") { confirmSignOut = true }
                }
            }

            Section {
                LabeledContent("Password") {
                    Button("Change Password…") { showPassword = true }
                }
                LabeledContent("Recovery key") {
                    Button("Make a New Recovery Key…") { confirmNewKey = true }
                }
            } header: {
                Text("Security")
            } footer: {
                Text("Your password unlocks Sealdrive on another Mac. The recovery key gets you back in if you forget the password. Neither ever leaves this Mac in readable form.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Finder") {
                    HStack {
                        FinderStatusLine()
                        switch model.finder.state {
                        case .on:
                            Button("Open") { model.openDrive() }
                        case .off:
                            Button("Open System Settings") { model.finder.openSystemSettings() }
                        default:
                            Button("Add to Finder") { Task { await model.addToFinder() } }
                                .disabled(model.working || !model.status.connected)
                        }
                    }
                }
                LabeledContent("On this Mac") {
                    HStack {
                        Text(Fmt.bytes(model.finder.onMacBytes))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        Button("Free Up Space Now…") { confirmClear = true }
                            .disabled(model.working || model.finder.state != .on)
                    }
                }
                HStack {
                    Spacer()
                    Button("Remove Sealdrive from Finder…", role: .destructive) { confirmRemove = true }
                        .disabled(model.working || model.finder.state == .none)
                }
            } header: {
                Text("Drive")
            } footer: {
                Text("macOS keeps the files you open on this Mac and clears them by itself when the disk runs low. Files and folders you keep on this Mac stay.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }

            Section("General") {
                Toggle("Open Sealdrive at login", isOn: Binding(
                    get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
                LabeledContent("Quick search", value: "⌃⌥O")
                Button("Show Engine Log") { NSWorkspace.shared.activateFileViewerSelecting([EngineClient.logURL]) }
            }

            Section("About") {
                LabeledContent("Version", value: AppConfig.version)
                LabeledContent("Licence", value: "GPL-3.0, free and open source")
                Text("Sealdrive encrypts your files on this Mac with rclone's crypt format and stores them in your own Google Drive.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ErrorLine(text: error ?? model.message)
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showPassword) {
            ChangePasswordSheet().environmentObject(model)
        }
        .sheet(item: Binding(get: { newRecoveryKey.map(IdentifiedString.init) }, set: { newRecoveryKey = $0?.value })) { k in
            VStack(spacing: 16) {
                RecoveryKeyView(key: k.value, title: "Your new recovery key",
                                subtitle: "Your old recovery key no longer works. Save this one now; it won't be shown again.") {
                    newRecoveryKey = nil
                }
            }
            .padding(24)
            .frame(width: 520)
        }
        .alert("Make a new recovery key?", isPresented: $confirmNewKey) {
            Button("Make New Key") { Task { await makeKey() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your current recovery key will stop working. Your password and your files stay the same.")
        }
        .alert("Free up space now?", isPresented: $confirmClear) {
            Button("Free Up Space") { Task { await model.freeUpSpace() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The downloaded copies of files you opened are removed from this Mac. They stay in Finder and in Google Drive, and download again when you open them. Files you keep on this Mac stay.")
        }
        .alert("Remove Sealdrive from Finder?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { Task { await model.removeFromFinder() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Sealdrive leaves Finder's sidebar and its copies on this Mac are removed. Your files stay in Google Drive. Add it back from here at any time.")
        }
        .alert("Sign out of Sealdrive?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Sealdrive leaves Finder and this Mac forgets your key. Your files stay safe in Google Drive. To sign back in you need your password or recovery key.")
        }
    }

    private func makeKey() async {
        do {
            newRecoveryKey = try await model.newRecoveryKey()
            error = nil
        } catch {
            self.error = (error as? EngineError)?.message ?? error.localizedDescription
        }
    }
}

struct IdentifiedString: Identifiable {
    var value: String
    var id: String { value }
}

struct ChangePasswordSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirm = ""
    @State private var ready = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Change your Sealdrive password").font(.system(size: 15, weight: .semibold))
            Text("Your other Macs keep working. Use the new password the next time you set up a Mac.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            PasswordFields(password: $password, confirm: $confirm, ready: $ready)
            ErrorLine(text: error)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Change Password") {
                    Task {
                        busy = true
                        defer { busy = false }
                        do { try await model.changePassword(password); dismiss() } catch {
                            self.error = (error as? EngineError)?.message ?? error.localizedDescription
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(busy || !ready)
            }
        }
        .padding(22)
        .frame(width: 420)
    }
}
