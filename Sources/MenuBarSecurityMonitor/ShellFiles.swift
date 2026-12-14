import Foundation

/// Which files to watch for shell startup: the ones the shells read, and the
/// ones pershunt found them loading.
enum ShellFiles {

    /// Matches pershunt's list; the files need not exist yet.
    static func startup(home: String) -> [String] {
        [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".zlogout", ".bash_profile",
         ".bashrc", ".bash_login", ".profile"].map { "\(home)/\($0)" }
            + ["zshenv", "zprofile", "zshrc", "zlogin", "zlogout", "profile", "bashrc"].map { "/etc/\($0)" }
    }

    /// Path an event may name → the names the check lists those files under.
    /// Folders below home count too: swapping one changes every file in it
    /// without an event naming any of them.
    static func watched(home: String, rows: [StartupRow]) -> [String: [String]] {
        let listed = rows.filter { $0.check == "shell" }.map(\.source)
        let inside = FolderWatcher.realPath(home) + "/"
        var names: [String: Set<String>] = [:]
        for path in startup(home: home) + listed {
            let name = StartupScan.clean(path)
            for place in places(path) {
                names[place, default: []].insert(name)
                var folder = (place as NSString).deletingLastPathComponent
                while folder.hasPrefix(inside) {
                    names[folder, default: []].insert(name)
                    folder = (folder as NSString).deletingLastPathComponent
                }
            }
        }
        return names.mapValues { $0.sorted() }
    }

    /// Where the name is, each link it goes through, and where it ends.
    private static func places(_ path: String) -> [String] {
        func located(_ path: String) -> String {
            let folder = FolderWatcher.realPath((path as NSString).deletingLastPathComponent)
            return (folder as NSString).appendingPathComponent((path as NSString).lastPathComponent)
        }
        var found = [located(path)]
        for _ in 0..<10 {
            let last = found[found.count - 1]
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: last) else { break }
            let next = target.hasPrefix("/") ? target
                : ((last as NSString).deletingLastPathComponent as NSString).appendingPathComponent(target)
            found.append(located((next as NSString).standardizingPath))
        }
        return found + [FolderWatcher.realPath(path)]
    }

    /// Folders to watch. Events cover everything under them.
    static func folders(_ names: [String: [String]]) -> [String] {
        Set(names.keys.map { ($0 as NSString).deletingLastPathComponent }).subtracting(["/"]).sorted()
    }
}
