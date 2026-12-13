import Foundation
import Security

/// Decides whether it is safe to run a script that will inherit Full Disk Access.
///
/// macOS ties that access to the app's code identity, which stays the same when a
/// bundled script is edited. So the app has to check for itself.
enum AppGuard {

    /// Only root can write to this folder. (`/Applications` is writable by admins.)
    /// Scripts are always run from this path, never from wherever the app says it is.
    static let installedApp = "/Applications/Utilities/MenuBarSecurityMonitor.app"

    /// Why no scan may run, or nil if it may.
    static func refusal(bundlePath: String, sealIsValid: Bool,
                        isHardened: Bool, isChangeable: Bool) -> String? {
        guard bundlePath == installedApp else {
            return "Scans only run from the app at \(installedApp). Install it with scripts/make-app.sh --install."
        }
        if isChangeable {
            return "The installed app can be changed without an administrator password, so it will not scan. Reinstall it."
        }
        if !sealIsValid || !isHardened {
            return "The app does not match what was built and signed. Remove its Full Disk Access, then rebuild and reinstall it."
        }
        return nil
    }

    private static func staticCode(at url: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess else { return nil }
        return code
    }

    /// True if every file in the bundle still matches what was signed.
    static func sealIsValid(at url: URL) -> Bool {
        guard let code = staticCode(at: url) else { return false }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    /// True if signed with the hardened runtime, which stops other programs
    /// loading their own libraries into the app (and so using its access).
    static func isHardened(at url: URL) -> Bool {
        guard let code = staticCode(at: url) else { return false }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
              let flags = (information as? [String: Any])?[kSecCodeInfoFlags as String] as? NSNumber
        else { return false }
        let hardenedRuntime: UInt32 = 0x10000
        return flags.uint32Value & hardenedRuntime != 0
    }

    /// True unless everything at and under `tree`, and its parent folder, is
    /// owned by root and writable by no one else.
    static func isChangeable(tree: String) -> Bool {
        let manager = FileManager.default
        var paths = [(tree as NSString).deletingLastPathComponent, tree]
        paths += (manager.enumerator(atPath: tree)?.allObjects as? [String] ?? [])
            .map { "\(tree)/\($0)" }
        return paths.contains { path in
            guard let attributes = try? manager.attributesOfItem(atPath: path),
                  let owner = attributes[.ownerAccountID] as? NSNumber,
                  let mode = attributes[.posixPermissions] as? NSNumber else { return true }
            return owner.intValue != 0 || mode.intValue & 0o022 != 0
        }
    }

    static func currentRefusal() -> String? {
        let url = URL(fileURLWithPath: installedApp)
        return refusal(bundlePath: Bundle.main.bundleURL.path,
                       sealIsValid: sealIsValid(at: url),
                       isHardened: isHardened(at: url),
                       isChangeable: isChangeable(tree: installedApp))
    }
}
