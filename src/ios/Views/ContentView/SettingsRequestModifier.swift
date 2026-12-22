import SwiftUI

/// Handles settings requests from chat navigation without enlarging the
/// already-complex ContentView body with another inline publisher closure.
struct SettingsRequestModifier: ViewModifier {
    @Binding var activeToolSheet: ToolSheet?

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: .settingsRequested)) { _ in
            activeToolSheet = .settings
        }
    }
}
