import SwiftUI
import AppKit
import Foundation
import Network
import Carbon
import Combine
import UniformTypeIdentifiers

// MARK: - App entry

@main
struct GateSwitchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // A pure menu-bar app. The panel is presented by AppKit below so the
        // click -> window path does not depend on SwiftUI's MenuBarExtra,
        // which can silently fail to present on macOS 13.0.
        Settings { EmptyView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = GatewayModel()
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        applyAppearance()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = GatewayMenuIcon.image(isOn: model.isOn)
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = tooltip
        }

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.appearance = currentAppearance
        // Keep the shell stable; switching pages only replaces the scrollable body.
        let host = NSHostingController(rootView: RootView().environmentObject(model))
        host.sizingOptions = []
        popover.contentViewController = host

        model.objectWillChange
            .debounce(for: .milliseconds(40), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let button = self.statusItem.button else { return }
                let title = self.model.menuTitle
                button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
                button.image = GatewayMenuIcon.image(isOn: self.model.isOn)
                button.title = title
                button.toolTip = self.tooltip
            }
            .store(in: &cancellables)

        model.$themeIsDark
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyAppearance() }
            .store(in: &cancellables)

    }

    private var currentAppearance: NSAppearance {
        NSAppearance(named: model.themeIsDark ? .darkAqua : .aqua)!
    }

    private func applyAppearance() {
        let appearance = currentAppearance
        NSApp.appearance = appearance
        popover?.appearance = appearance
    }

    private var tooltip: String {
        model.statusText
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        let available = (button.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 820
        popover.contentSize = NSSize(width: 364, height: min(476, floor(available * 0.60)))
        model.refresh(silent: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Right-click is a second, independent way in if the panel ever misbehaves.
    private func showContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = NSMenu()
        let toggle = NSMenuItem(
            title: model.isOn ? "切回\(model.offName)" : "切换到\(model.onName)",
            action: #selector(quickToggle), keyEquivalent: ""
        )
        toggle.target = self
        menu.addItem(toggle)
        let refresh = NSMenuItem(title: "刷新状态", action: #selector(quickRefresh), keyEquivalent: "")
        refresh.target = self
        menu.addItem(refresh)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 GateSwitch", action: #selector(quitApp), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func quickToggle() { model.setOn(!model.isOn) }
    @objc private func quickRefresh() { model.refresh() }
    @objc private func quitApp() { NSApp.terminate(nil) }
}

// MARK: - Small value types

enum SettingsPage: String, CaseIterable {
    case gateways = "网关", profiles = "方案", dns = "DNS 与恢复", general = "通用"
}

enum Panel: String, CaseIterable, Identifiable {
    case settings, diagnostics, history, about
    var id: String { rawValue }
}

struct SimpleError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct HistoryEntry: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    var kind: String      // on / off / restore / error
    var title: String
    var detail: String
}

struct DiagnosticResult: Identifiable {
    var id = UUID()
    var title: String
    var target: String
    var ok: Bool
    var detail: String
}

// MARK: - Global hot key (Carbon, no Accessibility permission required)

final class GlobalHotKey {
    static let shared = GlobalHotKey()

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var callback: (() -> Void)?
    private(set) var isRegistered = false
    private let signature: OSType = 0x47535447   // "GSTG"
    private let identifier: UInt32 = 1

    func register(callback: @escaping () -> Void) {
        unregister()
        self.callback = callback
        var spec = [EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )]
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(
            GetApplicationEventTarget(), Self.handler, 1, &spec, userData, &eventHandler
        )
        guard installed == noErr else { return }
        let id = EventHotKeyID(signature: signature, id: identifier)
        let registered = RegisterEventHotKey(
            UInt32(kVK_ANSI_G),
            UInt32(cmdKey | optionKey),
            id,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if registered == noErr {
            isRegistered = true
        } else {
            unregister()
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
        isRegistered = false
        callback = nil
    }

    // Only one event type and one hot key are registered, so any callback is ours.
    private static let handler: EventHandlerUPP = { _, _, userData -> OSStatus in
        guard let userData else { return noErr }
        let target = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
        DispatchQueue.main.async { target.callback?() }
        return noErr
    }
}

// MARK: - Menu bar icon

enum GatewayMenuIcon {
    static func image(isOn: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let alpha: CGFloat = isOn ? 1.0 : 0.38
            NSColor.black.withAlphaComponent(alpha).setStroke()
            NSColor.black.withAlphaComponent(alpha).setFill()

            let inset = rect.insetBy(dx: 1.25, dy: 1.25)
            let midX = inset.midX
            let midY = inset.midY
            let diamondR: CGFloat = 3.1

            let line = NSBezierPath()
            line.lineWidth = 1.6
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            line.move(to: NSPoint(x: inset.minX, y: midY))
            line.line(to: NSPoint(x: midX - diamondR, y: midY))
            line.stroke()

            let diamond = NSBezierPath()
            diamond.lineWidth = 1.6
            diamond.lineCapStyle = .round
            diamond.lineJoinStyle = .round
            diamond.move(to: NSPoint(x: midX, y: midY - diamondR))
            diamond.line(to: NSPoint(x: midX + diamondR, y: midY))
            diamond.line(to: NSPoint(x: midX, y: midY + diamondR))
            diamond.line(to: NSPoint(x: midX - diamondR, y: midY))
            diamond.close()
            // A filled node reads as "routing through the soft router".
            if isOn { diamond.fill() }
            diamond.stroke()

            let outbound = NSBezierPath()
            outbound.lineWidth = 1.6
            outbound.lineCapStyle = .round
            outbound.lineJoinStyle = .round
            outbound.move(to: NSPoint(x: midX + diamondR, y: midY))
            outbound.line(to: NSPoint(x: inset.maxX, y: midY))
            outbound.stroke()

            let arrow = NSBezierPath()
            arrow.lineWidth = 1.6
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            let tipX = inset.maxX
            arrow.move(to: NSPoint(x: tipX - 3.3, y: midY - 2.6))
            arrow.line(to: NSPoint(x: tipX, y: midY))
            arrow.line(to: NSPoint(x: tipX - 3.3, y: midY + 2.6))
            arrow.stroke()

            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - Model

final class GatewayModel: ObservableObject {
    static let helperPath = "/usr/local/libexec/soft-router-toggle"
    static let sudoersPath = "/etc/sudoers.d/soft-router-toggle"
    static let legacySuite = "com.ming.SoftRouterToggle"
    static let homeSSIDKey = "homeSSID"
    static let defaultOnGateway = ""
    static let defaultOffGateway = ""
    static let defaultService = "Wi-Fi"
    static let defaultOnLabel = "软路由"
    static let defaultOffLabel = "主路由"

    static let dnsModeKey = "dnsMode"
    static let customDNSKey = "customDNS"
    static let onLabelKey = "onLabel"
    static let offLabelKey = "offLabel"
    static let hotKeyEnabledKey = "hotKeyEnabled"
    static let themeIsDarkKey = "themeIsDark"
    static let historyKey = "history"
    static let historyLimit = 30

    @Published var isOn = false
    @Published var currentRouter = ""
    @Published var currentIP = ""
    @Published var currentMask = ""
    @Published var currentDNS = ""
    @Published var currentSSID = ""
    @Published var service: String
    @Published var onGateway: String
    @Published var offGateway: String
    @Published var onLabel: String
    @Published var offLabel: String
    @Published var dnsMode: String
    @Published var customDNS: String
    @Published var launchAtLogin = false
    @Published var hotKeyEnabled: Bool
    @Published var themeIsDark: Bool
    @Published var helperReady = false
    @Published var busy = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published var activePanel: Panel?
    @Published var settingsPage: SettingsPage = .gateways
    @Published var services: [String] = []
    @Published var history: [HistoryEntry] = []
    @Published var diagnostics: [DiagnosticResult] = []
    @Published var diagnosing = false
    @Published var gatewayReachability: String?
    @Published var profiles: [NetworkProfile] = []
    @Published var selectedID = UUID()
    @Published var profileName = "家里"
    @Published var failoverEnabled = false
    @Published var menuMode = "icon"
    @Published var readings: [String: String] = [:]
    @Published var missedChecks = 0
    private var monitor = FailoverMonitor()
    @Published private(set) var managesManual = true
    private var lastProbe = Date.distantPast

    var menuTitle: String {
        switch menuMode {
        case "name":
            if currentRouter.isEmpty { return "—" }
            if currentRouter == onGateway { return String(onName.prefix(12)) }
            if currentRouter == offGateway { return String(offName.prefix(12)) }
            return "其他网关"
        case "latency": return readings[currentRouter] ?? "—"
        default: return ""
        }
    }
    @Published var lastUpdated = Date()

    private var refreshTimer: Timer?
    private var toastTimer: Timer?
    private let pathMonitor = NWPathMonitor()
    // Invalidates a status poll that started before a toggle, so it cannot
    // write the old gateway back over the knob while it is sliding.
    private var epoch = 0
    private var refreshInFlight = false
    @Published private var applyInFlight = false
    var changingNetwork: Bool { applyInFlight || dhcpRestoreInFlight }
    private var manualRefreshPending = false
    private var applyToken = 0
    @Published private var dhcpRestoreInFlight = false
    private var diagnosticsToken = 0
    private var reachabilityToken = 0
    // A refresh loop must not keep asking for the admin password. At most one
    // install attempt is made until the user acts or the helper becomes ready.
    private var dhcpInstallAttempted = false
    private var networkPathSatisfied = true
    private var offlineDHCPRestoreSettled = false
    // Remembered only after a successful manual switch, never as an empty value.
    private var homeSSID = ""
    private var lastManual: InterfaceSnapshot?

    // Static caches: the service list and helper probe almost never change, but
    // they used to fork a process on every 3-second refresh.
    private static var cachedServices: [String] = []
    private static var helperCheck: (ready: Bool, at: Date)?
    private static let helperCacheLifetime: TimeInterval = 15

    private static let workQueue = DispatchQueue(label: "com.ming.GateSwitch.network", qos: .userInitiated)
    private static let ioQueue = DispatchQueue(label: "com.ming.GateSwitch.io", attributes: .concurrent)
    /// Hold popover layout changes until the knob has finished sliding.
    private static let switchAnimationDuration: TimeInterval = 0.35

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    static var buildVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    var onName: String { onLabel.isEmpty ? Self.defaultOnLabel : onLabel }
    var offName: String { offLabel.isEmpty ? Self.defaultOffLabel : offLabel }

    init() {
        Self.migrateDefaultsIfNeeded()
        let d = UserDefaults.standard
        service = d.string(forKey: "service") ?? Self.defaultService
        onGateway = d.string(forKey: "onGateway") ?? Self.defaultOnGateway
        offGateway = d.string(forKey: "offGateway") ?? Self.defaultOffGateway
        onLabel = d.string(forKey: Self.onLabelKey) ?? Self.defaultOnLabel
        offLabel = d.string(forKey: Self.offLabelKey) ?? Self.defaultOffLabel
        customDNS = d.string(forKey: Self.customDNSKey) ?? ""
        if let mode = d.string(forKey: Self.dnsModeKey), ["follow", "custom", "keep"].contains(mode) {
            dnsMode = mode
        } else {
            // Migrate the 1.0.x boolean "syncDNS" into the new three-way mode.
            dnsMode = (d.object(forKey: "syncDNS") == nil || d.bool(forKey: "syncDNS")) ? "follow" : "keep"
        }
        homeSSID = d.string(forKey: Self.homeSSIDKey) ?? ""
        if homeSSID.lowercased() == "<redacted>" { homeSSID = "" }
        hotKeyEnabled = d.bool(forKey: Self.hotKeyEnabledKey)
        // Dark is the default so an upgrade keeps the look it shipped with.
        themeIsDark = d.object(forKey: Self.themeIsDarkKey) == nil
            ? true : d.bool(forKey: Self.themeIsDarkKey)
        history = Self.loadHistory()
        menuMode = d.string(forKey: "menuMode") ?? "icon"
        managesManual = d.object(forKey: "managesManual") == nil
            ? (!onGateway.isEmpty && !offGateway.isEmpty) : d.bool(forKey: "managesManual")
        if let data = d.data(forKey: "profiles.v1"),
           let saved = try? JSONDecoder().decode([NetworkProfile].self, from: data), !saved.isEmpty {
            profiles = saved
            loadProfile(saved.first { $0.id.uuidString == d.string(forKey: "selectedProfile") } ?? saved[0])
        } else {
            profiles = [activeProfile]
            saveProfiles()
        }
        Self.migrateLaunchAgentIfNeeded()
        launchAtLogin = FileManager.default.fileExists(atPath: Self.launchAgentURL.path)
        services = [service]
        refresh(silent: true)
        // Slower polling + path-monitor driven refreshes: the old 3s timer
        // spawned 6-8 processes per tick for information that rarely changes.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.refresh(silent: true)
        }
        if let timer = refreshTimer {
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
        }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            // networksetup stays on workQueue; the callback only asks for a refresh.
            DispatchQueue.main.async {
                guard let self else { return }
                let satisfied = (path.status == .satisfied)
                if satisfied {
                    self.offlineDHCPRestoreSettled = false
                }
                self.networkPathSatisfied = satisfied
                self.refresh(silent: true)
            }
        }
        pathMonitor.start(queue: Self.workQueue)
        if hotKeyEnabled { setHotKeyEnabled(true) }

    }

    deinit {
        pathMonitor.cancel()
        refreshTimer?.invalidate()
        toastTimer?.invalidate()
    }

    private var activeProfile: NetworkProfile {
        NetworkProfile(id: selectedID, name: profileName, service: service, onGateway: onGateway,
                       offGateway: offGateway, onLabel: onLabel, offLabel: offLabel, dnsMode: dnsMode,
                       customDNS: customDNS, homeSSID: homeSSID, failover: failoverEnabled)
    }

    private func loadProfile(_ item: NetworkProfile) {
        selectedID = item.id
        profileName = item.name
        service = item.service
        onGateway = item.onGateway
        offGateway = item.offGateway
        onLabel = item.onLabel
        offLabel = item.offLabel
        dnsMode = item.dnsMode
        customDNS = item.customDNS
        homeSSID = item.homeSSID
        failoverEnabled = item.failover
    }

    private func saveProfiles() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: "profiles.v1")
            defaults.set(selectedID.uuidString, forKey: "selectedProfile")
        }
    }

    func chooseProfile(_ id: UUID) {
        guard !changingNetwork, id != selectedID, let item = profiles.first(where: { $0.id == id }) else { return }
        persist()
        loadProfile(item)
        if !services.contains(service) { services.append(service) }
        serviceChanged()
    }

    func createProfile() {
        guard !changingNetwork, profiles.count < 32 else { return }
        var number = profiles.count + 1
        while profiles.contains(where: { $0.name == "方案 \(number)" }) { number += 1 }
        let item = NetworkProfile(name: "方案 \(number)", service: service)
        profiles.append(item)
        chooseProfile(item.id)
    }

    func deleteProfile() {
        guard !changingNetwork, let next = profiles.first(where: { $0.id != selectedID }) else { return }
        let previous = selectedID
        chooseProfile(next.id)
        profiles.removeAll { $0.id == previous }
        saveProfiles()
    }

    func transferProfiles(importing: Bool) {
        guard !changingNetwork else { return }
        let panel: NSSavePanel = importing ? NSOpenPanel() : NSSavePanel()
        panel.allowedContentTypes = [.json]
        if !importing { panel.nameFieldStringValue = "GateSwitch.json" }
        panel.message = importing ? "新增方案，不覆盖现有配置。导入的自动回退默认关闭。" : "导出所有网络方案，包含网关、DNS 和记住的 Wi-Fi 名称。请妥善保管。"
        guard panel.runModal() == .OK, let url = panel.url, !changingNetwork else { return }
        do {
            persist()
            if importing {
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                let data = try file.read(upToCount: 262145) ?? Data()
                let items = try ProfileArchive.imported(data, into: profiles)
                profiles.append(contentsOf: items)
                saveProfiles()
                statusMessage = "已新增 \(items.count) 个方案，当前网络未更改"
            } else {
                try ProfileArchive(profiles: profiles).export().write(to: url, options: .atomic)
                statusMessage = "已导出 \(profiles.count) 个方案"
            }
            errorMessage = nil
        } catch {
            statusMessage = nil
            errorMessage = error.localizedDescription
        }
    }

    func persist() {
        let d = UserDefaults.standard
        if let index = profiles.firstIndex(where: { $0.id == selectedID }), profiles[index] != activeProfile {
            profiles[index] = activeProfile
        }
        saveProfiles()
        d.set(menuMode, forKey: "menuMode")
        d.set(managesManual, forKey: "managesManual")
        d.set(service, forKey: "service")
        d.set(onGateway, forKey: "onGateway")
        d.set(offGateway, forKey: "offGateway")
        d.set(dnsMode, forKey: Self.dnsModeKey)
        d.set(customDNS, forKey: Self.customDNSKey)
        d.set(onLabel, forKey: Self.onLabelKey)
        d.set(offLabel, forKey: Self.offLabelKey)
        d.set(hotKeyEnabled, forKey: Self.hotKeyEnabledKey)
        d.set(themeIsDark, forKey: Self.themeIsDarkKey)
        // Keep the legacy key in sync so downgrading to 1.0.x loses nothing.
        d.set(dnsMode != "keep", forKey: "syncDNS")
        d.set(homeSSID, forKey: Self.homeSSIDKey)
    }

    func refresh(silent: Bool = false) {
        // The timer runs in .common, including while the switch is tracking.
        // networksetup / sudo must stay off the main thread or the knob freezes.
        guard !changingNetwork else { return }
        if refreshInFlight {
            if !silent { manualRefreshPending = true }
            return
        }
        refreshInFlight = true
        let started = epoch
        let serviceName = service
        Self.workQueue.async { [weak self] in
            let snapshot = Self.readSnapshot(service: serviceName, full: !silent)
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshInFlight = false
                if self.manualRefreshPending || self.service != serviceName {
                    self.manualRefreshPending = false
                    self.refresh()
                    return
                }
                guard !self.applyInFlight, !self.dhcpRestoreInFlight,
                      self.epoch == started, self.service == serviceName else { return }
                let changed = self.currentRouter != snapshot.router || self.currentIP != snapshot.ip || self.currentSSID != snapshot.ssid
                self.publish(snapshot, silent: silent)
                if changed || !silent || Date().timeIntervalSince(self.lastProbe) >= 10 { self.checkGatewayReachability() }
                self.restoreDHCPIfNeeded(snapshot: snapshot)
            }
        }
    }

    func serviceChanged() {
        epoch += 1
        managesManual = false
        persist()
        lastManual = nil
        statusMessage = nil
        errorMessage = nil
        clearMeasurements()
        currentIP = ""
        currentRouter = ""
        currentMask = ""
        currentDNS = ""
        currentSSID = ""
        isOn = false
        refresh()
    }

    private func restoreDHCPIfNeeded(snapshot: InterfaceSnapshot) {
        guard managesManual, Self.isIPv4(onGateway), Self.isIPv4(offGateway), onGateway != offGateway else { return }
        if snapshot.helperReady {
            dhcpInstallAttempted = false
        }
        let router: String
        let ip: String
        let mask: String
        let ssid: String
        if snapshot.hasInterface {
            guard snapshot.manual else { return }
            router = snapshot.router
            ip = snapshot.ip
            mask = snapshot.mask
            ssid = snapshot.ssid
        } else if !networkPathSatisfied, snapshot.manual,
                  snapshot.service == service,
                  let lastManual, lastManual.service == snapshot.service {
            // Disconnected after leaving home: keep the last known config long
            // enough to clear a leftover manual gateway.
            router = lastManual.router
            ip = lastManual.ip
            mask = lastManual.mask
            ssid = ""
        } else {
            return
        }
        // A live interface is authoritative. NWPathMonitor can briefly say
        // unsatisfied (VPN / Tailscale / sleep) even while Wi-Fi still has
        // an address; that must not be treated as leaving home.
        let home: Bool
        if snapshot.hasInterface {
            home = Self.isHomeNetwork(
                ssid: ssid,
                ip: ip,
                mask: mask,
                onGateway: onGateway,
                offGateway: offGateway,
                homeSSID: homeSSID
            )
        } else {
            home = false
        }
        // Match both the manual configuration mode and a known gateway.
        guard !home, Self.isHomeGateway(router, onGateway: onGateway, offGateway: offGateway) else { return }
        if !networkPathSatisfied {
            // One offline attempt per disconnected episode; user actions can
            // still ask for another one explicitly.
            guard !offlineDHCPRestoreSettled else { return }
        }
        if !snapshot.helperReady && dhcpInstallAttempted { return }
        let allowInstall = !snapshot.helperReady && !dhcpInstallAttempted
        if allowInstall {
            dhcpInstallAttempted = true
        }
        if !networkPathSatisfied {
            offlineDHCPRestoreSettled = true
        }
        startDHCPRestore(service: service, resetDNS: dnsMode != "keep", allowInstall: allowInstall)
    }

    func restoreManually() {
        startDHCPRestore(service: service, resetDNS: true, allowInstall: true, requested: true)
    }

    private func startDHCPRestore(service: String, resetDNS: Bool, allowInstall: Bool, requested: Bool = false) {
        guard !applyInFlight, !dhcpRestoreInFlight else { return }
        clearMeasurements()
        dhcpRestoreInFlight = true
        epoch += 1
        let serviceName = service
        Self.workQueue.async { [weak self] in
            let outcome = Self.performDHCPRestore(service: serviceName, resetDNS: resetDNS, allowInstall: allowInstall)
            DispatchQueue.main.async {
                guard let self else { return }
                self.dhcpRestoreInFlight = false
                guard !self.applyInFlight else { return }
                self.epoch += 1
                self.publish(outcome.snapshot, silent: true)
                switch outcome.result {
                case .success:
                    self.managesManual = false
                    self.persist()
                    if requested {
                        self.statusMessage = "已请求自动获取 IP 和 DNS"
                    } else if !outcome.snapshot.hasInterface {
                        // Offline after restore: forget cached manual state
                        // so the next refresh does not restore again. Keep
                        // live interface values that publish() just wrote.
                        self.lastManual = nil
                        self.statusMessage = "已离开方案网络，已恢复自动获取"
                    } else if !Self.isHomeNetwork(
                        ssid: outcome.snapshot.ssid,
                        ip: outcome.snapshot.ip,
                        mask: outcome.snapshot.mask,
                        onGateway: self.onGateway,
                        offGateway: self.offGateway,
                        homeSSID: self.homeSSID
                    ) {
                        self.statusMessage = "已离开方案网络，已恢复自动获取"
                    } else {
                        // False alarm: still on the home network.
                        self.statusMessage = nil
                    }
                    self.errorMessage = nil
                    self.gatewayReachability = nil
                    self.record(kind: "restore", title: "已恢复自动获取", detail: requested ? "手动恢复 IP 与 DNS" : "离开当前方案网络")
                case .failure(let error):
                    if !self.networkPathSatisfied {
                        // Do not keep retrying against a stale offline state.
                        self.lastManual = nil
                    }
                    self.statusMessage = nil
                    if self.errorMessage != error.localizedDescription {
                        self.errorMessage = error.localizedDescription
                    }
                    self.record(kind: "error", title: "恢复自动获取失败", detail: error.localizedDescription)
                }
            }
        }
    }

    var statusText: String {
        // Both empty used to compare equal and falsely report "connected".
        if onGateway.isEmpty && offGateway.isEmpty {
            return "先在设置里填好两个网关地址"
        }
        if !currentRouter.isEmpty, currentRouter == onGateway {
            return "已连接到\(onName)"
        }
        if !currentRouter.isEmpty, currentRouter == offGateway {
            return "已直连\(offName)"
        }
        if currentRouter.isEmpty {
            return "还没读到当前网关"
        }
        return "当前网关与设置不一致"
    }

    func setOn(_ on: Bool) {
        apply(router: on ? onGateway : offGateway)
    }

    func apply(router: String, automatic: Bool = false) {
        persist()
        guard Self.isIPv4(router), Self.isIPv4(onGateway), Self.isIPv4(offGateway) else {
            settingsPage = .gateways
            errorMessage = "请先在设置里填好两个合法的网关地址"
            activePanel = .settings
            return
        }
        guard onGateway != offGateway else {
            settingsPage = .gateways
            errorMessage = "两个网关地址不能相同"
            activePanel = .settings
            return
        }
        guard let dns = resolvedDNSValue(router: router) else {
            settingsPage = .dns
            errorMessage = "自定义 DNS 不是合法的 IPv4 地址，请在设置里修改"
            activePanel = .settings
            return
        }
        // Ignore a second click until this one finishes. isOn stays where the
        // knob already is, so the switch does not bounce back and forth.
        if applyInFlight || dhcpRestoreInFlight {
            return
        }

        // Move the knob now, before any process waits. busy / status stay put
        // until the slide finishes: a progress row resizes the popover and
        // cuts the animation off.
        isOn = (router == onGateway)
        let priorMonitor = monitor
        clearMeasurements()
        if automatic { monitor = priorMonitor }
        epoch += 1
        applyInFlight = true
        applyToken += 1
        let token = applyToken
        let serviceName = service
        let resetDNS = dnsMode != "keep"
        let rememberedSSID = homeSSID
        let currentOnGateway = onGateway
        let currentOffGateway = offGateway
        let requestedAt = Date()
        let expectedIP = automatic ? currentIP : nil
        let allowRecovery = managesManual

        Self.workQueue.async { [weak self] in
            let outcome = Self.performNetworkChange(
                service: serviceName,
                router: router,
                dns: dns,
                resetDNS: resetDNS,
                homeSSID: rememberedSSID,
                onGateway: currentOnGateway,
                offGateway: currentOffGateway,
                expectedIP: expectedIP,
                allowRecovery: allowRecovery
            )
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let remaining = Self.switchAnimationDuration - Date().timeIntervalSince(requestedAt)
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0.0, remaining)) { [weak self] in
                    self?.finishApply(outcome, router: router, token: token, automatic: automatic)
                }
            }
        }

        // Just after a fast result lands, so the progress row does not flash in
        // and resize the popover at the end of the slide.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.switchAnimationDuration + 0.05) { [weak self] in
            guard let self, self.applyToken == token, self.applyInFlight else { return }
            self.busy = true
            self.errorMessage = nil
            self.statusMessage = "正在切换网关…"
        }
    }

    private func finishApply(_ outcome: NetworkOutcome, router: String, token: Int, automatic: Bool) {
        guard applyToken == token else { return }
        let snapshot = outcome.snapshot
        epoch += 1
        applyInFlight = false
        busy = false
        publish(snapshot, silent: true)
        switch outcome.result {
        case .success:
            if !snapshot.hasInterface || snapshot.router != router {
                let message = snapshot.router.isEmpty ? "无法确认切换结果，请刷新网络信息" : "当前网关仍为 \(snapshot.router)，与目标不一致"
                errorMessage = message
                statusMessage = nil
                record(kind: "error", title: "切换结果不一致", detail: message)
            } else {
                if !snapshot.ssid.isEmpty {
                    homeSSID = snapshot.ssid
                }
                managesManual = true
                persist()
                statusMessage = automatic ? "已自动回退到\(offName)" : isOn ? "已切换到\(onName)" : "已切回\(offName)"
                errorMessage = nil
                record(kind: isOn ? "on" : "off",
                       title: automatic ? "自动回退到\(offName)" : isOn ? "切换到\(onName)" : "切回\(offName)",
                       detail: router)
                checkGatewayReachability()
            }
        case .failure(let error):
            if outcome.rejectedNotHome, !snapshot.helperReady, outcome.attemptedInstall {
                dhcpInstallAttempted = true
            }
            if outcome.restoredDHCP {
                statusMessage = "当前网络与方案不匹配，已恢复自动获取"
                managesManual = false
                persist()
                errorMessage = nil
                gatewayReachability = nil
                record(kind: "restore", title: "已恢复自动获取", detail: "与方案网络不匹配，拒绝切换")
            } else {
                statusMessage = nil
                errorMessage = error.localizedDescription
                record(kind: "error", title: "切换失败", detail: error.localizedDescription)
            }
        }
    }

    func gatewayEdited() {
        clearMeasurements()
        isOn = !currentRouter.isEmpty && currentRouter == onGateway
        statusMessage = nil
        errorMessage = nil
        persist()
    }

    private func publish(_ snapshot: InterfaceSnapshot, silent: Bool) {
        if services != snapshot.services { services = snapshot.services }
        if currentIP != snapshot.ip || currentRouter != snapshot.router || currentSSID != snapshot.ssid || currentMask != snapshot.mask || currentDNS != snapshot.dns {
            clearMeasurements()
            statusMessage = nil
        }
        if !snapshot.manual { lastManual = nil }
        else if snapshot.hasInterface { lastManual = snapshot }
        if currentIP != snapshot.ip { currentIP = snapshot.ip }
        if currentMask != snapshot.mask { currentMask = snapshot.mask }
        if currentRouter != snapshot.router { currentRouter = snapshot.router }
        if currentDNS != snapshot.dns { currentDNS = snapshot.dns }
        if currentSSID != snapshot.ssid { currentSSID = snapshot.ssid }
        let connected = !snapshot.router.isEmpty && snapshot.router == onGateway
        if isOn != connected { isOn = connected }
        if !silent {
            errorMessage = snapshot.hasInterface ? nil : "未读取到 \(snapshot.service) 的 IPv4 地址，请检查连接"
        }
        if helperReady != snapshot.helperReady { helperReady = snapshot.helperReady }
        if snapshot.helperReady {
            dhcpInstallAttempted = false
        }
        if launchAtLogin != snapshot.launchAtLogin { launchAtLogin = snapshot.launchAtLogin }
        lastUpdated = Date()
    }

    // MARK: - New features

    private func resolvedDNSValue(router: String) -> String? {
        switch dnsMode {
        case "custom":
            let value = customDNS.trimmingCharacters(in: .whitespacesAndNewlines)
            return Self.isIPv4(value) ? value : nil
        case "keep":
            return ""
        default:
            return router
        }
    }

    func toggleTheme() {
        themeIsDark.toggle()
        persist()
    }

    func setHotKeyEnabled(_ enabled: Bool) {
        hotKeyEnabled = enabled
        persist()
        if enabled {
            GlobalHotKey.shared.register { [weak self] in
                guard let self, !self.busy, !self.applyInFlight else { return }
                self.setOn(!self.isOn)
            }
        } else {
            GlobalHotKey.shared.unregister()
        }
    }

    func record(kind: String, title: String, detail: String = "") {
        var items = history
        items.insert(HistoryEntry(kind: kind, title: title, detail: detail), at: 0)
        if items.count > Self.historyLimit {
            items = Array(items.prefix(Self.historyLimit))
        }
        history = items
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: Self.historyKey)
    }

    static func loadHistory() -> [HistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let items = try? JSONDecoder().decode([HistoryEntry].self, from: data) else {
            return []
        }
        return items
    }

    func copyNetworkInfo() {
        let lines = [
            "GateSwitch 网络信息",
            "时间：\(Self.fullTime(Date()))",
            "网卡：\(service)",
            "Wi-Fi：\(currentSSID.isEmpty ? "—" : currentSSID)",
            "状态：\(statusText)",
            "当前网关：\(currentRouter.isEmpty ? "—" : currentRouter)",
            "本机 IP：\(currentIP.isEmpty ? "—" : currentIP)",
            "子网掩码：\(currentMask.isEmpty ? "—" : currentMask)",
            "DNS：\(currentDNS.isEmpty ? "自动获取" : currentDNS)"
        ]
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(lines.joined(separator: "\n"), forType: .string)
        showToast("网络信息已复制到剪贴板")
    }

    private func showToast(_ text: String) {
        statusMessage = text
        errorMessage = nil
        toastTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            guard let self, self.statusMessage == text else { return }
            self.statusMessage = nil
        }
        toastTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func updateFailover(_ enabled: Bool) {
        failoverEnabled = enabled
        monitor = FailoverMonitor()
        missedChecks = 0
        persist()
        refresh()
    }

    private func clearMeasurements() {
        readings = [:]
        missedChecks = 0
        monitor = FailoverMonitor()
        lastProbe = .distantPast
        diagnosticsToken += 1
        reachabilityToken += 1
        diagnosing = false
        diagnostics = []
        gatewayReachability = nil
    }

    func runDiagnostics() {
        guard !diagnosing, !changingNetwork else { return }
        diagnosing = true
        diagnostics = []
        diagnosticsToken += 1
        let token = diagnosticsToken
        let gateway = currentRouter
        let checks: [(String, String, String)] = [
            ("网关", gateway, "ping"),
            ("外网", "223.5.5.5", "ping"),
            ("DNS 解析", "example.com", "dns")
        ]
        Self.ioQueue.async { [weak self] in
            for (title, target, kind) in checks {
                let outcome = Self.diagnose(kind: kind, target: target)
                DispatchQueue.main.async {
                    guard let self, self.diagnosticsToken == token else { return }
                    self.diagnostics.append(DiagnosticResult(
                        title: title, target: target, ok: outcome.ok, detail: outcome.detail
                    ))
                }
            }
            DispatchQueue.main.async {
                guard let self, self.diagnosticsToken == token else { return }
                self.diagnosing = false
            }
        }
    }

    private func checkGatewayReachability() {
        let target = currentRouter
        let source = currentIP
        let mask = currentMask
        let primary = onGateway, backup = offGateway
        let targets = Set([target, primary, backup]).filter {
            NetworkPolicy.gatewayError(ip: source, mask: mask, router: $0) == nil
        }
        guard !targets.isEmpty else { return }
        if readings.isEmpty && targets.contains(target) { gatewayReachability = "正在检测网关…" }
        lastProbe = Date()
        reachabilityToken += 1
        let token = reachabilityToken
        Self.ioQueue.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            let results = Dictionary(uniqueKeysWithValues: targets.map { ($0, Self.probe($0, from: source)) })
            DispatchQueue.main.async {
                guard let self, self.reachabilityToken == token, !self.changingNetwork else { return }
                self.readings = results.mapValues { $0.detail }
                if let active = results[target] {
                    self.gatewayReachability = active.ok ? "网关可达 · \(active.detail)" : "网关\(active.detail)"
                }
                let eligible = self.failoverEnabled && self.managesManual && self.helperReady && self.networkPathSatisfied
                    && self.lastManual?.router == primary && target == primary && primary != backup
                    && results[primary]?.detail == "无响应" && results[backup] != nil
                    && Self.isHomeNetwork(ssid: self.currentSSID, ip: source, mask: mask, onGateway: primary,
                                          offGateway: backup, homeSSID: self.homeSSID)
                let trigger = self.monitor.observe(primaryOK: results[primary]?.ok == true,
                    backupOK: results[backup]?.ok == true, eligible: eligible, now: ProcessInfo.processInfo.systemUptime)
                self.missedChecks = self.monitor.failures
                if trigger { self.apply(router: backup, automatic: true) }
            }
        }
    }

    private static func probe(_ target: String, from source: String) -> (ok: Bool, detail: String) {
        let output = shellWithTimeout("/sbin/ping", ["-n", "-S", source, "-c", "1", "-t", "2", "-W", "1200", target], timeout: 3, includeFailure: true)
        if let ms = parsePingTime(output) { return (true, "\(ms) ms") }
        return (false, output.contains("100.0% packet loss") ? "无响应" : "检测失败")
    }

    private static func diagnose(kind: String, target: String) -> (ok: Bool, detail: String) {
        if kind == "dns" {
            let output = shellWithTimeout(
                "/usr/bin/dscacheutil", ["-q", "host", "-a", "name", target], timeout: 3
            )
            for raw in output.split(separator: "\n") {
                if let value = field(String(raw), prefix: "ip_address:"), !value.isEmpty {
                    return (true, value)
                }
            }
            return (false, "解析失败")
        }
        guard isIPv4(target) else { return (false, "地址无效") }
        let output = shellWithTimeout(
            "/sbin/ping", ["-c", "1", "-W", "1200", target], timeout: 2.5
        )
        if !output.contains("100.0% packet loss"), let ms = parsePingTime(output) {
            return (true, "\(ms) ms")
        }
        return (false, "不可达")
    }

    private static func parsePingTime(_ output: String) -> String? {
        guard let range = output.range(of: "time=") else { return nil }
        let tail = output[range.upperBound...]
        let number = tail.prefix(while: { $0.isNumber || $0 == "." })
        return number.isEmpty ? nil : String(number)
    }

    private static func shellWithTimeout(
        _ launchPath: String, _ arguments: [String], timeout: TimeInterval, includeFailure: Bool = false
    ) -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: launchPath)
        task.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        task.standardOutput = out
        task.standardError = err
        do {
            try task.run()
        } catch {
            return ""
        }
        let killer = DispatchWorkItem {
            if task.isRunning { task.terminate() }
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout, execute: killer)
        let (outData, _) = readPipes(out: out, err: err)
        task.waitUntilExit()
        killer.cancel()
        guard task.terminationStatus == 0 || includeFailure else { return "" }
        return String(data: outData, encoding: .utf8) ?? ""
    }

    /// Read both pipes concurrently. Reading after waitUntilExit() can deadlock
    /// once a child fills the pipe buffer; reading them one by one can too.
    private static func readPipes(out: Pipe, err: Pipe) -> (Data, Data) {
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        ioQueue.async {
            outData = out.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        ioQueue.async {
            errData = err.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.wait()
        return (outData, errData)
    }

    static func shortTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm:ss" : "M/d HH:mm"
        return formatter.string(from: date)
    }

    static func fullTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    // MARK: - Snapshots

    private struct InterfaceSnapshot {
        var service = ""
        var services: [String] = []
        var ip = ""
        var mask = ""
        var router = ""
        var dns = ""
        var ssid = ""
        var helperReady = false
        var launchAtLogin = false
        var hasInterface = false
        var manual = false
    }

    private struct NetworkOutcome {
        var result: Result<Void, Error>
        var snapshot: InterfaceSnapshot
        var restoredDHCP = false
        var rejectedNotHome = false
        var attemptedInstall = false
    }

    private struct RestoreOutcome {
        var result: Result<Void, Error>
        var snapshot: InterfaceSnapshot
    }

    private static func readSnapshot(service: String, full: Bool = false) -> InterfaceSnapshot {
        let info = interfaceInfo(service: service)
        let ssid = info.ip.isEmpty ? "" : currentSSID(service: service)
        if full || cachedServices.isEmpty {
            cachedServices = listServices()
        }
        if !cachedServices.contains(service) {
            // Keep the selected service visible in the picker even when the
            // system reports a stale or empty service list.
            cachedServices.append(service)
        }
        return makeSnapshot(service: service, info: info, ssid: ssid)
    }

    private static func makeSnapshot(
        service: String,
        info: ServiceIPv4,
        ssid: String
    ) -> InterfaceSnapshot {
        InterfaceSnapshot(
            service: service,
            services: cachedServices.isEmpty ? listServices() : cachedServices,
            ip: info.ip,
            mask: info.ip.isEmpty ? "" : info.mask,
            router: info.router,
            dns: info.ip.isEmpty ? "" : dnsServers(service: service),
            ssid: ssid,
            helperReady: isHelperReady(),
            launchAtLogin: FileManager.default.fileExists(atPath: launchAgentURL.path),
            hasInterface: !info.ip.isEmpty,
            manual: info.manual
        )
    }

    private static func performNetworkChange(
        service: String,
        router: String,
        dns: String,
        resetDNS: Bool,
        homeSSID: String,
        onGateway: String,
        offGateway: String,
        expectedIP: String?,
        allowRecovery: Bool
    ) -> NetworkOutcome {
        let info = interfaceInfo(service: service)
        let ssid = currentSSID(service: service)
        let initialSnapshot = makeSnapshot(service: service, info: info, ssid: ssid)
        // Never call networksetup directly from the app: macOS would ask
        // for the admin password on every toggle. After one helper install,
        // switches go through sudo -n and stay silent.
        guard !info.ip.isEmpty else {
            return NetworkOutcome(
                result: .failure(SimpleError("读不到当前 IP，请先确认 \(service) 已连上网")),
                snapshot: initialSnapshot
            )
        }
        // Trust SSID / subnet on a live interface. Do not require
        // NWPathMonitor to be satisfied; VPN can make it lie.
        let home = isHomeNetwork(
            ssid: ssid,
            ip: info.ip,
            mask: info.mask,
            onGateway: onGateway,
            offGateway: offGateway,
            homeSSID: homeSSID
        )
        if let expectedIP {
            guard home, info.ip == expectedIP, info.router == onGateway, info.manual, router == offGateway,
                  isHelperReady(), probe(offGateway, from: expectedIP).ok,
                  probe(onGateway, from: expectedIP).detail == "无响应",
                  interfaceInfo(service: service) == info, currentSSID(service: service) == ssid else {
                return NetworkOutcome(result: .failure(SimpleError("网络状态已变化，已取消自动回退")), snapshot: initialSnapshot)
            }
        }
        if !home {
            if allowRecovery, info.manual, isHomeGateway(info.router, onGateway: onGateway, offGateway: offGateway) {
                // A manual home gateway survived the network change. Restore
                // DHCP before refusing the switch, but never call setmanual.
                let needsInstall = !isHelperReady()
                let restore = performDHCPRestore(service: service, resetDNS: resetDNS, allowInstall: true)
                let message: String
                switch restore.result {
                case .success:
                    message = "当前网络与方案不匹配，已恢复自动获取"
                case .failure(let error):
                    message = "当前网络与方案不匹配；恢复自动获取失败：\(error.localizedDescription)"
                }
                return NetworkOutcome(
                    result: .failure(SimpleError(message)),
                    snapshot: restore.snapshot,
                    restoredDHCP: isSuccess(restore.result),
                    rejectedNotHome: true,
                    attemptedInstall: needsInstall
                )
            }
            return NetworkOutcome(
                result: .failure(SimpleError("当前网络与方案不匹配，请选择其他方案")),
                snapshot: initialSnapshot,
                rejectedNotHome: true
            )
        }
        let ip = info.ip
        let mask = info.mask
        if let reason = NetworkPolicy.gatewayError(ip: ip, mask: mask, router: router) {
            return NetworkOutcome(
                result: .failure(SimpleError(reason)),
                snapshot: initialSnapshot
            )
        }
        let result: Result<Void, Error>
        if isHelperReady() {
            result = runHelper(service: service, ip: ip, mask: mask, router: router, dns: dns)
        } else if expectedIP != nil {
            result = .failure(SimpleError("权限组件不可用，已取消自动回退"))
        } else {
            result = installHelperAndApply(
                service: service, ip: ip, mask: mask, router: router, dns: dns
            )
        }
        let snapshot = readSnapshot(service: service)
        return NetworkOutcome(result: result, snapshot: snapshot)
    }

    private static func performDHCPRestore(service: String, resetDNS: Bool, allowInstall: Bool) -> RestoreOutcome {
        let result: Result<Void, Error>
        if isHelperReady() {
            result = runHelperDHCP(service: service, resetDNS: resetDNS)
        } else if allowInstall {
            result = installHelperAndDHCP(service: service, resetDNS: resetDNS)
        } else {
            result = .failure(SimpleError("权限组件需要更新，暂时没有恢复自动获取"))
        }
        return RestoreOutcome(result: result, snapshot: readSnapshot(service: service))
    }

    private static func isSuccess(_ result: Result<Void, Error>) -> Bool {
        if case .success = result {
            return true
        }
        return false
    }

    // MARK: - Launch at login

    static var launchAgentURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/com.ming.GateSwitch.plist")
    }

    static var legacyLaunchAgentURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/com.ming.SoftRouterToggle.plist")
    }

    static func migrateDefaultsIfNeeded() {
        let d = UserDefaults.standard
        if d.object(forKey: "onGateway") != nil || d.object(forKey: "offGateway") != nil {
            return
        }
        guard let old = UserDefaults(suiteName: legacySuite) else { return }
        if let value = old.string(forKey: "service") { d.set(value, forKey: "service") }
        if let value = old.string(forKey: "onGateway") { d.set(value, forKey: "onGateway") }
        if let value = old.string(forKey: "offGateway") { d.set(value, forKey: "offGateway") }
        if old.object(forKey: "syncDNS") != nil {
            d.set(old.bool(forKey: "syncDNS"), forKey: "syncDNS")
        }
    }

    static func migrateLaunchAgentIfNeeded() {
        let fm = FileManager.default
        let newURL = launchAgentURL
        let oldURL = legacyLaunchAgentURL
        guard fm.fileExists(atPath: oldURL.path) else { return }
        let plist: [String: Any] = [
            "Label": "com.ming.GateSwitch",
            "ProgramArguments": ["/usr/bin/open", "-j", "-a", Bundle.main.bundlePath],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua"
        ]
        do {
            try fm.createDirectory(at: newURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: newURL, options: .atomic)
            try fm.removeItem(at: oldURL)
        } catch {
            // Keep the previous launch agent if the rewrite fails.
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let url = Self.launchAgentURL
        do {
            if enabled {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let plist: [String: Any] = [
                    "Label": "com.ming.GateSwitch",
                    "ProgramArguments": ["/usr/bin/open", "-j", "-a", Bundle.main.bundlePath],
                    "RunAtLoad": true,
                    "LimitLoadToSessionType": "Aqua"
                ]
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: url, options: .atomic)
                if FileManager.default.fileExists(atPath: Self.legacyLaunchAgentURL.path) {
                    try FileManager.default.removeItem(at: Self.legacyLaunchAgentURL)
                }
            } else {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                if FileManager.default.fileExists(atPath: Self.legacyLaunchAgentURL.path) {
                    try FileManager.default.removeItem(at: Self.legacyLaunchAgentURL)
                }
            }
            launchAtLogin = FileManager.default.fileExists(atPath: url.path)
            errorMessage = nil
        } catch {
            errorMessage = "开机启动设置失败：\(error.localizedDescription)"
            launchAtLogin = FileManager.default.fileExists(atPath: url.path)
        }
    }

    // MARK: - Privileged helper

    static func isHelperReady() -> Bool {
        // A transient sudo failure must not pin the "first switch needs a
        // password" hint on screen. Only a successful probe is trusted long.
        if let cached = helperCheck {
            let lifetime: TimeInterval = cached.ready ? helperCacheLifetime : 3
            if Date().timeIntervalSince(cached.at) < lifetime {
                return cached.ready
            }
        }
        let ready = probeHelper()
        helperCheck = (ready, Date())
        return ready
    }

    static func invalidateHelperCache() {
        helperCheck = nil
    }

    private static func probeHelper() -> Bool {
        guard let bundled = Bundle.main.path(forResource: "soft-router-toggle", ofType: nil),
              FileManager.default.fileExists(atPath: helperPath) else {
            return false
        }
        guard let installedData = try? Data(contentsOf: URL(fileURLWithPath: helperPath)),
              let bundledData = try? Data(contentsOf: URL(fileURLWithPath: bundled)),
              installedData == bundledData else {
            return false
        }
        return isSuccess(run("/usr/bin/sudo", ["-n", helperPath, "--ping"]))
    }

    // MARK: - networksetup parsing

    static func currentSSID(service: String) -> String {
        // Prefer the hardware port name ("Wi-Fi"); fall back to its Device
        // (en0) for systems where -getairportnetwork needs the BSD name.
        let direct = ssidField(shell("/usr/sbin/networksetup", ["-getairportnetwork", service]))
        if !direct.isEmpty {
            return direct
        }
        if let device = hardwarePortDevice(service: service) {
            let viaDevice = ssidField(shell("/usr/sbin/networksetup", ["-getairportnetwork", device]))
            if !viaDevice.isEmpty {
                return viaDevice
            }
        }
        return ""
    }

    static func ssidField(_ output: String) -> String {
        for raw in output.split(separator: "\n") {
            let line = String(raw)
            if let value = field(line, prefix: "Current Wi-Fi Network:") {
                return value.lowercased() == "<redacted>" ? "" : value
            }
        }
        return ""
    }

    static func hardwarePortDevice(service: String) -> String? {
        let output = shell("/usr/sbin/networksetup", ["-listallhardwareports"])
        var matched = false
        for raw in output.split(separator: "\n") {
            let line = String(raw)
            if let value = field(line, prefix: "Hardware Port:") {
                matched = (value == service)
            } else if matched, let value = field(line, prefix: "Device:"), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    static func isHomeNetwork(
        ssid: String,
        ip: String,
        mask: String,
        onGateway: String,
        offGateway: String,
        homeSSID: String
    ) -> Bool {
        // A readable SSID and a remembered home SSID are the strongest signal:
        // a different network is not home even if its subnet happens to match.
        if !ssid.isEmpty, !homeSSID.isEmpty {
            return ssid == homeSSID
        }
        // No usable SSID (wired, permission-limited, not associated), or the
        // first switch before a home SSID has been remembered.
        guard isIPv4(ip), isIPv4(onGateway), isIPv4(offGateway) else { return false }
        let effectiveMask = mask.isEmpty ? "255.255.255.0" : mask
        guard isIPv4(effectiveMask) else { return false }
        return sameSubnet(ip: ip, mask: effectiveMask, gateway: onGateway)
            || sameSubnet(ip: ip, mask: effectiveMask, gateway: offGateway)
    }

    static func isHomeGateway(_ router: String, onGateway: String, offGateway: String) -> Bool {
        guard isIPv4(router) else { return false }
        return router == onGateway || router == offGateway
    }

    static func sameSubnet(ip: String, mask: String, gateway: String) -> Bool {
        guard let ipNumber = ipValue(ip),
              let maskNumber = ipValue(mask),
              let gatewayNumber = ipValue(gateway) else {
            return false
        }
        return (ipNumber & maskNumber) == (gatewayNumber & maskNumber)
    }

    static func ipValue(_ ip: String) -> UInt32? {
        NetworkPolicy.number(ip)
    }

    static func runHelper(service: String, ip: String, mask: String, router: String, dns: String) -> Result<Void, Error> {
        var args = ["-n", helperPath, "--service", service, "--ip", ip, "--mask", mask, "--router", router]
        if !dns.isEmpty {
            args += ["--dns", dns]
        }
        return run("/usr/bin/sudo", args)
    }

    static func runHelperDHCP(service: String, resetDNS: Bool) -> Result<Void, Error> {
        var args = ["-n", helperPath, "--dhcp", "--service", service]
        if resetDNS {
            args += ["--dns", "Empty"]
        }
        return run("/usr/bin/sudo", args)
    }

    static func installHelperAndApply(service: String, ip: String, mask: String, router: String, dns: String) -> Result<Void, Error> {
        var command = "\(shQuote(helperPath)) --service \(shQuote(service)) --ip \(shQuote(ip)) --mask \(shQuote(mask)) --router \(shQuote(router))"
        if !dns.isEmpty {
            command += " --dns \(shQuote(dns))"
        }
        return installHelper(command: command)
    }

    static func installHelperAndDHCP(service: String, resetDNS: Bool) -> Result<Void, Error> {
        var command = "\(shQuote(helperPath)) --dhcp --service \(shQuote(service))"
        if resetDNS {
            command += " --dns Empty"
        }
        return installHelper(command: command)
    }

    private static func installHelper(command: String) -> Result<Void, Error> {
        guard let helperSource = Bundle.main.path(forResource: "soft-router-toggle", ofType: nil) else {
            return .failure(SimpleError("找不到内置的权限组件"))
        }
        let user = NSUserName()
        guard user.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
            return .failure(SimpleError("用户名无法用于安装权限组件"))
        }

        let script = """
        set -euo pipefail
        /bin/mkdir -p /usr/local/libexec
        /bin/cp \(shQuote(helperSource)) \(shQuote(helperPath))
        /usr/sbin/chown root:wheel \(shQuote(helperPath))
        /bin/chmod 755 \(shQuote(helperPath))
        rule=$(/usr/bin/mktemp /etc/sudoers.d/.gateswitch.XXXXXXXX)
        trap '/bin/rm -f "$rule"' EXIT
        /bin/cat > "$rule" << 'SUDOERS'
        \(user) ALL=(root) NOPASSWD: \(helperPath)
        SUDOERS
        /bin/chmod 440 "$rule"
        /usr/sbin/visudo -cf "$rule"
        /bin/mv -f "$rule" \(shQuote(sudoersPath))
        \(command)
        """

        // Pass the script as data, not a writable file reopened after authorization.
        let commandLine = "/bin/bash -c " + shQuote(script)
        let apple = "do shell script \(asQuote(commandLine)) with administrator privileges"
        let result = run("/usr/bin/osascript", ["-e", apple])
        if isSuccess(result) { invalidateHelperCache() }
        return result
    }

    static func run(_ launchPath: String, _ arguments: [String]) -> Result<Void, Error> {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: launchPath)
        task.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        task.standardOutput = out
        task.standardError = err
        do {
            try task.run()
        } catch {
            return .failure(error)
        }
        let (outData, errData) = readPipes(out: out, err: err)
        task.waitUntilExit()
        if task.terminationStatus == 0 {
            return .success(())
        }
        var message = String(data: errData, encoding: .utf8) ?? ""
        if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            message = String(data: outData, encoding: .utf8) ?? ""
        }
        message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.isEmpty {
            message = "命令失败，退出码 \(task.terminationStatus)"
        }
        if message.lowercased().contains("user canceled") || message.lowercased().contains("user cancelled") || message.contains("-128") {
            return .failure(SimpleError("已取消，没有改网关"))
        }
        return .failure(SimpleError(message))
    }

    static func listServices() -> [String] {
        let output = shell("/usr/sbin/networksetup", ["-listallnetworkservices"])
        return output
            .split(separator: "\n")
            .map { String($0) }
            .filter { !$0.hasPrefix("An asterisk") && !$0.hasPrefix("*") && !$0.isEmpty }
    }

    static func interfaceInfo(service: String) -> ServiceIPv4 {
        ServiceIPv4(shell("/usr/sbin/networksetup", ["-getinfo", service]))
    }

    static func dnsServers(service: String) -> String {
        let output = shell("/usr/sbin/networksetup", ["-getdnsservers", service]).trimmingCharacters(in: .whitespacesAndNewlines)
        if output.lowercased().contains("aren't any dns") || output.isEmpty {
            return ""
        }
        return output.split(whereSeparator: \.isNewline).joined(separator: ", ")
    }

    static func field(_ line: String, prefix: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func shell(_ launchPath: String, _ arguments: [String]) -> String {
        shellWithTimeout(launchPath, arguments, timeout: 4)
    }

    static func isIPv4(_ ip: String) -> Bool {
        NetworkPolicy.number(ip) != nil
    }

    static func shQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    static func asQuote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\""
    }
}

