import AGYProxyCore
import AppKit
import SwiftUI
import os

private let logger = Logger(subsystem: "local.agy-proxy.menubar", category: "app")

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = ConfigStore(paths: .standard)
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    private var config = ProxyConfig()
    private var bypass = BypassRules.default
    private var endpointStatus = ProxyEndpointStatus(isReachable: false, mode: .directProxy, address: "127.0.0.1:7890", listenerPID: nil)
    private var appStates: [String: AppRunState] = [:]
    private var busyMessage: String?

    private var settingsWindow: NSWindow?
    private var settingsViewModel: SettingsViewModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        statusItem.menu = menu

        registerWorkspaceObservers()
        refreshSync()
        updateStatusIcon()
        let stateText = endpointStatus.isReachable ? "ready" : "unreachable"
        let pidText = endpointStatus.listenerPID.map { ", pid=\($0)" } ?? ""
        LogStore.append(
            "AGY Proxy started (mode=\(config.mode.rawValue), endpoint=\(endpointStatus.address), status=\(stateText)\(pidText), bypassRules=\(bypass.entries.count))",
            to: store.paths.tunnelLogFile
        )
        logger.info("AGY Proxy started")

        // On first launch (no config.json yet), open Settings so users can pick their proxy/SSH tunnel.
        if !FileManager.default.fileExists(atPath: store.paths.configFile.path) {
            openSettingsWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusItem.button?.performClick(nil)
        return false
    }

    private func registerWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter

        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier
            else { return }
            MainActor.assumeIsolated {
                guard let self, self.config.targets.contains(where: { $0.bundleIdentifier == bundleID }) else { return }
                self.refreshAsync()
            }
        }

        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier
            else { return }
            MainActor.assumeIsolated {
                guard let self, self.config.targets.contains(where: { $0.bundleIdentifier == bundleID }) else { return }
                self.refreshAsync()
            }
        }

        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSystemWake()
            }
        }
    }

    private func handleSystemWake() {
        let currentConfig = config
        guard currentConfig.mode == .sshTunnel else { return }
        let paths = store.paths
        Task {
            try? await Task.sleep(for: .seconds(2))
            let status = TunnelManager.checkStatus(config: currentConfig)
            if !status.isReachable {
                logger.notice("SSH tunnel unreachable after wake; reconnecting")
                LogStore.append("System woke with tunnel unreachable; triggering automatic reconnect", to: paths.tunnelLogFile)
                try? await TunnelManager.reconnect(config: currentConfig, paths: paths)
            } else {
                LogStore.append("System woke; SSH tunnel already healthy (\(status.address))", to: paths.tunnelLogFile)
            }
            refreshAsync()
        }
    }

    private func refreshSync() {
        let loaded = store.load()
        config = loaded.config
        bypass = loaded.bypass
        endpointStatus = TunnelManager.checkStatus(config: config)
        appStates = ProcessInspector.inspectStates(targets: config.targets, config: config, bypass: bypass)
    }

    private func refreshAsync() {
        let loaded = store.load()
        config = loaded.config
        bypass = loaded.bypass
        let currentConfig = config
        let currentBypass = bypass
        Task {
            let status = await Self.checkStatusAsync(config: currentConfig)
            let states = await Self.inspectStatesAsync(targets: currentConfig.targets, config: currentConfig, bypass: currentBypass)
            endpointStatus = status
            appStates = states
            updateStatusIcon()
        }
    }

    @concurrent
    private static func checkStatusAsync(config: ProxyConfig) async -> ProxyEndpointStatus {
        TunnelManager.checkStatus(config: config)
    }

    @concurrent
    private static func inspectStatesAsync(
        targets: [ManagedAppTarget],
        config: ProxyConfig,
        bypass: BypassRules
    ) async -> [String: AppRunState] {
        ProcessInspector.inspectStates(targets: targets, config: config, bypass: bypass)
    }

    private static func makeHoneycombTemplateIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            let origin = CGPoint(x: 9.0, y: 9.0)
            let spacing: CGFloat = 2.85
            let hexRadius: CGFloat = 2.28
            let sqrt3: CGFloat = sqrt(3.0)

            func roundedHexPath(center: CGPoint, radius: CGFloat, corner: CGFloat) -> CGPath {
                var pts: [CGPoint] = []
                for i in 0..<6 {
                    let a = CGFloat.pi / 2.0 + CGFloat(i) * (CGFloat.pi / 3.0)
                    pts.append(CGPoint(x: center.x + radius * cos(a), y: center.y + radius * sin(a)))
                }
                let p = CGMutablePath()
                for i in 0..<6 {
                    let prev = pts[(i + 5) % 6]
                    let curr = pts[i]
                    let next = pts[(i + 1) % 6]
                    let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
                    let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
                    let l1 = hypot(v1.x, v1.y)
                    let l2 = hypot(v2.x, v2.y)
                    let d = min(corner, l1 * 0.42, l2 * 0.42)
                    let pStart = CGPoint(x: curr.x + v1.x / l1 * d, y: curr.y + v1.y / l1 * d)
                    let pEnd = CGPoint(x: curr.x + v2.x / l2 * d, y: curr.y + v2.y / l2 * d)
                    if i == 0 { p.move(to: pStart) } else { p.addLine(to: pStart) }
                    p.addQuadCurve(to: pEnd, control: curr)
                }
                p.closeSubpath()
                return p
            }

            let coords: [(Int, Int, Bool)] = [
                (0, 0, true),
                (1, 0, false), (1, -1, false), (0, -1, false),
                (-1, 0, false), (-1, 1, false), (0, 1, false),
            ]

            for (q, r, isCenter) in coords {
                let cx = origin.x + spacing * (sqrt3 * CGFloat(q) + (sqrt3 / 2.0) * CGFloat(r))
                let cy = origin.y + spacing * (1.5 * CGFloat(r))
                let path = roundedHexPath(center: CGPoint(x: cx, y: cy), radius: isCenter ? hexRadius * 1.05 : hexRadius * 0.94, corner: 0.65)
                ctx.addPath(path)
                if isCenter {
                    ctx.setFillColor(NSColor.labelColor.cgColor)
                    ctx.fillPath()
                } else {
                    ctx.setStrokeColor(NSColor.labelColor.cgColor)
                    ctx.setLineWidth(1.15)
                    ctx.strokePath()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let image: NSImage?
        if busyMessage != nil {
            image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "AGY Proxy")
            image?.isTemplate = true
        } else if endpointStatus.isReachable {
            image = Self.makeHoneycombTemplateIcon()
        } else {
            image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "AGY Proxy")
            image?.isTemplate = true
        }
        button.image = image
        let modeText = config.mode == .sshTunnel ? "SSH Tunnel" : "Proxy"
        button.toolTip = endpointStatus.isReachable
            ? "AGY Proxy — \(modeText) Ready (\(endpointStatus.address))"
            : "AGY Proxy — \(modeText) Unreachable (\(endpointStatus.address))"
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshSync()
        updateStatusIcon()
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        if let busyMessage {
            let busyItem = NSMenuItem(title: busyMessage, action: nil, keyEquivalent: "")
            busyItem.isEnabled = false
            menu.addItem(busyItem)
            menu.addItem(.separator())
        }

        // Section 1: Proxy / Tunnel
        let modePrefix = config.mode == .sshTunnel ? "SSH Tunnel" : "Proxy"
        let pidSuffix = endpointStatus.listenerPID.map { " (PID \($0))" } ?? ""
        let headerTitle = if endpointStatus.isReachable {
            "● \(modePrefix) Ready · \(endpointStatus.address)\(pidSuffix)"
        } else {
            "○ \(modePrefix) Unreachable · \(endpointStatus.address)"
        }
        let header = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if config.mode == .sshTunnel {
            let reconnectItem = NSMenuItem(
                title: endpointStatus.isReachable ? "Reconnect SSH Tunnel" : "Connect SSH Tunnel",
                action: #selector(reconnectTunnelClicked),
                keyEquivalent: ""
            )
            reconnectItem.target = self
            reconnectItem.isEnabled = busyMessage == nil
            menu.addItem(reconnectItem)
        }

        menu.addItem(.separator())

        // Section 2: Managed Apps
        for target in config.targets {
            let state = appStates[target.id] ?? .stopped
            addMenuItems(for: target, state: state)
        }

        menu.addItem(.separator())

        // Section 3: Diagnostics & Config
        let probeItem = NSMenuItem(title: "Probe Connectivity…", action: #selector(probeClicked), keyEquivalent: "")
        probeItem.target = self
        probeItem.isEnabled = busyMessage == nil
        menu.addItem(probeItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsClicked), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let bypassItem = NSMenuItem(title: "Edit NO_PROXY File", action: #selector(editNoProxyClicked), keyEquivalent: "")
        bypassItem.target = self
        menu.addItem(bypassItem)

        let logItem = NSMenuItem(title: "View Activity & Tunnel Log", action: #selector(openTunnelLogClicked), keyEquivalent: "")
        logItem.target = self
        menu.addItem(logItem)

        menu.addItem(.separator())

        // Section 4: System
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let updateItem = NSMenuItem(
            title: "Check for Updates… (v\(appVersion))",
            action: #selector(checkForUpdatesClicked),
            keyEquivalent: ""
        )
        updateItem.target = self
        updateItem.isEnabled = busyMessage == nil
        menu.addItem(updateItem)

        let loginItem = NSMenuItem(title: "Start at Login", action: #selector(toggleLoginItemClicked), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = TunnelManager.isLoginItemEnabled(paths: store.paths) ? .on : .off
        menu.addItem(loginItem)

        let quitItem = NSMenuItem(title: "Quit AGY Proxy", action: #selector(quitClicked), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func addMenuItems(for target: ManagedAppTarget, state: AppRunState) {
        switch state {
        case .missing:
            let item = NSMenuItem(title: "\(target.name) (Not Installed)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)

        case .stopped:
            let item = NSMenuItem(title: "Launch \(target.name)", action: #selector(launchTargetClicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = target.id
            item.isEnabled = busyMessage == nil
            menu.addItem(item)

        case .proxied:
            let focusItem = NSMenuItem(title: "✓ \(target.name) (Proxied)", action: #selector(launchTargetClicked(_:)), keyEquivalent: "")
            focusItem.target = self
            focusItem.representedObject = target.id
            focusItem.isEnabled = busyMessage == nil
            menu.addItem(focusItem)

            let restartItem = NSMenuItem(title: "    Restart \(target.name)", action: #selector(restartTargetClicked(_:)), keyEquivalent: "")
            restartItem.target = self
            restartItem.representedObject = target.id
            restartItem.isEnabled = busyMessage == nil
            menu.addItem(restartItem)

        case .outdated:
            let item = NSMenuItem(title: "⚠ Restart \(target.name) (Apply Updated NO_PROXY)", action: #selector(restartTargetClicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = target.id
            item.isEnabled = busyMessage == nil
            menu.addItem(item)

        case .direct:
            let item = NSMenuItem(title: "⚠ Restart \(target.name) (Running Direct)", action: #selector(restartTargetClicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = target.id
            item.isEnabled = busyMessage == nil
            menu.addItem(item)
        }
    }

    private func openSettingsWindow() {
        if let existing = settingsWindow {
            settingsViewModel?.reload()
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let vm = SettingsViewModel(store: store) { [weak self] in
            self?.refreshAsync()
        }
        settingsViewModel = vm

        let hosting = NSHostingController(rootView: SettingsView(model: vm))
        let window = NSWindow(contentViewController: hosting)
        window.title = "AGY Proxy Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func showAlert(title: String, message: String, style: NSAlert.Style = .informational) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func askRestartConfirmation(title: String, message: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "Restart with Proxy")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func reconnectTunnelClicked() {
        let currentConfig = config
        let paths = store.paths
        busyMessage = "Reconnecting SSH tunnel…"
        updateStatusIcon()
        Task {
            do {
                try await TunnelManager.reconnect(config: currentConfig, paths: paths)
            } catch {
                showAlert(title: "SSH Tunnel Failed", message: error.localizedDescription, style: .critical)
            }
            busyMessage = nil
            refreshSync()
            updateStatusIcon()
        }
    }

    @objc private func launchTargetClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let target = config.targets.first(where: { $0.id == id })
        else { return }
        launch(target: target, restart: false)
    }

    @objc private func restartTargetClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let target = config.targets.first(where: { $0.id == id })
        else { return }
        launch(target: target, restart: true)
    }

    private func launch(target: ManagedAppTarget, restart: Bool) {
        let currentConfig = config
        let currentBypass = bypass
        let paths = store.paths

        busyMessage = restart ? "Restarting \(target.name)…" : "Launching \(target.name)…"
        updateStatusIcon()

        Task {
            do {
                try await ProcessInspector.launch(
                    target: target,
                    config: currentConfig,
                    bypass: currentBypass,
                    paths: paths,
                    restartIfRunning: restart
                )
            } catch AppLaunchError.runningConflict(let state, let name) {
                busyMessage = nil
                updateStatusIcon()
                let msg = AppLaunchError.runningConflict(state, name).localizedDescription
                if askRestartConfirmation(title: "Restart \(name)?", message: msg) {
                    launch(target: target, restart: true)
                    return
                }
            } catch {
                showAlert(title: "Unable to Launch \(target.name)", message: error.localizedDescription, style: .critical)
            }
            busyMessage = nil
            refreshSync()
            updateStatusIcon()
        }
    }

    @objc private func probeClicked() {
        let currentConfig = config
        let currentBypass = bypass
        busyMessage = "Probing connectivity…"
        updateStatusIcon()

        Task {
            let report = await ProbeRunner.run(config: currentConfig, bypass: currentBypass)
            LogStore.append("Probe result:\n\(report.summaryText)", to: store.paths.tunnelLogFile)
            busyMessage = nil
            refreshSync()
            updateStatusIcon()
            showAlert(
                title: report.allSucceeded ? "Connectivity Probe Passed" : "Connectivity Probe Reported Issues",
                message: report.summaryText,
                style: report.allSucceeded ? .informational : .warning
            )
        }
    }

    @objc private func openSettingsClicked() {
        openSettingsWindow()
    }

    @objc private func editNoProxyClicked() {
        if !FileManager.default.fileExists(atPath: store.paths.noProxyFile.path) {
            try? store.save(config: config, bypass: bypass)
        }
        NSWorkspace.shared.open(store.paths.noProxyFile)
    }

    @objc private func openTunnelLogClicked() {
        let logURL = store.paths.tunnelLogFile
        try? FileManager.default.createDirectory(at: store.paths.logsDir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: Data())
        }
        NSWorkspace.shared.open(logURL)
    }

    @objc private func checkForUpdatesClicked() {
        let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let currentConfig = config
        let currentBypass = bypass
        let logURL = store.paths.tunnelLogFile
        busyMessage = "Checking for updates…"
        updateStatusIcon()

        Task {
            do {
                let result = try await UpdateChecker.checkLatest(
                    currentVersion: currentVersion,
                    proxyConfig: currentConfig,
                    bypass: currentBypass
                )
                busyMessage = nil
                updateStatusIcon()

                if result.isUpdateAvailable {
                    LogStore.append("Update available: v\(result.currentVersion) -> v\(result.latestVersion)", to: logURL)
                    showUpdateAvailableAlert(result)
                } else {
                    LogStore.append("Update check: up to date (v\(result.currentVersion))", to: logURL)
                    showAlert(
                        title: "You’re Up to Date",
                        message: "AGY Proxy v\(result.currentVersion) is the latest stable release."
                    )
                }
            } catch {
                busyMessage = nil
                updateStatusIcon()
                LogStore.append("Update check failed: \(error.localizedDescription)", to: logURL)
                showAlert(title: "Update Check Failed", message: error.localizedDescription, style: .warning)
            }
        }
    }

    private func showUpdateAvailableAlert(_ result: UpdateCheckResult) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "AGY Proxy v\(result.latestVersion) Available"
        let summary = result.releaseNotes.isEmpty
            ? "You are currently running v\(result.currentVersion)."
            : "Current version: v\(result.currentVersion)\n\n\(String(result.releaseNotes.prefix(600)))"
        alert.informativeText = summary

        if let downloadURL = result.downloadURL {
            alert.addButton(withTitle: "Download DMG")
            alert.addButton(withTitle: "View Release Page")
            alert.addButton(withTitle: "Later")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                NSWorkspace.shared.open(downloadURL)
            } else if response == .alertSecondButtonReturn {
                NSWorkspace.shared.open(result.releaseURL)
            }
        } else {
            alert.addButton(withTitle: "View Release Page")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(result.releaseURL)
            }
        }
    }

    @objc private func toggleLoginItemClicked() {
        let next = !TunnelManager.isLoginItemEnabled(paths: store.paths)
        let executablePath = Bundle.main.executablePath ?? "/Applications/AGY Proxy.app/Contents/MacOS/AGYProxy"
        do {
            try TunnelManager.setLoginItemEnabled(next, executablePath: executablePath, paths: store.paths)
        } catch {
            showAlert(title: "Failed to Update Login Item", message: error.localizedDescription, style: .warning)
        }
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }
}

@main
struct AGYProxyMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
