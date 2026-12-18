import AppKit
import SwiftUI

final class DeskStatus: ObservableObject {
    @Published var enabled = DeskSettings.enabled
    @Published var connected: (first: Bool, second: Bool)?
    @Published var lastRequest: (input: Input, date: Date)?
    @Published var problem: String?

    var summary: String {
        if !enabled { return "Paused" }
        if problem != nil { return "Needs attention" }
        guard let connected else { return "Checking connections" }
        return connected.first && connected.second ? "Both hubs connected" : "Waiting for both hubs"
    }

    var symbol: String {
        if !enabled { return "pause.circle" }
        return problem == nil ? "display.2" : "exclamationmark.triangle"
    }
}

private struct DashboardView: View {
    @ObservedObject var status: DeskStatus
    let setEnabled: (Bool) -> Void

    private func hub(_ name: String, _ connected: Bool?) -> some View {
        LabeledContent {
            Text(connected.map { $0 ? "Connected" : "Not detected" } ?? "Unknown")
                .foregroundStyle(connected == true ? Color.green : Color.secondary)
        } label: {
            Label(name, systemImage: "display")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: status.symbol).font(.title).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("HP Desk Input").font(.headline)
                    Text(status.summary).foregroundStyle(.secondary)
                }
                Spacer()
            }
            Divider()
            Toggle("Auto Switch", isOn: Binding(get: { status.enabled }, set: setEnabled))
                .toggleStyle(.switch)
            Divider()
            Text("USB hubs").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            hub("HP E27m G4", status.connected?.first)
            hub("HP E273q", status.connected?.second)
            Divider()
            LabeledContent("Last request sent") {
                if let request = status.lastRequest {
                    Text(request.input == .usbC ? "USB-C" : "DisplayPort")
                    Text(request.date, style: .time).foregroundStyle(.secondary)
                } else {
                    Text("None this session").foregroundStyle(.secondary)
                }
            }
            if let problem = status.problem {
                Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18).frame(width: 328)
    }
}

@MainActor
final class Dashboard: NSObject, NSApplicationDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let panel = NSPopover()
    private let content: DashboardView
    private lazy var window: NSWindow = {
        let host = NSHostingController(rootView: content)
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = "HP Desk Input"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.setContentSize(host.view.fittingSize)
        return window
    }()
    private let status: DeskStatus
    private let showAtLaunch: Bool

    init(status: DeskStatus, showAtLaunch: Bool, setEnabled: @escaping (Bool) -> Void) {
        self.status = status
        self.showAtLaunch = showAtLaunch
        content = DashboardView(status: status, setEnabled: setEnabled)
        super.init()
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.setAccessibilityLabel("HP Desk Input")
        panel.behavior = .transient
        panel.contentViewController = NSHostingController(rootView: content)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(dismissPopover(_:)),
                                  name: NSWorkspace.screensDidSleepNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(openDashboard(_:)), name: DeskSettings.openDashboard, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(openDashboard(_:)), name: DeskSettings.openDashboard, object: nil)
        refresh()
    }

    func checkPresentation() throws {
        guard item.isVisible, item.button?.image != nil, let view = panel.contentViewController?.view,
              view.fittingSize.width >= 320, view.fittingSize.height > 150,
              let standalone = window.contentView, standalone !== view, !window.isVisible,
              standalone.fittingSize == view.fittingSize, window.styleMask.contains(.closable) else {
            throw DeskError("Menu bar or dashboard content failed to load")
        }
        status.enabled = false
        refresh()
        guard item.button?.toolTip?.contains("Paused") == true else { throw DeskError("Missing pause indicator") }
        print("Status item, popover, standalone window and pause indicator passed")
    }

    func refresh() {
        let button = item.button
        button?.image = NSImage(systemSymbolName: status.symbol, accessibilityDescription: status.summary)
            ?? NSImage(systemSymbolName: "display", accessibilityDescription: status.summary)
        button?.toolTip = "HP Desk Input: \(status.summary)"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if showAtLaunch { showWindow() }
    }

    func applicationDidResignActive(_ notification: Notification) {
        dismissPopover(notification)
    }

    @objc private func dismissPopover(_ notification: Notification) {
        if panel.isShown { panel.close() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    @objc private func togglePanel() {
        if panel.isShown { panel.performClose(nil); return }
        guard let button = item.button else { return }
        NSApp.activate()
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    @objc private func openDashboard(_ notification: Notification) {
        showWindow()
    }

    private func showWindow() {
        if panel.isShown { panel.close() }
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main,
           !window.isVisible || window.screen != screen {
            let area = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: (area.midX - window.frame.width / 2).rounded(),
                                          y: (area.midY - window.frame.height / 2).rounded()))
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        NSLog("HP Desk Input standalone dashboard opened")
    }
}