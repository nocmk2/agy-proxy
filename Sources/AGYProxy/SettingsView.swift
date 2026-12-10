import AGYProxyCore
import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

@Observable
final class SettingsViewModel {
    var config: ProxyConfig
    var bypassText: String
    var cliStatus: CLIWrapperStatus
    var statusBanner: String?
    var errorMessage: String?
    var isSaving = false

    private let store: ConfigStore
    private let onDidSave: () -> Void

    init(store: ConfigStore, onDidSave: @escaping () -> Void) {
        self.store = store
        self.onDidSave = onDidSave
        let loaded = store.load()
        self.config = loaded.config
        self.bypassText = loaded.bypass.serializedListFile
        self.cliStatus = CLIWrapperInstaller.status(config: loaded.config, paths: store.paths)
    }

    var parsedBypass: BypassRules {
        BypassRules.parse(text: bypassText)
    }

    func reload() {
        let loaded = store.load()
        config = loaded.config
        bypassText = loaded.bypass.serializedListFile
        cliStatus = CLIWrapperInstaller.status(config: loaded.config, paths: store.paths)
        errorMessage = nil
    }

    func save() {
        errorMessage = nil
        statusBanner = nil
        isSaving = true
        let bypass = parsedBypass
        let currentConfig = config
        let paths = store.paths

        Task {
            do {
                try store.save(config: currentConfig, bypass: bypass)
                LogStore.append(
                    "Settings saved (mode=\(currentConfig.mode.rawValue), endpoint=\(currentConfig.activeDisplayAddress), bypassRules=\(bypass.entries.count))",
                    to: paths.tunnelLogFile
                )
                if currentConfig.mode == .sshTunnel {
                    try TunnelManager.installOrUpdateTunnelAgent(config: currentConfig, paths: paths)
                    try await TunnelManager.reconnect(config: currentConfig, paths: paths)
                } else {
                    TunnelManager.stopManagedTunnel(paths: paths)
                }
                if CLIWrapperInstaller.status(config: currentConfig, paths: paths).isInstalled {
                    _ = try CLIWrapperInstaller.install(config: currentConfig, bypass: bypass, paths: paths)
                }
                cliStatus = CLIWrapperInstaller.status(config: currentConfig, paths: paths)
                statusBanner = "Saved and applied."
                onDidSave()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }

    func addCustomApp() {
        errorMessage = nil
        let panel = NSOpenPanel()
        panel.title = "Choose a macOS Application"
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let target = try ManagedAppTarget.inspectAppBundle(at: url)
            if config.targets.contains(where: { $0.bundleIdentifier == target.bundleIdentifier }) {
                errorMessage = "\(target.name) is already in the list."
                return
            }
            config.targets.append(target)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeTarget(id: String) {
        config.targets.removeAll { $0.id == id }
    }

    func restoreDefaultTargets() {
        let existingIDs = Set(config.targets.map(\.id))
        for item in ManagedAppTarget.defaultTargets where !existingIDs.contains(item.id) {
            config.targets.insert(item, at: 0)
        }
    }

    func resetDefaultBypass() {
        bypassText = BypassRules.default.serializedListFile
    }

    func installCLIWrapper() {
        errorMessage = nil
        statusBanner = nil
        do {
            let url = try CLIWrapperInstaller.install(config: config, bypass: parsedBypass, paths: store.paths)
            cliStatus = CLIWrapperInstaller.status(config: config, paths: store.paths)
            statusBanner = "Installed CLI wrapper at \(url.path)"
            onDidSave()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func uninstallCLIWrapper() {
        errorMessage = nil
        statusBanner = nil
        do {
            try CLIWrapperInstaller.uninstall(paths: store.paths)
            cliStatus = CLIWrapperInstaller.status(config: config, paths: store.paths)
            statusBanner = "Removed CLI wrapper."
            onDidSave()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func copyPathSnippet() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CLIWrapperInstaller.shellPathSnippet, forType: .string)
        statusBanner = "Copied PATH line to clipboard."
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsViewModel

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                proxyTab
                    .tabItem { Label("Proxy", systemImage: "network") }
                bypassTab
                    .tabItem { Label("NO_PROXY", systemImage: "checklist") }
                appsTab
                    .tabItem { Label("Apps", systemImage: "app.badge") }
                cliTab
                    .tabItem { Label("agy CLI", systemImage: "terminal") }
            }
            .padding(16)

            Divider()

            HStack(spacing: 12) {
                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.callout)
                        .lineLimit(2)
                } else if let status = model.statusBanner {
                    Label(status, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.callout)
                }
                Spacer()
                Button("Save & Apply") {
                    model.save()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isSaving)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(width: 600, height: 470)
    }

    private var proxyTab: some View {
        Form {
            Section("Proxy Source") {
                Picker("Mode", selection: $model.config.mode) {
                    ForEach(ProxyMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if model.config.mode == .directProxy {
                    Picker("Scheme", selection: $model.config.directProxy.scheme) {
                        Text("HTTP").tag(ProxyScheme.http)
                        Text("HTTPS").tag(ProxyScheme.https)
                    }
                    TextField("Proxy Host", text: $model.config.directProxy.host, prompt: Text("127.0.0.1"))
                    TextField("Proxy Port", value: $model.config.directProxy.port, format: .number.grouping(.never))
                } else {
                    TextField("SSH Host Alias", text: $model.config.sshTunnel.sshHost, prompt: Text("my-proxy-vps (from ~/.ssh/config)"))
                    TextField("Local Forward Port", value: $model.config.sshTunnel.localPort, format: .number.grouping(.never))
                    TextField("Remote Target Host", text: $model.config.sshTunnel.remoteHost, prompt: Text("127.0.0.1"))
                    TextField("Remote Target Port", value: $model.config.sshTunnel.remotePort, format: .number.grouping(.never))
                    Text("Managed via macOS LaunchAgent (KeepAlive=true) with automatic reconnect after sleep or network drop.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Connectivity Probe") {
                TextField("External URL (via proxy)", text: $model.config.probeExternalURL, prompt: Text("https://antigravity.google/"))
                TextField("Internal URL (direct via NO_PROXY, optional)", text: $model.config.probeDirectURL, prompt: Text("https://git.corp.example.com/"))
            }
        }
        .formStyle(.grouped)
    }

    private var bypassTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Bypass Rules (shared by Desktop Apps & agy CLI)")
                    .font(.headline)
                Spacer()
                Button("Reset Defaults") {
                    model.resetDefaultBypass()
                }
            }

            Text("One domain, CIDR, or IP per line. Leading-dot entries (e.g. .corp.example.com) match both apex and subdomains.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextEditor(text: $model.bypassText)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))

            VStack(alignment: .leading, spacing: 4) {
                Text("Generated NO_PROXY:")
                    .font(.caption.bold())
                Text(model.parsedBypass.noProxyValue)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        }
    }

    private var appsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Managed macOS Applications")
                    .font(.headline)
                Spacer()
                Button("Restore Built-ins") {
                    model.restoreDefaultTargets()
                }
                Button("Add Custom .app…") {
                    model.addCustomApp()
                }
            }

            List {
                ForEach(model.config.targets) { target in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(target.name)
                                    .font(.body.weight(.medium))
                                if !FileManager.default.fileExists(atPath: target.appPath) {
                                    Text("Not Installed")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.orange.opacity(0.18), in: Capsule())
                                }
                            }
                            Text("\(target.appPath) · \(target.bundleIdentifier)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            model.removeTarget(id: target.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
        }
    }

    private var cliTab: some View {
        Form {
            Section("Antigravity CLI (agy) Integration") {
                TextField("Real agy binary path", text: $model.config.cliBinaryPath, prompt: Text("~/.local/bin/agy"))

                LabeledContent("Real Binary") {
                    Text(model.cliStatus.realCLIExists ? "Found (\(model.cliStatus.realCLIPath))" : "Not found at \(model.cliStatus.realCLIPath)")
                        .foregroundStyle(model.cliStatus.realCLIExists ? .green : .secondary)
                }

                LabeledContent("Wrapper Status") {
                    if model.cliStatus.isUpToDate {
                        Text("Installed & Up-to-Date").foregroundStyle(.green)
                    } else if model.cliStatus.isInstalled {
                        Text("Installed (Update Available)").foregroundStyle(.orange)
                    } else {
                        Text("Not Installed").foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Button(model.cliStatus.isInstalled ? "Update Wrapper" : "Install Wrapper") {
                        model.installCLIWrapper()
                    }
                    if model.cliStatus.isInstalled {
                        Button("Uninstall Wrapper", role: .destructive) {
                            model.uninstallCLIWrapper()
                        }
                    }
                }
            }

            Section("Shell PATH Setup (~/.zshenv or ~/.zshrc)") {
                HStack {
                    Text(CLIWrapperInstaller.shellPathSnippet)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                    Spacer()
                    Button("Copy") {
                        model.copyPathSnippet()
                    }
                }
                Text("Place this line before ~/.local/bin in your PATH so running `agy` automatically enforces your proxy and NO_PROXY rules.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
