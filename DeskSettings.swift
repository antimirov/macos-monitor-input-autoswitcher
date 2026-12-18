import Foundation
#if NATIVE_CONTROLS
import AppIntents
import WidgetKit
#endif

enum DeskSettings {
    static let openDashboard = Notification.Name("local.hp-desk-input.dashboard")
    static let switchKind = "local.hp-desk-input.auto-switch"
    static let defaults: UserDefaults = {
        if let group = Bundle.main.object(forInfoDictionaryKey: "DeskAppGroup") as? String,
           let shared = UserDefaults(suiteName: group) { return shared }
        return .standard
    }()

    static var enabled: Bool {
        get { !defaults.deskPaused }
        set { defaults.deskPaused = !newValue }
    }

    static func setFromDashboard(_ value: Bool) {
        enabled = value
        #if NATIVE_CONTROLS
        ControlCenter.shared.reloadControls(ofKind: switchKind)
        #endif
    }
}

#if NATIVE_CONTROLS
struct SetAutoSwitch: SetValueIntent {
    static let title: LocalizedStringResource = "Set HP Auto Switch"
    @Parameter(title: "Enabled") var value: Bool

    func perform() async throws -> some IntentResult {
        DeskSettings.enabled = value
        return .result()
    }
}
#endif

extension UserDefaults {
    @objc dynamic var deskPaused: Bool {
        get { bool(forKey: "deskPaused") }
        set { set(newValue, forKey: "deskPaused") }
    }
}