// MARK: - Shared visual pieces

private struct CardSurface: ViewModifier {
    var tint: Color = .primary
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tint.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(tint.opacity(0.09), lineWidth: 1)
            )
    }
}

private struct PanelButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(!enabled ? 0 : configuration.isPressed ? 0.13 : hovering ? 0.07 : 0)))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.82), value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}

private struct IconButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rotation = 0.0
    let systemName: String
    let help: String
    var active: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            if systemName == "arrow.clockwise", !reduceMotion {
                withAnimation(.easeOut(duration: 0.42)) { rotation += 360 }
            }
            action()
        } label: {
            Image(systemName: systemName)
                .rotationEffect(.degrees(rotation))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .frame(width: 27, height: 27)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(PanelButtonStyle())
        .accessibilityLabel(help)
        .help(help)
    }
}

private struct InfoRow: View {
    let icon: String
    let label: String
    let value: String
    var mono: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 13, alignment: .center)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value.isEmpty ? "—" : value)
                .font(mono ? .system(.caption, design: .monospaced) : .caption)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 1)
    }
}

// MARK: - Root view

struct RootView: View {
    @EnvironmentObject var model: GatewayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            HeaderBar()
            PanelTabBar()
            if model.activePanel == .settings {
                Picker("设置分组", selection: $model.settingsPage) {
                    ForEach(SettingsPage.allCases, id: \.self) { page in Text(page.rawValue).tag(page) }
                }
                .labelsHidden().pickerStyle(.segmented)
                .transition(.opacity)
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    if let panel = model.activePanel {
                        StatusBannerView()
                        panelContent(panel)
                    } else {
                        StatusCard()
                        GatewayTiles()
                        StatusBannerView()
                        InfoCard()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2).padding(.vertical, 2)
            }
            .id(model.activePanel == .settings ? model.settingsPage.rawValue : model.activePanel?.rawValue ?? "overview")
            .transition(.opacity)
            Divider()
            FooterBar()
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(model.themeIsDark ? .dark : .light)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.activePanel)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: model.settingsPage)
    }

    @ViewBuilder
    private func panelContent(_ panel: Panel) -> some View {
        switch panel {
        case .settings: SettingsView()
        case .diagnostics: DiagnosticsView()
        case .history: HistoryView()
        case .about: AboutView()
        }
    }

}

