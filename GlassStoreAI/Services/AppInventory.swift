import Foundation
import ObjectiveC

/// Reads the installed-app list from `LSApplicationWorkspace`.
///
/// Public API cannot enumerate installed apps, so sideloading stores use this
/// private class. Every call is guarded: if the class or a selector ever goes
/// away, we return an empty map and the UI shows "unknown" instead of crashing.
enum AppInventory {
    /// bundle identifier -> short version string.
    static func installedApps() -> [String: String] {
        guard let workspace = defaultWorkspace() else { return [:] }

        let listSelector = NSSelectorFromString("allInstalledApplications")
        guard workspace.responds(to: listSelector),
              let apps = workspace.perform(listSelector)?.takeUnretainedValue() as? [NSObject] else {
            return [:]
        }

        let idSelector = NSSelectorFromString("bundleIdentifier")
        let versionSelector = NSSelectorFromString("shortVersionString")

        var result: [String: String] = [:]
        for app in apps {
            guard app.responds(to: idSelector),
                  let identifier = app.perform(idSelector)?.takeUnretainedValue() as? String else {
                continue
            }
            var version = ""
            if app.responds(to: versionSelector),
               let value = app.perform(versionSelector)?.takeUnretainedValue() as? String {
                version = value
            }
            result[identifier] = version
        }
        return result
    }

    static func isInstalled(_ bundleIdentifier: String) -> Bool {
        installedApps()[bundleIdentifier] != nil
    }

    private static func defaultWorkspace() -> NSObject? {
        guard let cls = NSClassFromString("LSApplicationWorkspace") else { return nil }
        let selector = NSSelectorFromString("defaultWorkspace")
        guard let method = class_getClassMethod(cls, selector) else { return nil }

        typealias WorkspaceFactory = @convention(c) (AnyObject, Selector) -> NSObject?
        let factory = unsafeBitCast(method_getImplementation(method), to: WorkspaceFactory.self)
        return factory(cls as AnyObject, selector)
    }
}
