import Combine
import Foundation
import ServiceManagement

@MainActor
public final class SystemManager: ObservableObject {
    @Published public private(set) var launchAtLogin = false
    @Published public private(set) var loginStatusText = "Off"
    @Published public var lastError: String?

    public init() {
        refreshLoginStatus()
    }

    public func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        switch status {
        case .enabled:
            launchAtLogin = true
            loginStatusText = "On"
        case .requiresApproval:
            launchAtLogin = true
            loginStatusText = "Waiting for approval in System Settings"
        case .notRegistered:
            launchAtLogin = false
            loginStatusText = "Off"
        case .notFound:
            launchAtLogin = false
            loginStatusText = "Not available for this build"
        @unknown default:
            launchAtLogin = false
            loginStatusText = "Unknown"
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            lastError = nil
        } catch {
            lastError = "Could not change Launch at Login: \(error.localizedDescription)"
        }
        refreshLoginStatus()
    }

    public func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
