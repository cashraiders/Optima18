import Foundation

enum VelvetPrefsRegistry {
    private static var browseURLKey: String { VelvetLaunchGlyphs.browseDefaultsKey }
    private static var firstLaunchKey: String { VelvetLaunchGlyphs.firstLaunchDefaultsKey }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: browseURLKey)
        UserDefaults.standard.removeObject(forKey: firstLaunchKey)
    }

    static var lastBrowseURL: String {
        get { UserDefaults.standard.string(forKey: browseURLKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: browseURLKey) }
    }

    static var isFirstLaunch: Bool {
        get {
            if UserDefaults.standard.object(forKey: firstLaunchKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: firstLaunchKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: firstLaunchKey) }
    }
}
