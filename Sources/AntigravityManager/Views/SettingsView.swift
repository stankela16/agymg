import SwiftUI

/// Native macOS Settings window for agymg 2.0 (General, Vault & Harnesses, About).
public struct SettingsView: View {
    @Bindable var state: AppState
    @State private var selectedTab: SettingsTab = .general

    public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
        case general = "General"
        case vault = "Vault & Harnesses"
        case about = "About"

        /// Backward-compatible alias for earlier references.
        public static let compliance: SettingsTab = .about

        public var id: String { rawValue }
        public var icon: String {
            switch self {
            case .general: return "gearshape"
            case .vault: return "shield.lefthalf.filled"
            case .about: return "info.circle"
            }
        }
    }

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        TabView(selection: $selectedTab) {
            SettingsGeneralTab(state: state)
                .tabItem {
                    Label(SettingsTab.general.rawValue, systemImage: SettingsTab.general.icon)
                }
                .tag(SettingsTab.general)

            SettingsVaultTab(state: state)
                .tabItem {
                    Label(SettingsTab.vault.rawValue, systemImage: SettingsTab.vault.icon)
                }
                .tag(SettingsTab.vault)

            SettingsComplianceTab()
                .tabItem {
                    Label(SettingsTab.about.rawValue, systemImage: SettingsTab.about.icon)
                }
                .tag(SettingsTab.about)
        }
        .frame(width: 580, height: 480)
    }
}
