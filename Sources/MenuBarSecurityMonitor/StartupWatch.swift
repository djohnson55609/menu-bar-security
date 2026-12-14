import AppKit
import UserNotifications

extension Notification.Name {
    /// Posted on the main thread after you accept a baseline; object: its fingerprint.
    static let baselineAccepted = Notification.Name("baselineAccepted")
}

/// Checks startup items when the launch folders or shell files change, and every
/// few minutes for what neither shows: rewritten scripts and cron.
final class StartupWatch: NSObject, UNUserNotificationCenterDelegate {

    static let interval: TimeInterval = 300
    /// Shortest pause between checks, so constant file changes cannot keep it busy.
    static let pause: TimeInterval = 10

    static var folders: [String] {
        [ScriptRunner.accountHome() + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"]
    }

    /// Called on the main thread when the menu bar should be redrawn.
    var onUpdate: (() -> Void)?
    /// Called when a notification is clicked.
    var onOpen: (() -> Void)?

    private var monitor = PersistenceMonitor()
    private var watcher: FolderWatcher?
    private var shellWatcher: FolderWatcher?
    /// Path an event may name → the shell files it affects.
    private var shellNames: [String: [String]] = [:]
    private var shellFolders: [String] = []
    /// Shell files named by events since the last check began.
    private var touchedShell: Set<String> = []
    private var timer: Timer?
    private var isChecking = false
    private var checkAgain = false
    private var lastChecked: Date?
    private var notificationsOff = false
    private var watching = false
    private var hasNoBaseline = false
    /// Launch files named by events since the last check began.
    private var touched: Set<String> = []

    var count: Int { monitor.outstanding }
    var needsAttention: Bool { monitor.needsAttention }

    var statusLines: String {
        var lines = ["Startup items differing from baseline: \(count)"]
        if hasNoBaseline {
            lines.append("⚠︎ No baseline yet: open Scan Startup Items and accept one")
        } else if needsAttention {
            lines.append("⚠︎ Open Scan Startup Items: the check or the baseline has a problem")
        }
        if let lastChecked {
            lines.append("Last checked " + DateFormatter.localizedString(from: lastChecked, dateStyle: .none, timeStyle: .short))
        }
        if !watching { lines.append("⚠︎ Folders are not being watched") }
        if notificationsOff { lines.append("⚠︎ Notifications are off") }
        return lines.joined(separator: "\n")
    }

    /// Notifications need a real app bundle.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
    }

    func start() {
        let watcher = FolderWatcher(paths: Self.folders) { [weak self] paths in
            DispatchQueue.main.async { self?.changed(paths) }
        }
        watching = watcher.start()
        self.watcher = watcher
        watchShellFiles([])
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NotificationCenter.default.addObserver(forName: .baselineAccepted, object: nil, queue: .main) { [weak self] note in
            guard let self, let fingerprint = note.object as? String else { return }
            self.monitor.accepted(fingerprint: fingerprint)
            self.hasNoBaseline = false
            self.onUpdate?()
            self.check()
        }
        // The first check waits for the answer, so its alerts are not dropped.
        guard let center else { return check() }
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.check() }
        }
    }

    private func changed(_ paths: [String]) {
        for path in paths where path.hasSuffix(".plist")
            && Self.folders.contains((path as NSString).deletingLastPathComponent) {
            touched.insert(StartupScan.clean(path))
        }
        check()
    }

    private func watchShellFiles(_ rows: [StartupRow]) {
        shellNames = ShellFiles.watched(home: ScriptRunner.accountHome(), rows: rows)
        let folders = ShellFiles.folders(shellNames)
        guard folders != shellFolders || shellWatcher == nil else { return }
        shellFolders = folders
        // The home folder is busy, so only the shell files themselves count.
        let watcher = FolderWatcher(paths: folders) { [weak self] paths in
            DispatchQueue.main.async { self?.shellChanged(paths) }
        }
        shellWatcher = watcher.start() ? watcher : nil
    }

    private func shellChanged(_ paths: [String]) {
        let named = paths.flatMap { shellNames[$0] ?? [] }
        guard !named.isEmpty else { return }
        touchedShell.formUnion(named)
        check()
    }

    func check() {
        // A change that arrives during a check is looked at afterwards.
        guard !isChecking else { checkAgain = true; return }
        isChecking = true
        watching = (watcher?.refresh() ?? false) && (shellWatcher?.refresh() ?? false)
        center?.getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                self?.notificationsOff = settings.authorizationStatus == .denied
                self?.onUpdate?()
            }
        }
        let named = touched
        touched = []
        let shellNamed = touchedShell
        touchedShell = []
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try StartupScan.run() }
            DispatchQueue.main.async { self.finish(result, touched: named, shell: shellNamed) }
        }
    }

    private func finish(_ result: Result<StartupReport, Error>, touched named: Set<String>,
                        shell: Set<String>) {
        // The baseline is read here, on the main thread, where it is also saved.
        let state = Self.assess(result, baseline: Baseline.file, folders: Self.folders)
        var alerts = monitor.evaluate(state)
        if case .noBaseline = state { hasNoBaseline = true } else { hasNoBaseline = false }
        let report = try? result.get()
        let rows = report?.rows ?? []
        let sawShell = report.map { !$0.missing.contains("shell") } ?? false
        let known = (try? Baseline.load(from: Baseline.file))?.baseline.rows.map(\.source) ?? []
        alerts += monitor.fleeting(touched: named, listed: Set(rows.map(\.source)), known: Set(known),
                                   exists: { FileManager.default.fileExists(atPath: $0) })
        if sawShell, case .compared(_, let items, _) = state {
            alerts += monitor.rewritten(touched: shell, items: items,
                                        exists: { FileManager.default.fileExists(atPath: $0) })
        } else {
            // Not compared, so these writes are still unexplained.
            touchedShell.formUnion(shell)
        }
        // A failed check lists nothing; keep watching what the last one found.
        if sawShell { watchShellFiles(rows) }
        alerts.forEach(notify)
        lastChecked = Date()
        onUpdate?()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pause) {
            self.isChecking = false
            if self.checkAgain {
                self.checkAgain = false
                self.check()
            }
        }
    }

    static func assess(_ result: Result<StartupReport, Error>, baseline: URL,
                       folders: [String] = []) -> PersistenceMonitor.State {
        switch result {
        case .failure(let error):
            return .failed(error.localizedDescription)
        case .success(let report):
            do {
                guard let loaded = try Baseline.load(from: baseline) else { return .noBaseline }
                var problems = report.missing.isEmpty ? [] : report.failed + report.skipped
                for folder in folders where (try? FileManager.default.destinationOfSymbolicLink(atPath: folder)) != nil {
                    problems.append("\(folder) is a link to somewhere else")
                }
                let gaps = problems.isEmpty ? nil : problems.joined(separator: "; ")
                return .compared(fingerprint: loaded.fingerprint,
                                 items: Baseline.compare(report.rows, to: loaded.baseline, failed: report.missing),
                                 incomplete: gaps)
            } catch is Baseline.Outdated {
                return .unreadable("It is from an older version. Check your items and accept again.")
            } catch {
                return .unreadable("The file is damaged.")
            }
        }
    }

    private func notify(_ alert: PersistenceMonitor.Alert) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        // Repeated writes to one file replace their notification, not pile up.
        let identifier = alert.title.hasPrefix("Shell file") ? alert.title + alert.body : UUID().uuidString
        center?.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { self.onOpen?() }
        completionHandler()
    }
}