// MARK: - Header / status / info

private struct HeaderBar: View {
    @EnvironmentObject var model: GatewayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 34, height: 34).accessibilityHidden(true)
            Text("GateSwitch").font(.system(size: 15, weight: .bold, design: .rounded))
            Spacer(minLength: 2)
            ProfilePicker().frame(maxWidth: 110)
            IconButton(systemName: "arrow.clockwise", help: "立即刷新") {
                model.refresh()
            }
            IconButton(
                systemName: model.themeIsDark ? "moon.fill" : "sun.max.fill",
                help: model.themeIsDark ? "外观：深色 · 点击切换为浅色" : "外观：浅色 · 点击切换为深色"
            ) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    model.toggleTheme()
                }
            }
        }
    }
}

private struct StatusCard: View {
    @EnvironmentObject var model: GatewayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { model.isOn ? .blue : .teal }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                Circle()
                    .fill(accent.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: model.isOn ? "arrow.left.arrow.right" : "network")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.changingNetwork ? "正在更新网络…" : model.statusText)
                    .font(.system(size: 13, weight: .semibold))
                Text(model.currentRouter.isEmpty ? "网关 —" : model.currentRouter)
                    .font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: reachabilityIcon)
                        .font(.system(size: 9))
                    Text(subLine)
                        .font(.caption2)
                        .lineLimit(1)
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { model.isOn },
                set: { model.setOn($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .tint(accent)
            .accessibilityLabel("切换网关")
            .disabled(model.changingNetwork)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(
                    colors: [accent.opacity(0.17), accent.opacity(0.05)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(accent.opacity(0.24), lineWidth: 1)
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2)
                .fill(accent)
                .frame(width: 3)
                .padding(.vertical, 10)
                .padding(.leading, 3)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: model.isOn)
    }

    private var reachabilityIcon: String {
        guard let text = model.gatewayReachability else { return "circle.fill" }
        if text.contains("可达") { return "checkmark.circle.fill" }
        if text.contains("未响应") { return "exclamationmark.circle.fill" }
        return "circle.fill"
    }

    private var subLine: String {
        if model.missedChecks > 0 { return "自动回退检测 · \(model.missedChecks)/3 次无响应" }
        if model.failoverEnabled && !model.managesManual { return "切换一次网关后启用自动回退" }
        if model.failoverEnabled, model.isOn, let reach = model.gatewayReachability { return reach + " · 回退已启用" }
        if let reach = model.gatewayReachability { return reach }
        if model.currentRouter.isEmpty { return "检查网卡连接或点击刷新" }
        return model.hotKeyEnabled ? "⌥⌘G 快速切换 · 点击开关" : "点击开关切换网关"
    }
}

