// Double-click setup: installs, updates or removes the app, its background service and the print queue
// with a few dialogs, so nobody needs Terminal. install.sh does the same steps for scripted installs.

import AppKit
import CoreBluetooth
import Foundation

enum Setup {
    static let label = "local.y813.printservice"
    static let queue = "Y813"
    static let uri = "ipp://127.0.0.1:8631/ipp/print"
    static let appName = "Y813PrintService.app"
    static let fm = FileManager.default
    static let home = fm.homeDirectoryForCurrentUser
    static let plistURL = home.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    static let domain = "gui/\(getuid())"
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }

    // MARK: entry point

    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate(ignoringOtherApps: true)

        let installed = installedApp()
        let isThisCopy = installed.map { $0.standardizedFileURL.path == Bundle.main.bundleURL.standardizedFileURL.path } ?? false
        if let installed, isThisCopy || versionOf(installed) == version, serviceRunning(), queueExists() {
            switch ask("Y813 Label Printer is installed",
                       "Version \(version). Print 4×6 labels to “Y813 Label Printer” from any app.\n\nThe background service starts at login and connects to the printer over Bluetooth only while a label prints.",
                       ["Done", "Uninstall…", "Reinstall"]) {
            case .alertSecondButtonReturn: uninstall(installed)
            case .alertThirdButtonReturn: install(over: installed)
            default: break
            }
        } else if let installed {
            let from = versionOf(installed) ?? "an earlier version"
            let (title, text, button) = from == version
                ? ("Repair Y813 Label Printer?", "The background service or the printer isn't set up. This sets them up again.", "Repair")
                : ("Update Y813 Print Service?", "This replaces \(from) with version \(version) and restarts the background service.", "Update")
            if ask(title, text, [button, "Cancel"]) == .alertFirstButtonReturn {
                install(over: installed)
            }
        } else {
            if ask("Install Y813 Label Printer?",
                   """
                   This adds a printer called “Y813 Label Printer” for your NULLTONEX 4×6 Bluetooth label printer.

                   • The app is copied to your Applications folder.
                   • macOS asks whether it may use Bluetooth: click Allow.
                   • A small background service starts now and at each login.
                   • Adding the printer may ask for an administrator's password.
                   """, ["Install", "Cancel"]) == .alertFirstButtonReturn {
                install(over: nil)
            }
        }
        exit(0)
    }

    // MARK: install

    static func install(over existing: URL?) {
        // 1. Put the app in Applications (where it already is, else /Applications, else ~/Applications).
        let source = Bundle.main.bundleURL.standardizedFileURL
        var target = existing ?? URL(fileURLWithPath: "/Applications").appendingPathComponent(appName)
        stopService()
        if target.standardizedFileURL.path != source.path {
            do {
                target = try copyApp(from: source, to: target)
            } catch {
                do {
                    target = try copyApp(from: source, to: home.appendingPathComponent("Applications/\(appName)"))
                } catch {
                    return failed("Couldn't copy the app to Applications.", "\(error.localizedDescription)")
                }
            }
        }
        log("setup: installing \(version) at \(target.path)")

        // 2. Bluetooth permission (the prompt shows for an app opened by the user, not for the launchd service).
        let bluetooth = authorizeBluetooth()
        log("setup: bluetooth \(bluetooth)")

        // 3. Background service.
        do {
            try writeAgent(app: target)
        } catch {
            return failed("Couldn't set up the background service.", "\(error.localizedDescription)")
        }
        let boot = sh("/bin/launchctl", ["bootstrap", domain, plistURL.path])
        guard waitForService() else {
            return failed("The background service didn't start.", "\(boot.out)\nSee ~/Library/Logs/Y813PrintService.log")
        }

        // 4. Print queue.
        // Opened from a download: that copy isn't used anymore.
        let copiedNote = target.standardizedFileURL.path == source.path ? ""
            : "\n\nYou can delete the Y813PrintService you downloaded (and its zip). The installed copy is in \(target.deletingLastPathComponent().path.replacingOccurrences(of: home.path, with: "~"))."
        var queueNote = ""
        if !queueExists() {
            let lpArgs = ["-p", queue, "-E", "-v", uri, "-m", "everywhere", "-D", "Y813 Label Printer", "-L", "Bluetooth LE"]
            if sh("/usr/sbin/lpadmin", lpArgs).status != 0 && !asAdmin("/usr/sbin/lpadmin", lpArgs) {
                queueNote = "\n\nThe printer couldn't be added because that needs an administrator. Open this app again and enter an administrator's name and password when asked."
            }
        }

        // 5. Report.
        if bluetooth == "denied" {
            if ask("Bluetooth permission is off",
                   "Installed, but labels can't print until you turn on “Y813PrintService” in System Settings › Privacy & Security › Bluetooth.\(queueNote)\(copiedNote)",
                   ["Open Settings", "Later"]) == .alertFirstButtonReturn {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
            }
        } else {
            _ = ask(queueNote.isEmpty ? "Y813 Label Printer is ready" : "Almost done",
                    "Turn the printer on, open a 4×6 label PDF and print it to “Y813 Label Printer”. Leave the paper size at 4 × 6 in and scaling at 100 %.\(queueNote)\(copiedNote)",
                    ["Done"])
        }
    }

    static func copyApp(from source: URL, to target: URL) throws -> URL {
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.copyItem(at: source, to: target)
        _ = sh("/usr/bin/xattr", ["-dr", "com.apple.quarantine", target.path])
        return target
    }

    static func writeAgent(app: URL) throws {
        try fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent("Library/Logs"), withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [app.appendingPathComponent("Contents/MacOS/Y813PrintService").path, "serve", "--density", "11"],
            "RunAtLoad": true,
            "KeepAlive": true,
            "LimitLoadToSessionType": "Aqua",
            "StandardErrorPath": home.appendingPathComponent("Library/Logs/Y813PrintService.stderr.log").path,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: plistURL, options: .atomic)
    }

    // MARK: uninstall

    static func uninstall(_ installed: URL) {
        guard ask("Uninstall Y813 Label Printer?", "This removes the printer, the background service and the app.",
                  ["Uninstall", "Cancel"]) == .alertFirstButtonReturn else { return }
        if queueExists(), sh("/usr/sbin/lpadmin", ["-x", queue]).status != 0 {
            _ = asAdmin("/usr/sbin/lpadmin", ["-x", queue])
        }
        stopService()
        try? fm.removeItem(at: plistURL)
        log("setup: uninstalled")
        var done = false
        NSWorkspace.shared.recycle([installed]) { _, _ in done = true }
        let until = Date().addingTimeInterval(5)
        while !done && Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        _ = ask("Y813 Label Printer was removed", "The app was moved to the Trash.", ["Done"])
    }

    // MARK: state

    /// The app the LaunchAgent runs, if it's installed.
    static func installedApp() -> URL? {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let exe = (plist["ProgramArguments"] as? [String])?.first,
              let range = exe.range(of: "/Contents/MacOS/") else { return nil }
        let app = String(exe[..<range.lowerBound])
        return fm.fileExists(atPath: app) ? URL(fileURLWithPath: app) : nil
    }

    static func versionOf(_ app: URL) -> String? {
        Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static func queueExists() -> Bool {
        sh("/usr/bin/lpstat", ["-v", queue]).out.contains(uri)
    }

    static func serviceRunning() -> Bool {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        defer { close(s) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(8631).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    static func waitForService() -> Bool {
        for _ in 0..<40 {
            if serviceRunning() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return false
    }

    static func stopService() {
        _ = sh("/bin/launchctl", ["bootout", "\(domain)/\(label)"])
        // Wait for the old service to let go of the port.
        for _ in 0..<20 where serviceRunning() { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
    }

    // MARK: Bluetooth

    private final class Authorizer: NSObject, CBCentralManagerDelegate {
        var result: String?
        var central: CBCentralManager?
        func centralManagerDidUpdateState(_ c: CBCentralManager) {
            switch CBManager.authorization {
            case .allowedAlways: result = "allowed"
            case .denied, .restricted: result = "denied"
            default: break
            }
        }
    }

    static func authorizeBluetooth() -> String {
        switch CBManager.authorization {
        case .allowedAlways: return "allowed"
        case .denied, .restricted: return "denied"
        default: break
        }
        let a = Authorizer()
        a.central = CBCentralManager(delegate: a, queue: .main)
        let until = Date().addingTimeInterval(180)
        while a.result == nil && Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        return a.result ?? "timeout"
    }

    // MARK: helpers

    @discardableResult
    static func sh(_ exe: String, _ args: [String]) -> (status: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return (p.terminationStatus, out)
    }

    /// Run a command with an administrator's authorization (macOS asks for an admin name and password).
    static func asAdmin(_ exe: String, _ args: [String]) -> Bool {
        let quoted = ([exe] + args).map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let escaped = quoted.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = NSAppleScript(source: "do shell script \"\(escaped)\" with prompt \"Y813 Print Service wants to change your printers.\" with administrator privileges")
        var error: NSDictionary?
        script?.executeAndReturnError(&error)
        if let error { log("setup: admin command failed: \(error)") }
        return error == nil
    }

    static func ask(_ title: String, _ text: String, _ buttons: [String]) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }

    static func failed(_ title: String, _ detail: String) {
        log("setup: \(title) \(detail)")
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
