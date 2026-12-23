import Foundation
import ServiceManagement

enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static func setEnabled(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            guard service.status != .enabled, service.status != .requiresApproval else { return }
            try service.register()
        } else if service.status == .enabled {
            try service.unregister()
        }
    }

    // Manage the installed bundle without opening another clipboard session.
    static func configure(_ arguments: [String]) -> Int32 {
        do {
            switch arguments {
            case ["status"]: break
            case ["on"]: try setEnabled(true)
            case ["off"]: try setEnabled(false)
            default:
                print("Usage: ClipRoll --launch-at-login on|off|status")
                return 2
            }
        } catch {
            print("Could not change Launch at Login: \(error.localizedDescription)")
            return 1
        }
        let current = status
        switch current {
        case .enabled: print("Launch at Login: enabled")
        case .notRegistered: print("Launch at Login: off")
        case .requiresApproval: print("Launch at Login: approval required in System Settings → General → Login Items")
        case .notFound: print("Launch at Login: app not found")
        @unknown default: print("Launch at Login: unknown status")
        }
        switch arguments.first {
        case "on": return current == .enabled ? 0 : 1
        case "off": return current == .notRegistered ? 0 : 1
        default: return 0
        }
    }
}
