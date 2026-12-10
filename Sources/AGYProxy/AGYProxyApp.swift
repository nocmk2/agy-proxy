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
                try? await TunnelManager.reconnect(config: currentConfig, paths: paths)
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

    private static func makePortalTemplateIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setStrokeColor(NSColor.labelColor.cgColor)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let center = CGPoint(x: 8.2, y: 9.0)
            let rx: CGFloat = 3.8
            let ry: CGFloat = 6.2
            let tilt: CGFloat = -0.32
            let cosT = cos(tilt)
            let sinT = sin(tilt)

            func ellipsePoint(_ theta: CGFloat) -> CGPoint {
                let lx = rx * cos(theta)
                let ly = ry * sin(theta)
                return CGPoint(x: center.x + lx * cosT - ly * sinT, y: center.y + lx * sinT + ly * cosT)
            }

            // 1. Complete tilted portal ring
            let ring = CGMutablePath()
            for i in 0...72 {
                let pt = ellipsePoint(CGFloat(i) / 72.0 * .pi * 2)
                if i == 0 { ring.move(to: pt) } else { ring.addLine(to: pt) }
            }
            ring.closeSubpath()
            ctx.addPath(ring)
            ctx.setLineWidth(1.65)
            ctx.strokePath()

            // 2. Clear small visual gap on left crossing so beam clearly passes OVER left ring,
            // and keep right ring intact so beam passes BEHIND right ring.
            ctx.saveGState()
            ctx.setBlendMode(.clear)
            ctx.setLineWidth(3.2)
            ctx.move(to: CGPoint(x: 2.0, y: 5.9))
            ctx.addLine(to: CGPoint(x: 9.6, y: 9.6))
            ctx.strokePath()
            ctx.restoreGState()

            // 3. Draw beam: left segment (over left ring, entering portal) + right tip (exiting portal)
            ctx.setLineWidth(1.75)
            ctx.move(to: CGPoint(x: 1.8, y: 5.8))
            ctx.addLine(to: CGPoint(x: 9.6, y: 9.6))
            ctx.strokePath()

            // Exiting segment + sleek chevron to upper-right
            ctx.move(to: CGPoint(x: 13.4, y: 11.4))
            ctx.addLine(to: CGPoint(x: 16.0, y: 12.6))
            ctx.strokePath()

            ctx.setLineWidth(1.6)
            ctx.move(to: CGPoint(x: 13.2, y: 13.7))
            ctx.addLine(to: CGPoint(x: 16.2, y: 12.7))
            ctx.addLine(to: CGPoint(x: 14.9, y: 9.8))
            ctx.strokePath()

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
            image = Self.makePortalTemplateIcon()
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

        if config.mode == .sshTunnel {
            let logItem = NSMenuItem(title: "View Tunnel Log", action: #selector(openTunnelLogClicked), keyEquivalent: "")
            logItem.target = self
            menu.addItem(logItem)
        }

        menu.addItem(.separator())

        // Section 4: System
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
