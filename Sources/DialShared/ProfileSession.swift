import Foundation

struct ProfileApplication: Codable, Equatable {
    let pid: pid_t
    let bundleID: String?
    let name: String?
}

struct ActiveDialProfile: Codable, Equatable {
    var id: String?
    var name = DialMappings.fallbackProfileName
    var application: ProfileApplication?
    var isManual = false

    var displayName: String { id == nil ? DialMappings.defaultProfileDisplayName : name }
    var applicationName: String? { application?.name }
}

/// Remembers the last external application while Dial OSS is in the foreground.
/// Event delivery uses the actual foreground application separately.
struct ProfileSession {
    private enum OverrideSelection: Equatable {
        case forApplication(String)
        case manual(String)

        var profileID: String {
            switch self {
            case .forApplication(let id), .manual(let id): id
            }
        }
    }

    private(set) var application: ProfileApplication?
    private var overrideSelection: OverrideSelection?

    var manualProfileID: String? {
        guard case .manual(let id) = overrideSelection else { return nil }
        return id
    }

    mutating func observe(_ application: ProfileApplication) {
        if self.application?.pid != application.pid { clearApplicationOverride() }
        self.application = application
    }

    mutating func forget(_ pid: pid_t) {
        guard application?.pid == pid else { return }
        application = nil
        clearApplicationOverride()
    }

    mutating func resumeAutomatic() {
        overrideSelection = nil
    }

    private mutating func clearApplicationOverride() {
        if case .forApplication = overrideSelection { overrideSelection = nil }
    }

    mutating func reconcile(in mappings: DialMappings) {
        let profile = mappings.profile(withID: overrideSelection?.profileID)
        if profile == nil || (manualProfileID != nil && profile?.application != nil) {
            resumeAutomatic()
        }
    }

    func active(in mappings: DialMappings) -> ActiveDialProfile {
        let selected = mappings.profile(withID: overrideSelection?.profileID)
        let id = selected?.id ?? mappings.automaticProfile(for: application?.bundleID)
        return ActiveDialProfile(id: id, name: mappings.profile(withID: id)?.name ?? DialMappings.fallbackProfileName,
                                 application: application, isManual: selected != nil)
    }

    mutating func selectManualProfile(_ id: String, in mappings: DialMappings) -> Bool {
        guard !id.isEmpty, let profile = mappings.profile(withID: id), profile.application == nil,
              overrideSelection != .manual(id) else { return false }
        overrideSelection = .manual(id)
        return true
    }

    mutating func selectApplicationProfile(_ id: String, for target: ProfileApplication, in mappings: DialMappings) -> Bool {
        guard let application, application.pid == target.pid, let bundleID = application.bundleID,
              !bundleID.isEmpty, bundleID == target.bundleID,
              mappings.profile(withID: id)?.application?.id.caseInsensitiveCompare(bundleID) == .orderedSame,
              active(in: mappings).id != id else { return false }
        return select(.profile(id), in: mappings)
    }

    @discardableResult
    mutating func select(_ target: ProfileSwitchTarget, in mappings: DialMappings) -> Bool {
        let previous = overrideSelection
        switch target {
        case .automatic:
            resumeAutomatic()
        case .profile(let id):
            guard application != nil, mappings.profile(withID: id) != nil else { return false }
            overrideSelection = .forApplication(id)
        case .next, .previous, .nextForApp, .previousForApp:
            guard let application else { return false }
            let current = active(in: mappings).id
            let next = mappings.profileID(for: target, applicationID: application.bundleID, currentID: current)
            guard let next, next != current else { return false }
            overrideSelection = .forApplication(next)
        }
        return previous != overrideSelection
    }
}
