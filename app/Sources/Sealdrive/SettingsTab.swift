import AppKit
import SwiftUI

struct SettingsTab: View {
    @EnvironmentObject var model: AppModel
    @State private var showPassword = false
    @State private var newRecoveryKey: String?
    @State private var confirmNewKey = false
    @State private var copiedDiagnostics = false
    @ObservedObject private var updates = Updates.shared
    @State private var confirmSignOut = false
    @State private var error: String?
    @State private var confirmClear = false
    @State private var confirmRemove = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Settings")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("Manage your storage account, encryption keys, and Finder integration.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                // Account card
                settingsCard(title: "Account") {
                    switch model.storageProvider {
                    case .cloudflare:
                        settingsRow("Cloudflare R2 bucket", value: model.account?.bucket ?? "—")
                    case .backblaze:
                        settingsRow("Backblaze B2 bucket", value: model.account?.bucket ?? "—")
                    case .dropbox:
                        settingsRow("Dropbox account", value: model.account?.email ?? "—")
                    case .google:
                        settingsRow("Google account", value: model.account?.email ?? "—")
                    }
                    // For Backblaze the name is the bucket again.
                    if let a = model.account, !a.name.isEmpty, model.storageProvider != .backblaze {
                        Hairline()
                        settingsRow("Name", value: a.name)
                    }
                    // Cloudflare and Backblaze have no account-wide usage figure.
                    if let a = model.account, model.storageProvider == .google || model.storageProvider == .dropbox {
                        Hairline()
                        settingsRow(
                            "\(model.storageProvider.name) used",
                            value: a.limitBytes > 0 ? "\(Fmt.bytes(a.usageBytes)) of \(Fmt.bytes(a.limitBytes))" : Fmt.bytes(a.usageBytes)
                        )
                    }
                    Hairline()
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
                    footer: "Your password unlocks Lockling on another Mac. The recovery key gets you back in if you forget the password. Neither ever leaves this Mac in readable form."
                ) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Password").font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                            Text("Encrypts your master key in \(model.storageProvider.name)").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        GlassPillButton(title: "Change Password…") { showPassword = true }
                    }
                    Hairline()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Recovery key").font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                            Text("32-character backup key for account recovery").font(.system(size: 11)).foregroundStyle(.secondary)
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
                            Text("Finder location").font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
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
                    Hairline()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Space on this Mac").font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                            Text("\(Fmt.bytes(model.finder.onMacBytes)) currently materialized")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        GlassPillButton(title: "Free Up Space…", icon: "sparkles") {
                            confirmClear = true
                        }
                        .disabled(model.working || model.finder.state != .on)
                    }
                    Hairline()
                    HStack {
                        Spacer()
                        Button("Remove Lockling from Finder…", role: .destructive) { confirmRemove = true }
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
                        Text("Open Lockling at login")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                    .toggleStyle(.switch)
                    Hairline()
                    settingsRow("Quick search shortcut", value: "⌃⌥O")
                    Hairline()
                    HStack {
                        Text("Diagnostics").font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                        Spacer()
                        GlassPillButton(title: copiedDiagnostics ? "Copied" : "Copy Diagnostics", icon: copiedDiagnostics ? "checkmark" : "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(model.engine.diagnostics, forType: .string)
                            copiedDiagnostics = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedDiagnostics = false }
                        }
                    }
                }

                // About card
                settingsCard(
                    title: "About",
                    footer: "Lockling encrypts your files on this Mac with rclone's crypt format and stores them in \(model.storageProvider.name)."
                ) {
                    HStack {
                        Text("Version").font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                        Text(AppConfig.version).font(.system(size: 13)).foregroundStyle(.secondary)
                        Spacer()
                        if updates.isAvailable {
                            GlassPillButton(title: "Check for Updates…", icon: "arrow.triangle.2.circlepath") {
                                updates.checkForUpdates(nil)
                            }
                            .disabled(!updates.canCheck)
                        }
                    }
                    Hairline()
                    settingsRow("Licence", value: "GPL-3.0, free and open source")
                    Hairline()
                    HStack {
                        Text("Lockling is free. If it helps you, you can buy me a coffee.")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                        Spacer()
                        GlassPillButton(title: "Support Lockling", icon: "cup.and.saucer.fill") {
                            if let url = URL(string: "https://buymeacoffee.com/0xs4n4tg") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }

                ErrorLine(text: error ?? model.message)
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 28)
        }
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
            .background(Surface.card)
            .tint(Palette.accent)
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
            Text("The downloaded copies of files you opened are removed from this Mac. They stay in Finder and in \(model.storageProvider.name), and download again when you open them. Files you keep on this Mac stay.")
        }
        .alert("Remove Lockling from Finder?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { Task { await model.removeFromFinder() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Lockling leaves Finder's sidebar and its copies on this Mac are removed. Your files stay in \(model.storageProvider.name). Add it back from here at any time.")
        }
        .alert("Sign out of Lockling?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Lockling leaves Finder and this Mac forgets your key. Your files stay safe in \(model.storageProvider.name). To sign back in you need your password or recovery key.")
        }
    }

    private func settingsCard<Content: View>(
        title: String,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cleanCard(radius: 14)

            if let footer {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func settingsRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
            Spacer()
            Text(value)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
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
            Text("Change your Lockling password")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.primary)
            Text("Your other Macs keep working. Use the new password the next time you set up a Mac.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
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
        .background(Surface.card)
        .tint(Palette.accent)
    }
}
