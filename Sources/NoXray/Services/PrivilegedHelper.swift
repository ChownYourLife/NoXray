import Foundation
import NoXrayCore

struct AppError: Error, LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum HelperState: Equatable {
    case unknown
    case notInstalled
    case installed(String)
    case outdated(String)
    case unauthorized

    var isUsable: Bool {
        if case .installed = self { return true }
        return false
    }

    var canRestoreDNS: Bool {
        if case .outdated = self { return true }
        return isUsable
    }

    var title: String {
        switch self {
        case .unknown: return "Checking…"
        case .notInstalled: return "Not installed"
        case .installed(let version): return "Installed (v\(version))"
        case .outdated(let version): return "Update needed (installed v\(version))"
        case .unauthorized: return "Installed, but not authorized"
        }
    }
}

/// Bridge to NoXrayHelper (see Sources/NoXrayHelper/main.swift).
enum PrivilegedHelper {
    /// Must match `helperVersion` in the helper.
    static let bundledVersion = "1.5"
    static var path: String { Paths.helperInstallPath }

    static func status() async -> HelperState {
        guard FileManager.default.fileExists(atPath: path) else { return .notInstalled }
        let result = await Shell.run("/usr/bin/sudo", ["-n", path, "version"], timeout: 10)
        guard result.succeeded else { return .unauthorized }
        let version = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return version == bundledVersion ? .installed(version) : .outdated(version)
    }

    /// Runs a helper command through `sudo -n` (no password; allowed by /etc/sudoers.d/noxray).
    @discardableResult
    static func run(_ arguments: [String], timeout: TimeInterval = 30) async throws -> String {
        let result = await Shell.run("/usr/bin/sudo", ["-n", path] + arguments, timeout: timeout)
        guard result.succeeded else {
            let message = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if message.contains("password is required") {
                throw AppError("The NoXray helper isn't authorized. Reinstall it in Settings › Kill Switch.")
            }
            throw AppError(message.isEmpty ? "The NoXray helper failed (code \(result.status))." : message)
        }
        return result.stdout
    }

    /// Installs or updates the helper. Shows the macOS administrator prompt. With `core`, the
    /// protected Xray copy for TUN mode is installed in the same step.
    static func install(core: String? = nil) async throws {
        guard let bundled = Paths.bundledHelper else {
            throw AppError("This build doesn't contain NoXrayHelper. Build the app with scripts/build-app.sh.")
        }
        var command = "\(Shell.quote(bundled.path)) install --user \(Shell.quote(NSUserName()))"
        if let core = core { command += " --core \(Shell.quote(core))" }
        try await runAsAdministrator(command, prompt: core == nil
            ? "NoXray wants to install its helper for the kill switch."
            : "NoXray wants to install its helper and a protected copy of Xray for TUN mode.")
    }

    /// Copies `core` to the root-owned location the TUN frontend runs from.
    static func installProtectedCore(from core: String) async throws {
        try await runAsAdministrator("\(Shell.quote(path)) install-core \(Shell.quote(core))",
                                     prompt: "NoXray wants to install a protected copy of Xray for TUN mode.")
    }

    static func uninstall() async throws {
        guard FileManager.default.fileExists(atPath: path) else { return }
        try await runAsAdministrator("\(Shell.quote(path)) uninstall", prompt: "NoXray wants to remove its helper.")
    }

    private static func runAsAdministrator(_ command: String, prompt: String) async throws {
        let script = "do shell script \"\(appleScriptEscaped(command))\" with prompt \"\(appleScriptEscaped(prompt))\" with administrator privileges"
        let result = await Shell.run("/usr/bin/osascript", ["-e", script], timeout: 600)
        guard result.succeeded else {
            if result.output.contains("-128") { throw AppError("Cancelled.") }
            let message = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AppError(message.isEmpty ? "The administrator command failed." : message)
        }
    }