private struct InfoCard: View {
    @EnvironmentObject var model: GatewayModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "info.circle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("连接信息")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.copyNetworkInfo()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.on.doc").font(.system(size: 10))
                        Text("复制").font(.caption2)
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(PanelButtonStyle())
                .help("复制全部网络信息到剪贴板")
            }
            Divider().opacity(0.45)
            InfoRow(icon: "desktopcomputer", label: "本机 IP", value: model.currentIP, mono: true)
            InfoRow(icon: "square.on.square", label: "子网掩码", value: model.currentMask, mono: true)
            InfoRow(icon: "globe", label: "DNS", value: model.currentDNS.isEmpty ? "自动获取" : model.currentDNS, mono: true)
            InfoRow(icon: "wifi", label: "网络名称", value: model.currentSSID)
            InfoRow(icon: "gearshape", label: "网卡", value: model.service)
        }
        .padding(10)
        .modifier(CardSurface())
    }
}

private struct StatusBannerView: View {
    @EnvironmentObject var model: GatewayModel

    var body: some View {
        Group {
            if model.busy {
                banner(text: model.statusMessage ?? "正在切换…", color: .blue, progress: true)
            } else if let error = model.errorMessage {
                banner(text: error, color: .red, icon: "exclamationmark.triangle.fill")
            } else if let status = model.statusMessage {
                banner(text: status, color: .green, icon: "checkmark.circle.fill")
            } else if !model.helperReady {
                banner(text: "首次切换需输入一次管理员密码，之后不再询问", color: .orange, icon: "lock.fill")
            }
        }
    }

