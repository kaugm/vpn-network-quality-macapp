import AppKit
import Combine
import ServiceManagement
import SwiftUI
import NetQualityCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let monitor = Monitor()
    private var statusItem: NSStatusItem!
    private var headerView: NSHostingView<ScoreHeaderView>!
    private var metricsView: NSHostingView<MetricsView>!
    private var leakView: NSHostingView<LeakCheckView>!
    /// Last shield shown, kept while a VPN lookup is in progress.
    private var shieldIcon: ShieldIcon?
    private var cancellables: Set<AnyCancellable> = []
    private var useCurrentIPItem: NSMenuItem!
    private var speedTestItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var pauseItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.editMenuBar()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageOnly
        statusItem.menu = buildMenu()

        monitor.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                // objectWillChange fires before the value changes; update on the next pass.
                DispatchQueue.main.async { self?.refreshStatusItem() }
            }
            .store(in: &cancellables)

        refreshStatusItem()
        monitor.start()
    }

    /// A menu bar app has no main menu, and without an Edit menu macOS doesn't deliver
    /// Cut/Copy/Paste/Select All shortcuts to text fields. This menu is never shown (the app is
    /// an accessory app), but it lets the settings dialogs accept ⌘X, ⌘C, ⌘V, ⌘A and ⌘Z.
    static func editMenuBar() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        let bar = NSMenu()
        bar.addItem(NSMenuItem(title: "", action: nil, keyEquivalent: ""))   // app menu slot
        bar.addItem(editItem)
        return bar
    }

    // MARK: Status item

    private func refreshStatusItem() {
        guard let button = statusItem.button else { return }
        // Monochrome template image, so it follows the menu bar's appearance: the grade letter inside the
        // shield, a faded outline when not verified through the VPN, a "!" badge for a failed leak check.
        // The +/− and the score live in the dropdown.
        let vpn = MetricsView.vpnPresentation(monitor.vpnStatus)
        let leaks = monitor.leakReport.failures
        let verified: Bool? = {
            switch monitor.vpnStatus {
            case .protected: return true
            case .unprotected, .unknown: return false
            case .checking: return nil
            }
        }()
        let grade = monitor.displayedScore.map(Grade.init(score:))
        if monitor.paused {
            // Keep `shieldIcon` as it was, so resuming doesn't flash a faded outline mid-lookup.
            button.image = ShieldImage.make(icon: .paused, grade: nil, accessibilityDescription: "Network checks paused")
            button.toolTip = "Checks paused"
        } else {
            let icon = ShieldIcon.state(vpnVerified: verified, leakFailure: !leaks.isEmpty, previous: shieldIcon)
            shieldIcon = icon
            let title = icon == .leak ? "Leak: " + leaks.map(\.title).joined(separator: ", ") : vpn.title
            let gradeText = monitor.displayedScore.map { "Network quality \(Grade(score: $0).rawValue) (\($0)/100)" } ?? "Network quality unavailable"
            button.image = ShieldImage.make(icon: icon, grade: grade, accessibilityDescription: "\(title), \(gradeText)")
            button.toolTip = "\(title) · \(gradeText)"
        }
        button.contentTintColor = nil
        button.title = ""

        if statusItem.menu?.highlightedItem == nil { resizeDropdownViews() }
    }

    // MARK: Menu

    /// Debug aid (`--menu-check`): build the real menu and report each custom view's size.
    func describeMenuViews() -> String {
        let menu = buildMenu()
        menuWillOpen(menu)
        return menu.items.compactMap { item in
            item.view.map { "\(type(of: $0)): \(Int($0.frame.width))x\(Int($0.frame.height))" }
        }.joined(separator: "\n")
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        // No checkmark column: every text item starts at the same inset ("Launch at Login" uses a badge instead).
        menu.showsStateColumn = false

        headerView = NSHostingView(rootView: ScoreHeaderView(monitor: monitor))
        menu.addItem(Self.viewItem(headerView))
        menu.addItem(.separator())
        metricsView = NSHostingView(rootView: MetricsView(monitor: monitor))
        menu.addItem(Self.viewItem(metricsView))
        menu.addItem(.separator())
        leakView = NSHostingView(rootView: LeakCheckView(monitor: monitor))
        menu.addItem(Self.viewItem(leakView))
        menu.addItem(.separator())
        resizeDropdownViews()

        speedTestItem = NSMenuItem(title: "Run Speed Test", action: #selector(runSpeedTest), keyEquivalent: "")
        speedTestItem.target = self
        menu.addItem(speedTestItem)

        let setIPs = NSMenuItem(title: "VPN Exit IPs…", action: #selector(editExitIPs), keyEquivalent: "")
        setIPs.target = self
        menu.addItem(setIPs)

        useCurrentIPItem = NSMenuItem(title: "Trust Current IP as VPN Exit", action: #selector(useCurrentIP), keyEquivalent: "")
        useCurrentIPItem.target = self
        menu.addItem(useCurrentIPItem)

        let leakSettings = NSMenuItem(title: "Leak Check Settings…", action: #selector(editLeakSettings), keyEquivalent: "")
        leakSettings.target = self
        menu.addItem(leakSettings)

        menu.addItem(.separator())
        pauseItem = NSMenuItem(title: "Pause Checks", action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)

        loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)

        // A custom action rather than NSApplication.terminate(_:): macOS 26 auto-adds an icon to the
        // standard Quit action, which reserves an icon column and indents "Launch at Login".
        let quit = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    private static func viewItem(_ view: NSView) -> NSMenuItem {
        // Stretch to the menu's width; the SwiftUI content applies the same inset on both sides.
        view.autoresizingMask = [.width]
        let item = NSMenuItem()
        item.view = view
        return item
    }

    private func resizeDropdownViews() {
        guard let headerView, let metricsView, let leakView else { return }
        let width = max(headerView.fittingSize.width, metricsView.fittingSize.width,
                        leakView.fittingSize.width, headerView.frame.width)
        headerView.frame.size = NSSize(width: width, height: headerView.fittingSize.height)
        metricsView.frame.size = NSSize(width: width, height: metricsView.fittingSize.height)
        leakView.frame.size = NSSize(width: width, height: leakView.fittingSize.height)
    }

    func menuWillOpen(_ menu: NSMenu) {
        monitor.refreshLocalLeakChecks()
        resizeDropdownViews()
        speedTestItem.isEnabled = !monitor.speedTestRunning && !monitor.paused
        pauseItem.title = monitor.paused ? "Resume Checks" : "Pause Checks"
        speedTestItem.title = monitor.speedTestRunning ? "Speed Test Running…" : "Run Speed Test"
        if let ip = monitor.currentPublicIP, !IPMatcher.matches(ip: ip, entries: monitor.expectedExitIPs) {
            useCurrentIPItem.isHidden = false
        } else {
            useCurrentIPItem.isHidden = true
        }
        let loginOn = SMAppService.mainApp.status == .enabled
        if #available(macOS 14.0, *) {
            loginItem.badge = loginOn ? NSMenuItemBadge(string: "On") : nil
        } else {
            loginItem.title = loginOn ? "Launch at Login: On" : "Launch at Login"
        }
    }

    @objc private func runSpeedTest() { monitor.runSpeedTest() }

    @objc private func togglePause() {
        if monitor.paused { monitor.resume() } else { monitor.pause() }
    }

    @objc private func quitApp() { NSApp.terminate(nil) }

    @objc private func useCurrentIP() {
        guard let ip = monitor.currentPublicIP else { return }
        let alert = NSAlert()
        alert.messageText = "Trust \(ip) as your VPN exit IP?"
        alert.informativeText = "Only do this while your VPN is connected. Traffic exiting from this IP will be shown as protected."
        alert.addButton(withTitle: "Trust")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            monitor.expectedExitIPs.append(ip)
        }
    }

    @objc private func editExitIPs() {
        let alert = NSAlert()
        alert.messageText = "Expected VPN Exit IPs"
        alert.informativeText = "Traffic is shown as protected only when your public IP matches one of these. Separate entries with commas; CIDR ranges like 203.0.113.0/24 are allowed."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = monitor.expectedExitIPs.joined(separator: ", ")
        field.placeholderString = "203.0.113.7, 198.51.100.0/24"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let entries = IPMatcher.parseList(field.stringValue)
        let invalid = entries.filter { !IPMatcher.isValidEntry($0) }
        if !invalid.isEmpty {
            let err = NSAlert()
            err.messageText = "Invalid entries"
            err.informativeText = invalid.joined(separator: ", ")
            err.runModal()
            return
        }
        monitor.expectedExitIPs = entries
    }

    @objc private func editLeakSettings() {
        let alert = NSAlert()
        alert.messageText = "Leak Check Settings"
        alert.informativeText = "DNS lookups pass when the resolver is one of your VPN exit IPs or listed here (IPs or CIDR ranges). The time zone should be the VPN exit's, not where you are."

        let resolverLabel = NSTextField(labelWithString: "Trusted DNS resolvers (besides your VPN exit IPs):")
        let resolvers = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        resolvers.stringValue = monitor.trustedResolvers.joined(separator: ", ")
        resolvers.placeholderString = "e.g. 172.64.0.0/13"

        let tzLabel = NSTextField(labelWithString: "Expected time zone:")
        let tz = NSComboBox(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        tz.addItems(withObjectValues: TimeZone.knownTimeZoneIdentifiers.sorted())
        tz.completes = true
        tz.numberOfVisibleItems = 15
        tz.stringValue = monitor.expectedTimeZone ?? ""
        tz.placeholderString = "e.g. America/Chicago"

        let stack = NSStackView(views: [resolverLabel, resolvers, tzLabel, tz])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(14, after: resolvers)
        for v in [resolvers, tz] { v.widthAnchor.constraint(equalToConstant: 320).isActive = true }
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: stack.fittingSize.height)
        alert.accessoryView = stack
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = resolvers
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let entries = IPMatcher.parseList(resolvers.stringValue)
        let invalid = entries.filter { !IPMatcher.isValidEntry($0) }
        let zone = tz.stringValue.trimmingCharacters(in: .whitespaces)
        var problems: [String] = []
        if !invalid.isEmpty { problems.append("Invalid resolver entries: " + invalid.joined(separator: ", ")) }
        if !zone.isEmpty && TimeZone(identifier: zone) == nil { problems.append("Unknown time zone: \(zone)") }
        if !problems.isEmpty {
            let err = NSAlert()
            err.messageText = "Settings not saved"
            err.informativeText = problems.joined(separator: "\n")
            err.runModal()
            return
        }
        monitor.trustedResolvers = entries
        monitor.expectedTimeZone = zone.isEmpty ? nil : zone
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert(error: error)
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}