    private static func appleScriptEscaped(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// The pf-based kill switch.
enum KillSwitch {
    /// `tunInterface`: traffic into NoXray's TUN interface is allowed (TUN mode).
    static func enable(allowLAN: Bool, allowDNS: Bool, tunInterface: String? = nil) async throws {
        var arguments = ["ks-enable"]
        if allowLAN { arguments.append("--allow-lan") }
        if allowDNS { arguments.append("--allow-dns") }
        if let interface = tunInterface { arguments += ["--allow-interface", interface] }
        try await PrivilegedHelper.run(arguments)
    }

    static func disable() async throws {
        try await PrivilegedHelper.run(["ks-disable"])
    }

    static func isActive() async -> Bool {
        guard let output = try? await PrivilegedHelper.run(["ks-status"]) else { return false }
        return output.trimmingCharacters(in: .whitespacesAndNewlines) == "active"
    }
}

/// macOS system proxy (HTTP, HTTPS and SOCKS) for every enabled network service.
enum SystemProxy {
    private static let networksetup = "/usr/sbin/networksetup"

    static func services() async -> [String] {
        let result = await Shell.run(networksetup, ["-listallnetworkservices"], timeout: 15)
        return result.stdout.split(separator: "\n").map(String.init).filter { line in
            !line.isEmpty && !line.hasPrefix("*") && !line.hasPrefix("An asterisk")
        }
    }

    static func apply(httpPort: Int, socksPort: Int?, bypass: [String], helperAvailable: Bool) async throws {
        let host = "127.0.0.1"
        var failed = false
        for service in await services() {
            var commands: [[String]] = [
                ["-setwebproxy", service, host, String(httpPort)],
                ["-setsecurewebproxy", service, host, String(httpPort)],
            ]
            if let socks = socksPort {
                commands.append(["-setsocksfirewallproxy", service, host, String(socks)])
            } else {
                commands.append(["-setsocksfirewallproxystate", service, "off"])
            }
            commands.append(["-setproxybypassdomains", service] + (bypass.isEmpty ? ["Empty"] : bypass))
            for command in commands {
                let result = await Shell.run(networksetup, command, timeout: 15)
                if !result.succeeded || result.output.contains("Error") { failed = true; break }
            }
            if failed { break }
        }
        guard failed else { return }
        guard helperAvailable else {
            throw AppError("macOS refused to change the proxy settings. Install the helper (Settings › Kill Switch) and try again.")
        }
        var arguments = ["proxy-set", "--http", String(httpPort), "--host", host]
        if let socks = socksPort { arguments += ["--socks", String(socks)] }
        if !bypass.isEmpty { arguments += ["--bypass", bypass.joined(separator: ",")] }
        try await PrivilegedHelper.run(arguments, timeout: 60)
    }

    static func clear(helperAvailable: Bool) async throws {
        var failed = false
        for service in await services() {
            for state in ["-setwebproxystate", "-setsecurewebproxystate", "-setsocksfirewallproxystate"] {
                let result = await Shell.run(networksetup, [state, service, "off"], timeout: 15)
                if !result.succeeded || result.output.contains("Error") { failed = true }
            }
        }
        if failed {
            guard helperAvailable else { throw AppError("Couldn't turn the system proxy off.") }
            try await PrivilegedHelper.run(["proxy-clear"], timeout: 60)
        }
    }
}

/// TUN mode's root side: a protected copy of Xray, started by the helper with a config the helper
/// generates, that owns a utun interface and forwards every flow to the user's Xray over SOCKS.
enum TunFrontend {
    static let dnsAddress = XrayConfigBuilder.tunDNSAddress
    static let protectedDirectory = "/Library/Application Support/NoXrayHelper"
    static var protectedCorePath: String { protectedDirectory + "/xray" }
    static var dnsBackupFile: String { protectedDirectory + "/dns-backup.json" }
    static let runDirectory = "/private/var/run/noxray"
    static var pidFile: String { runDirectory + "/tun.pid" }
    static var logFile: String { runDirectory + "/tun.log" }

    static var protectedCoreInstalled: Bool { FileManager.default.isExecutableFile(atPath: protectedCorePath) }

    /// True while the system DNS points at the TUN (a backup of the real settings exists).
    static var dnsTakenOver: Bool { FileManager.default.fileExists(atPath: dnsBackupFile) }

    static func protectedCoreVersion() async -> String? {
        guard protectedCoreInstalled else { return nil }
        return await CoreLocator.version(of: protectedCorePath)
    }

    private static var pid: pid_t? {
        guard let text = try? String(contentsOfFile: pidFile, encoding: .utf8),
              let value = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), value > 1 else { return nil }
        return value
    }

    /// Whether the frontend process is alive (it runs as root, so kill(0) answers EPERM) and,
    /// if given, its interface still exists.
    static func isRunning(interface: String? = nil) -> Bool {
        guard let pid = pid else { return false }
        guard kill(pid, 0) == 0 || errno == EPERM else { return false }
        if let interface = interface { return if_nametoindex(interface) != 0 }
        return true
    }

    /// `preferred` if no interface has that name, otherwise the next free utunN.
    static func freeInterfaceName(preferred: String) -> String {
        let name = TunSettings.isValidInterfaceName(preferred) ? preferred : "utun217"
        if if_nametoindex(name) == 0 { return name }
        for number in 217...299 where if_nametoindex("utun\(number)") == 0 {
            return "utun\(number)"
        }
        return name
    }

    /// Starts the frontend and points the system DNS at it.
    static func start(socksPort: Int, interface: String, mtu: Int, logLevel: String) async throws {
        let level = ["debug", "info", "warning", "error", "none"].contains(logLevel) ? logLevel : "warning"
        try await PrivilegedHelper.run(["tun-start", "--socks-port", String(socksPort), "--name", interface,
                                        "--mtu", String(min(max(mtu, 1280), 9000)), "--log-level", level,
                                        "--set-dns"], timeout: 60)
    }

    /// Restores the system DNS and stops the frontend.
    static func stop() async throws {
        try await PrivilegedHelper.run(["tun-stop"], timeout: 60)
    }

    /// Points network services that appeared since the start at the TUN's DNS as well.
    static func reapplyDNS() async throws {
        try await PrivilegedHelper.run(["dns-set"], timeout: 60)
    }

    static func logTail(_ count: Int) -> [String] {
        guard let text = try? String(contentsOfFile: logFile, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").suffix(count).map(String.init)
    }
}
