import Foundation

enum NestedTabCloseBehavior: String, CaseIterable, Identifiable {
    case promote
    case closeAll

    var id: String { rawValue }

    var title: String {
        switch self {
        case .promote: "Keep them as tasks"
        case .closeAll: "Close them too"
        }
    }

    static let defaultValue: NestedTabCloseBehavior = .promote
}

enum TabNestingPreferences {
    static let enabledKey = "muxy.tabs.nestSpawnedTabs"
    static let closeBehaviorKey = "muxy.tabs.nestedCloseBehavior"

    static var isEnabled: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: enabledKey) != nil else { return true }
        return defaults.bool(forKey: enabledKey)
    }

    static var closeBehavior: NestedTabCloseBehavior {
        NestedTabCloseBehavior(rawValue: UserDefaults.standard.string(forKey: closeBehaviorKey) ?? "")
            ?? .defaultValue
    }

    static var cascadesOnClose: Bool {
        isEnabled && closeBehavior == .closeAll
    }
}
