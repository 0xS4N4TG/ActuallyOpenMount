import AppKit
import SwiftUI

struct SettingsTab: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(Prefs.mountPoint) private var mountPoint = ""
    @AppStorage(Prefs.cacheSize) private var cacheSize = "10G"
    @State private var showPassword = false
    @State private var newRecoveryKey: String?
    @State private var confirmNewKey = false
    @State private var confirmSignOut = false
    @State private var error: String?
    @State private var needsReconnect = false
    @State private var confirmClear = false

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
                LabeledContent("Location") {
                    HStack {
                        Text(((mountPoint.isEmpty ? Prefs.defaultMountPoint : mountPoint) as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                        Button("Change…") { chooseMountPoint() }
                    }
                }
                Picker("Space for downloaded files", selection: $cacheSize) {
                    Text("5 GB").tag("5G")
                    Text("10 GB").tag("10G")
                    Text("20 GB").tag("20G")
                    Text("50 GB").tag("50G")
                    Text("100 GB").tag("100G")
                }
                .onChange(of: cacheSize) { _ in needsReconnect = true }
                LabeledContent("On this Mac") {
                    HStack {
                        Text(Fmt.bytes(model.status.onMacBytes))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        Button("Remove Downloaded Copies…") { confirmClear = true }
                            .disabled(model.working || model.status.isUploading)
                    }
                }
                if needsReconnect {
                    HStack {
                        Text("Reconnect the drive to use the new setting.").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Reconnect") { Task { await model.reconnect(); needsReconnect = false } }
                    }
                }
            } header: {
                Text("Drive")
            } footer: {
                Text("Files you open are kept on this Mac until this space fills up, then the oldest are cleared. Offline folders are kept first.")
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
        .alert("Remove downloaded copies?", isPresented: $confirmClear) {
            Button("Remove", role: .destructive) { Task { await model.removeDownloadedCopies() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The drive is ejected for a moment while Sealdrive deletes the copies of your files kept on this Mac, then it connects again. Your files stay in Google Drive. Offline folders download again afterwards.")
        }
        .alert("Sign out of Sealdrive?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The drive is ejected and this Mac forgets your key. Your files stay safe in Google Drive. To sign back in you need your password or recovery key.")
        }
    }

    private func chooseMountPoint() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use This Folder"
        panel.message = "Choose an empty folder for the Sealdrive drive."
        if panel.runModal() == .OK, let url = panel.url {
            mountPoint = url.path
            needsReconnect = true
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
