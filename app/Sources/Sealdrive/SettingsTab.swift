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
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Settings")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Manage your Google Drive account, encryption keys, and Finder integration.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.55))
                }

                // Account card
                settingsCard(title: "Account") {
                    settingsRow("Google account", value: model.account?.email ?? "—")
                    if let a = model.account, !a.name.isEmpty {
                        Divider().overlay(Theme.border)
                        settingsRow("Name", value: a.name)
                    }
                    if let a = model.account {
                        Divider().overlay(Theme.border)
                        settingsRow(
                            "Google Drive used",
                            value: a.limitBytes > 0 ? "\(Fmt.bytes(a.usageBytes)) of \(Fmt.bytes(a.limitBytes))" : Fmt.bytes(a.usageBytes)
                        )
                    }
                    Divider().overlay(Theme.border)
                    HStack {
                        Spacer()
                        GlassPillButton(title: "Sign Out…", icon: "rectangle.portrait.and.arrow.right") {
                            confirmSignOut = true
                        }
                    }
                    .padding(.top, 2)
                }

                // Security card
                settingsCard(
                    title: "Security",
                    footer: "Your password unlocks Sealdrive on another Mac. The recovery key gets you back in if you forget the password. Neither ever leaves this Mac in readable form."
                ) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Password").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                            Text("Encrypts your master key in Google Drive").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.48))
                        }
                        Spacer()
                        GlassPillButton(title: "Change Password…") { showPassword = true }
                    }
                    Divider().overlay(Theme.border)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Recovery key").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                            Text("32-character backup key for account recovery").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.48))
                        }
                        Spacer()
                        GlassPillButton(title: "Make New Key…") { confirmNewKey = true }
                    }
                }

                // Drive & Finder card
                settingsCard(
                    title: "Drive & Finder",
                    footer: "macOS keeps the files you open on this Mac and clears them automatically when the disk runs low. Files and folders you keep offline stay."
                ) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Finder location").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                            FinderStatusLine()
                        }
                        Spacer()
                        switch model.finder.state {
                        case .on:
                            GlassPillButton(title: "Open in Finder", icon: "folder.fill", prominent: true) {
                                model.openDrive()
                            }
                        case .off:
                            GlassPillButton(title: "Open System Settings", prominent: true) {
                                model.finder.openSystemSettings()
                            }
                        default:
                            GlassPillButton(title: "Add to Finder", prominent: true) {
                                Task { await model.addToFinder() }
                            }
                            .disabled(model.working || !model.status.connected)
                        }
                    }
                    Divider().overlay(Theme.border)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Space on this Mac").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                            Text("\(Fmt.bytes(model.finder.onMacBytes)) currently materialized")
                                .font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.48))
                        }
                        Spacer()
                        GlassPillButton(title: "Free Up Space…", icon: "sparkles") {
                            confirmClear = true
                        }
                        .disabled(model.working || model.finder.state != .on)
                    }
                    Divider().overlay(Theme.border)
                    HStack {
                        Spacer()
                        Button("Remove Sealdrive from Finder…", role: .destructive) { confirmRemove = true }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.danger)
                            .disabled(model.working || model.finder.state == .none)
                    }
                    .padding(.top, 2)
                }

                // General card
                settingsCard(title: "General") {
                    Toggle(isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) })) {
                        Text("Open Sealdrive at login")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .toggleStyle(.switch)
                    Divider().overlay(Theme.border)
                    settingsRow("Quick search shortcut", value: "⌃⌥O")
                    Divider().overlay(Theme.border)
                    HStack {
                        Text("Diagnostics").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                        Spacer()
                        GlassPillButton(title: "Show Engine Log", icon: "doc.text") {
                            NSWorkspace.shared.activateFileViewerSelecting([EngineClient.logURL])
                        }
                    }
                }

                // About card
                settingsCard(
                    title: "About",
                    footer: "Sealdrive encrypts your files on this Mac with rclone's crypt format and stores them in your own Google Drive."
                ) {
                    settingsRow("Version", value: AppConfig.version)
                    Divider().overlay(Theme.border)
                    settingsRow("Licence", value: "GPL-3.0, free and open source")
                }

                ErrorLine(text: error ?? model.message)
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 28)
        }
        .background(Theme.canvas)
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
            .background(Theme.canvas)
            .preferredColorScheme(.dark)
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

    private func settingsCard<Content: View>(
        title: String,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Color.white.opacity(0.42))
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 11) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .darkBentoCard(cornerRadius: 16)

            if let footer {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.46))
                    .padding(.horizontal, 4)
            }
        }
    }

    private func settingsRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
            Spacer()
            Text(value)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.white.opacity(0.58))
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
            Text("Change your Sealdrive password")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
            Text("Your other Macs keep working. Use the new password the next time you set up a Mac.")
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.58))
            PasswordFields(password: $password, confirm: $confirm, ready: $ready)
            ErrorLine(text: error)
            HStack {
                Spacer()
                GlassPillButton(title: "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                GlassPillButton(title: "Change Password", prominent: true) {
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
        .frame(width: 430)
        .background(Theme.canvas)
        .preferredColorScheme(.dark)
    }
}