    private func banner(text: String, color: Color, icon: String? = nil, progress: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 7) {
            if progress {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
                    .frame(width: 12, height: 12)
            } else {
                Image(systemName: icon ?? "info.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(color)
            }
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color.opacity(0.1))
        )
    }
}

private struct PanelTabBar: View {
    @EnvironmentObject var model: GatewayModel

    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let items: [(Panel?, String, String)] = [
        (nil, "概览", "square.grid.2x2"),
        (.diagnostics, "诊断", "waveform.path.ecg"),
        (.history, "记录", "clock.arrow.circlepath"),
        (.settings, "设置", "gearshape"),
        (.about, "关于", "info.circle")
    ]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(items, id: \.1) { panel, title, icon in
                let selected = model.activePanel == panel
                Button {
                    model.activePanel = panel
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: icon).font(.system(size: 10))
                        Text(title).font(.caption)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.accentColor.opacity(0.16))
                                .matchedGeometryEffect(id: "selection", in: selection)
                        }
                    }
                }
                .buttonStyle(PanelButtonStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.045)))
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.9), value: model.activePanel)
    }
}

private struct FooterBar: View {
    @EnvironmentObject var model: GatewayModel

    var body: some View {
        HStack(spacing: 6) {
            Button {
                NSApp.terminate(nil)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "power").font(.system(size: 10))
                    Text("退出").font(.caption)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(PanelButtonStyle())
            .disabled(model.changingNetwork)
            Spacer()
            Text("更新于 \(GatewayModel.shortTime(model.lastUpdated))")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Panels

private struct SettingsGroup<Content: View>: View {
    let title: String
    let icon: String
    let content: Content

    init(title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            content
        }
        .padding(10)
        .modifier(CardSurface())
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: GatewayModel

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            switch model.settingsPage {
            case .profiles:
            SettingsGroup(title: "网络方案", icon: "square.stack.3d.up") {
                ProfileEditor()
            }
            SettingsGroup(title: "网络接口", icon: "network") {
                Picker("网卡", selection: Binding(get: { model.service }, set: { name in
                    model.service = name
                    model.serviceChanged()
                })) {
                    ForEach(model.services, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
            }

            case .gateways:
            SettingsGroup(title: "网关地址", icon: "arrow.left.arrow.right") {
                addressField(label: "打开时 · \(model.onName)", placeholder: "192.168.1.2", text: $model.onGateway)
                addressField(label: "关闭时 · \(model.offName)", placeholder: "192.168.1.1", text: $model.offGateway)
                let duplicate = !model.onGateway.isEmpty && model.onGateway == model.offGateway
                Text(duplicate ? "两个网关地址不能相同" : "请填写与本机同一子网的两个不同 IPv4 地址。")
                    .font(.caption2)
                    .foregroundStyle(duplicate ? Color.orange : Color.secondary)
            }

            SettingsGroup(title: "显示名称", icon: "tag") {
                nameField("打开时", text: $model.onLabel)
                nameField("关闭时", text: $model.offLabel)
            }

            case .dns:
            SettingsGroup(title: "DNS", icon: "globe") {
                Picker("模式", selection: $model.dnsMode) {
                    Text("跟随网关").tag("follow")
                    Text("自定义").tag("custom")
                    Text("保持不变").tag("keep")
                }
                .onChange(of: model.dnsMode) { _ in model.persist() }
                if model.dnsMode == "custom" {
                    addressField(label: "DNS 地址", placeholder: "223.5.5.5", text: $model.customDNS)
                }
                Text(dnsHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsGroup(title: "故障与恢复", icon: "shield.lefthalf.filled") {
                RecoveryControls()
            }
            case .general:
            SettingsGroup(title: "通用", icon: "gearshape") {
                Picker("菜单栏", selection: $model.menuMode) {
                    Text("仅图标").tag("icon")
                    Text("网关名").tag("name")
                    Text("延迟").tag("latency")
                }
                .pickerStyle(.segmented)
                .onChange(of: model.menuMode) { _ in model.persist() }
                Toggle("开机自动启动", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Toggle("全局快捷键 ⌥⌘G", isOn: Binding(
                    get: { model.hotKeyEnabled },
                    set: { model.setHotKeyEnabled($0) }
                ))
                Text("不打开面板也能直接切换网关。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            }
        }
        .disabled(model.changingNetwork)
        .onChange(of: model.onGateway) { _ in model.gatewayEdited() }
        .onChange(of: model.offGateway) { _ in model.gatewayEdited() }
        .onChange(of: model.onLabel) { _ in model.persist() }
        .onChange(of: model.offLabel) { _ in model.persist() }
        .onChange(of: model.customDNS) { _ in model.persist() }
    }

    private var dnsHint: String {
        switch model.dnsMode {
        case "custom":
            return "切换网关时使用下面填写的 DNS；离开方案网络时会恢复为自动获取。"
        case "keep":
            return "切换时完全不改动 DNS，保留系统当前设置。"
        default:
            return "切换时把 DNS 设为当前网关；离开方案网络时恢复为自动获取。"
        }
    }

    private func addressField(label: String, placeholder: String, text: Binding<String>) -> some View {
        let value = text.wrappedValue
        let valid = GatewayModel.isIPv4(value)
        return HStack(spacing: 6) {
            Text(label)
                .font(.caption)
                .frame(width: 100, alignment: .leading)
                .lineLimit(1)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(.caption, design: .monospaced))
            Image(systemName: value.isEmpty ? "circle" : (valid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"))
                .font(.system(size: 11))
                .foregroundStyle(value.isEmpty ? Color.secondary : (valid ? Color.green : Color.orange))
        }
    }

    private func nameField(_ title: String, text: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .frame(width: 100, alignment: .leading)
            TextField(GatewayModel.defaultOnLabel, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
        }
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject var model: GatewayModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("网络诊断")
                        .font(.caption.weight(.semibold))
                    Text("网关 / 外网 / DNS 解析")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    model.runDiagnostics()
                } label: {
                    HStack(spacing: 4) {
                        if model.diagnosing {
                            ProgressView().controlSize(.small).scaleEffect(0.7)
                        }
                        Text(model.diagnosing ? "检测中" : "开始检测").font(.caption)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.diagnosing || model.changingNetwork)
            }

            if model.diagnostics.isEmpty, !model.diagnosing {
                Text("点「开始检测」查看当前网络的连通情况。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(model.diagnostics.enumerated()), id: \.element.id) { index, item in
                        HStack(spacing: 6) {
                            Image(systemName: item.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(item.ok ? Color.green : Color.red)
                            Text(item.title).font(.caption)
                            Text(item.target)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(item.detail)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(item.ok ? Color.secondary : Color.red)
                        }
                        .padding(.vertical, 5)
                        if index < model.diagnostics.count - 1 {
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
        }
        .padding(10)
        .modifier(CardSurface())
    }
}

struct HistoryView: View {
    @EnvironmentObject var model: GatewayModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近记录")
                    .font(.caption.weight(.semibold))
                Spacer()
                if !model.history.isEmpty {
                    Button("清空") { model.clearHistory() }
                        .font(.caption2)
                        .buttonStyle(PanelButtonStyle())
                        .foregroundStyle(Color.accentColor)
                }
            }
            if model.history.isEmpty {
                Text("还没有切换记录。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    let shown = Array(model.history.prefix(8))
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                        HStack(alignment: .top, spacing: 7) {
                            Circle()
                                .fill(color(for: item.kind))
                                .frame(width: 6, height: 6)
                                .padding(.top, 5)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(.caption)
                                if !item.detail.isEmpty {
                                    Text(item.detail)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            Text(GatewayModel.shortTime(item.date))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 5)
                        if index < shown.count - 1 {
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
        }
        .padding(10)
        .modifier(CardSurface())
    }

    private func color(for kind: String) -> Color {
        switch kind {
        case "on": return .blue
        case "off": return .teal
        case "restore": return .orange
        default: return .red
        }
    }
}

struct AboutView: View {
    @EnvironmentObject var model: GatewayModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: "network")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("网关切换 GateSwitch")
                        .font(.caption.weight(.semibold))
                    Text("版本 \(GatewayModel.appVersion) (\(GatewayModel.buildVersion)) · macOS 13+")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Divider().opacity(0.45)
            aboutRow("权限组件", model.helperReady ? "已就绪" : "待安装 / 需更新",
                     model.helperReady ? Color.green : Color.orange)
            aboutRow("开机自启", model.launchAtLogin ? "已开启" : "未开启", .secondary)
            aboutRow("全局快捷键", model.hotKeyEnabled ? "⌥⌘G 已启用" : "未启用", .secondary)
            Text("配置与记录保存在本机。诊断会访问测试 IP 并查询 DNS。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let url = URL(string: "https://github.com/ming-wei187/GateSwitch") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "globe").font(.system(size: 10))
                    Text("在 GitHub 上查看").font(.caption2)
                }
                .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(PanelButtonStyle())
        }
        .padding(10)
        .modifier(CardSurface())
    }

    private func aboutRow(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.caption).foregroundStyle(color)
        }
    }
}
