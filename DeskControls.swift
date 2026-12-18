import AppIntents
import SwiftUI
import WidgetKit

private struct SwitchState: ControlValueProvider {
    var previewValue: Bool { true }
    func currentValue() async throws -> Bool { DeskSettings.enabled }
}

@main
struct AutoSwitchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: DeskSettings.switchKind, provider: SwitchState()) { enabled in
            ControlWidgetToggle("HP Desk Input", isOn: enabled, action: SetAutoSwitch()) { active in
                Label(active ? "Automatic" : "Paused", systemImage: "display.2")
            }
            .tint(.blue)
        }
        .displayName("HP Auto Switch")
        .description("Pause or resume automatic monitor input switching.")
    }
}
