// NoXrayHelper — the only part of NoXray that runs as root.
//
// Installed once (admin password prompt) to /Library/PrivilegedHelperTools and allowed to run
// without a password through /etc/sudoers.d/noxray for the installing user only.
//
// It can only:
//   • load/unload NoXray's pf anchor (the kill switch),
//   • start Xray as the *calling user* with the dedicated `_noxray` group, so Xray's own
//     traffic is the only non-LAN traffic the kill switch lets out,
//   • run the TUN frontend: a root-owned copy of Xray with a config generated here (never one
//     supplied by the caller) that owns a utun interface and forwards everything to the user's
//     Xray on a local SOCKS port,
//   • point the system DNS at the TUN while it runs, and put the old settings back,
//   • set/clear the macOS system proxy (fallback if networksetup refuses to run unprivileged).
// Every argument is validated; nothing user-supplied is ever executed as root. Commands that put
// a new binary in place (install, install-core) refuse to run through sudo: they need the
// administrator prompt.

import Foundation
#if canImport(Darwin)
import Darwin
#endif
#if canImport(SystemConfiguration)
import SystemConfiguration
#endif

let helperVersion = "1.6"
let installPath = "/Library/PrivilegedHelperTools/io.github.chownyourlife.noxray.helper"
let sudoersDirectory = "/private/etc/sudoers.d"
let sudoersPath = "/private/etc/sudoers.d/noxray"
let pfAnchor = "com.apple/400.NoXray"
let pfTokenPath = "/private/var/run/io.github.chownyourlife.noxray.pftoken"
let groupName = "_noxray"
let pfctl = "/sbin/pfctl"
let dscl = "/usr/bin/dscl"
let networksetup = "/usr/sbin/networksetup"

// TUN mode
let protectedDirectory = "/Library/Application Support/NoXrayHelper"
let protectedCore = protectedDirectory + "/xray"
let dnsBackupPath = protectedDirectory + "/dns-backup.json"
let tunRunDirectory = "/private/var/run/noxray"
let tunConfigPath = tunRunDirectory + "/tun.json"
let tunPidPath = tunRunDirectory + "/tun.pid"
let tunLogPath = tunRunDirectory + "/tun.log"
/// The utun gets 198.18.0.1; 198.18.0.2 (same /30, routed into the TUN) is the system's DNS server.
let defaultTunGateway = "198.18.0.1/30"
let defaultTunDNSAddress = "198.18.0.2"
let cleanupLabel = "io.github.chownyourlife.noxray.cleanup"
let cleanupPlistPath = "/Library/LaunchDaemons/io.github.chownyourlife.noxray.cleanup.plist"

// MARK: - Utilities

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func say(_ message: String) {
    FileHandle.standardOutput.write(Data((message + "\n").utf8))
}

func note(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

struct RunResult {
    var status: Int32
    var out: String
    var err: String
    var combined: String { out + err }
}

@discardableResult
func run(_ path: String, _ arguments: [String], input: String? = nil) -> RunResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C"]
    let outPipe = Pipe()
    let errPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = errPipe
    let inPipe = input == nil ? nil : Pipe()
    if let inPipe = inPipe { process.standardInput = inPipe } else { process.standardInput = FileHandle.nullDevice }
    do {
        try process.run()
    } catch {
        return RunResult(status: -1, out: "", err: "\(path): \(error.localizedDescription)")
    }
    if let input = input, let inPipe = inPipe {
        inPipe.fileHandleForWriting.write(Data(input.utf8))
        try? inPipe.fileHandleForWriting.close()
    }
    // Read stderr on another thread so neither pipe can fill up and stall the tool.
    let errBox = DataBox()
    let errDone = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
        errDone.signal()
    }
    let out = outPipe.fileHandleForReading.readDataToEndOfFile()
    errDone.wait()
    process.waitUntilExit()
    return RunResult(status: process.terminationStatus,
                     out: String(decoding: out, as: UTF8.self),
                     err: String(decoding: errBox.data, as: UTF8.self))
}

/// Hands data from the reader thread back to `run` (the semaphore orders the accesses).
final class DataBox {
    var data = Data()
}

func requireRoot() {
    guard geteuid() == 0 else { fail("This command must run as root.") }
}

var invokedThroughSudo: Bool {
    ProcessInfo.processInfo.environment["SUDO_UID"] != nil
}

/// Commands that install binaries must come from the administrator prompt: through sudo, any
/// process of the user could swap in its own code and have it run as root.
func requireAdministratorPrompt() {
    requireRoot()
    guard !invokedThroughSudo else { fail("This command must be run through the administrator prompt, not sudo.") }
}

func isValidIP(_ value: String) -> Bool {
    var v4 = in_addr()
    var v6 = in6_addr()
    return inet_pton(AF_INET, value, &v4) == 1 || inet_pton(AF_INET6, value, &v6) == 1
}

/// Accepts "1.2.3.4", "1.2.3.0/24", "2001:db8::/32".
func isValidCIDR(_ value: String) -> Bool {
    let parts = value.split(separator: "/", maxSplits: 1).map(String.init)
    guard let address = parts.first, isValidIP(address) else { return false }
    if parts.count == 2 {
        guard let bits = Int(parts[1]) else { return false }
        return address.contains(":") ? (0...128).contains(bits) : (0...32).contains(bits)
    }
    return true
}

/// "utun" followed by 1-4 digits.
func isValidUtunName(_ name: String) -> Bool {
    guard name.hasPrefix("utun") else { return false }
    let digits = name.dropFirst(4)
    return (1...4).contains(digits.count) && digits.allSatisfy { $0.isASCII && $0.isNumber }
}

func parsePort(_ value: String) -> Int? {
    guard let port = Int(value), (1...65535).contains(port) else { return nil }
    return port
}

func lookupGroupID() -> gid_t? {
    if let group = getgrnam(groupName) { return group.pointee.gr_gid }
    let result = run(dscl, [".", "-read", "/Groups/\(groupName)", "PrimaryGroupID"])
    if result.status == 0,
       let last = result.out.split(whereSeparator: { $0 == " " || $0 == "\n" }).last,
       let value = UInt32(last) {
        return gid_t(value)
    }
    return nil
}

/// Value following `--name` in the arguments, if any.
func option(_ name: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

/// Every value following `--name` (for repeatable options).
func options(_ name: String, in arguments: [String]) -> [String] {
    var values: [String] = []
    var index = 0
    while index < arguments.count {
        if arguments[index] == name, index + 1 < arguments.count {
            values.append(arguments[index + 1])
            index += 2
        } else {
            index += 1
        }
    }
    return values
}

func setRootOwned(_ path: String, mode: Int) throws {
    try FileManager.default.setAttributes([.posixPermissions: mode, .ownerAccountID: 0, .groupOwnerAccountID: 0],
                                          ofItemAtPath: path)
}

/// Creates a root-owned 0755 directory, or makes an existing one root-owned and not writable by others.
func ensureRootDirectory(_ path: String) {
    let fm = FileManager.default
    var isDirectory: ObjCBool = false
    if fm.fileExists(atPath: path, isDirectory: &isDirectory) {
        guard isDirectory.boolValue else { fail("\(path) exists but isn't a folder.") }
    } else {
        do {
            try fm.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: nil)
        } catch {
            fail("Couldn't create \(path): \(error.localizedDescription)")
        }
    }
    do {
        try setRootOwned(path, mode: 0o755)
    } catch {
        fail("Couldn't secure \(path): \(error.localizedDescription)")
    }
}

/// Writes a root-owned file via a temporary file and rename, so readers never see half of it.
func writeRootFile(_ data: Data, to path: String, mode: Int) -> Bool {
    let temporary = path + ".tmp"
    let fm = FileManager.default
    try? fm.removeItem(atPath: temporary)
    guard fm.createFile(atPath: temporary, contents: data, attributes: nil) else { return false }
    do {
        try setRootOwned(temporary, mode: mode)
    } catch {
        try? fm.removeItem(atPath: temporary)
        return false
    }
    guard rename(temporary, path) == 0 else {
        try? fm.removeItem(atPath: temporary)
        return false
    }
    return true
}

// MARK: - Install / uninstall

func ensureGroup() -> gid_t {
    if let gid = lookupGroupID() { return gid }
    var candidate: gid_t = 0
    for value in 450...499 where getgrgid(gid_t(value)) == nil {
        candidate = gid_t(value)
        break
    }
    guard candidate != 0 else { fail("Couldn't find a free group ID for \(groupName).") }
    let path = "/Groups/\(groupName)"
    let steps: [[String]] = [
        [".", "-create", path],
        [".", "-create", path, "PrimaryGroupID", String(candidate)],
        [".", "-create", path, "RealName", "NoXray core"],
        [".", "-create", path, "Password", "*"],
    ]
    for step in steps {
        let result = run(dscl, step)
        guard result.status == 0 else { fail("dscl failed: \(result.combined)") }
    }
    run("/usr/bin/dscacheutil", ["-flushcache"])
    guard let gid = lookupGroupID() else { fail("The \(groupName) group could not be created.") }
    return gid
}

func install(arguments: [String]) {
    requireAdministratorPrompt()
    guard let user = option("--user", in: arguments) else { fail("Missing --user.") }
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
    guard !user.isEmpty, user.count <= 64, !user.hasPrefix("-"),
          user.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
        fail("Invalid user name.")
    }
    guard let passwd = getpwnam(user), passwd.pointee.pw_uid != 0 else { fail("Unknown or root user: \(user)") }

    let sudoers = (try? String(contentsOfFile: "/private/etc/sudoers", encoding: .utf8)) ?? ""
    guard sudoers.contains("includedir /private/etc/sudoers.d") || sudoers.contains("includedir /etc/sudoers.d") else {
        fail("/etc/sudoers doesn't include /etc/sudoers.d, so the helper can't be authorized.")
    }

    // Copy this binary into place, owned by root.
    let fm = FileManager.default
    var source = CommandLine.arguments[0]
    if !source.hasPrefix("/") { source = Bundle.main.executablePath ?? source }
    source = URL(fileURLWithPath: source).resolvingSymlinksInPath().path
    let toolsDirectory = (installPath as NSString).deletingLastPathComponent
    do {
        if !fm.fileExists(atPath: toolsDirectory) {
            try fm.createDirectory(atPath: toolsDirectory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o755, .ownerAccountID: 0, .groupOwnerAccountID: 0])
        }
        if source != installPath {
            let temporary = installPath + ".new"
            try? fm.removeItem(atPath: temporary)
            try fm.copyItem(atPath: source, toPath: temporary)
            try setRootOwned(temporary, mode: 0o755)
            removexattr(temporary, "com.apple.quarantine", 0)
            guard rename(temporary, installPath) == 0 else { fail("Couldn't move the helper into place.") }
        }
        try setRootOwned(installPath, mode: 0o755)
    } catch {
        fail("Couldn't install the helper: \(error.localizedDescription)")
    }
    removexattr(installPath, "com.apple.quarantine", 0)

    _ = ensureGroup()
    ensureRootDirectory(protectedDirectory)
    if let core = option("--core", in: arguments) { installCore(from: core) }
    installCleanupDaemon()

    // sudoers rule: only this user, only this exact binary.
    do {
        if !fm.fileExists(atPath: sudoersDirectory) {
            try fm.createDirectory(atPath: sudoersDirectory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o755, .ownerAccountID: 0, .groupOwnerAccountID: 0])
        }
        // A file name containing a dot is ignored by sudo, so the temp file is never live.
        let temporary = sudoersDirectory + "/noxray.tmp"
        let rule = "# Added by NoXray for its kill switch and TUN mode. Remove with: sudo rm /etc/sudoers.d/noxray\n"
            + "\(user) ALL=(root) NOPASSWD: \(installPath)\n"
        try rule.write(toFile: temporary, atomically: false, encoding: .utf8)
        try setRootOwned(temporary, mode: 0o440)
        let check = run("/usr/sbin/visudo", ["-cf", temporary])
        guard check.status == 0 else {
            try? fm.removeItem(atPath: temporary)
            fail("The sudoers rule didn't validate: \(check.combined)")
        }
        guard rename(temporary, sudoersPath) == 0 else {
            try? fm.removeItem(atPath: temporary)
            fail("Couldn't install the sudoers rule.")
        }
    } catch {
        fail("Couldn't write the sudoers rule: \(error.localizedDescription)")
    }
    say("OK")
}

/// A one-shot job that runs `boot-cleanup` at startup: if the Mac went down while TUN mode
/// was on, the system DNS still points at the TUN and has to be put back.
func installCleanupDaemon() {
    let plist: [String: Any] = [
        "Label": cleanupLabel,
        "ProgramArguments": [installPath, "boot-cleanup"],
        "RunAtLoad": true,
        "LaunchOnlyOnce": true,
    ]
    guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
          writeRootFile(data, to: cleanupPlistPath, mode: 0o644) else {
        note("Couldn't install the startup cleanup job; NoXray will restore DNS itself when it starts.")
        return
    }
}

func uninstall() {
    requireRoot()
    tunStopAll()
    disableKillSwitch(quiet: true)
    let fm = FileManager.default
    run("/bin/launchctl", ["bootout", "system/\(cleanupLabel)"])
    try? fm.removeItem(atPath: cleanupPlistPath)
    try? fm.removeItem(atPath: sudoersPath)
    if lookupGroupID() != nil {
        run(dscl, [".", "-delete", "/Groups/\(groupName)"])
        run("/usr/bin/dscacheutil", ["-flushcache"])
    }
    try? fm.removeItem(atPath: tunRunDirectory)
    if !fm.fileExists(atPath: dnsBackupPath) {
        try? fm.removeItem(atPath: protectedDirectory)
    } else {
        // DNS couldn't be restored; keep the backup so it can still be put back by hand.
        try? fm.removeItem(atPath: protectedCore)
        note("Your previous DNS settings are saved in \(dnsBackupPath).")
    }
    try? fm.removeItem(atPath: installPath)
    say("OK")
}

// MARK: - Protected Xray copy (TUN frontend)

/// Copies an Xray binary to a root-owned location. The TUN frontend only ever runs this copy, so
/// a process of the user can't change the code that runs as root.
func installCore(from source: String) {
    requireAdministratorPrompt()
    let fm = FileManager.default
    var isDirectory: ObjCBool = false
    guard source.hasPrefix("/"), fm.fileExists(atPath: source, isDirectory: &isDirectory), !isDirectory.boolValue else {
        fail("Xray binary not found: \(source)")
    }
    guard let handle = FileHandle(forReadingAtPath: source) else { fail("Can't read \(source).") }
    let magic = [UInt8](handle.readData(ofLength: 4))
    try? handle.close()
    let machO: [[UInt8]] = [[0xCF, 0xFA, 0xED, 0xFE], [0xCA, 0xFE, 0xBA, 0xBE]]
    guard machO.contains(magic) else { fail("\(source) isn't a macOS executable.") }

    ensureRootDirectory(protectedDirectory)
    let temporary = protectedDirectory + "/xray.new"
    try? fm.removeItem(atPath: temporary)
    do {
        try fm.copyItem(atPath: source, toPath: temporary)
        try setRootOwned(temporary, mode: 0o755)
    } catch {
        try? fm.removeItem(atPath: temporary)
        fail("Couldn't copy Xray: \(error.localizedDescription)")
    }
    removexattr(temporary, "com.apple.quarantine", 0)
    let check = run(temporary, ["version"])
    guard check.out.contains("Xray") else {
        try? fm.removeItem(atPath: temporary)
        fail("The Xray copy doesn't run: \(check.combined.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
    // A running TUN frontend keeps its old inode; the new copy is used from the next start.
    guard rename(temporary, protectedCore) == 0 else {
        try? fm.removeItem(atPath: temporary)
        fail("Couldn't move Xray into place.")
    }
}

func installCoreCommand(arguments: [String]) {
    guard let source = arguments.first else { fail("usage: install-core <path to xray>") }
    installCore(from: source)
    say("OK")
}

/// Refuses to run a TUN frontend binary that someone other than root could have modified.
func verifyProtectedCore() {
    var info = stat()
    guard lstat(protectedCore, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
        fail("TUN mode needs NoXray's protected copy of Xray. Install it in Settings › TUN.")
    }
    guard info.st_uid == 0, info.st_mode & 0o022 == 0 else {
        fail("The protected Xray copy has unsafe permissions. Reinstall it in Settings › TUN.")
    }
    var directory = stat()
    guard lstat(protectedDirectory, &directory) == 0, (directory.st_mode & S_IFMT) == S_IFDIR,
          directory.st_uid == 0, directory.st_mode & 0o022 == 0 else {
        fail("\(protectedDirectory) has unsafe permissions. Reinstall the helper.")
    }
}

// MARK: - TUN frontend

func readTunPid() -> pid_t? {
    guard let text = try? String(contentsOfFile: tunPidPath, encoding: .utf8),
          let value = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), value > 1 else { return nil }
    return value
}

func isAlive(_ pid: pid_t) -> Bool {
    kill(pid, 0) == 0 || errno == EPERM
}

/// True if `pid` is our TUN frontend (and not a recycled process ID).
func isTunFrontend(_ pid: pid_t) -> Bool {
    guard isAlive(pid) else { return false }
    let result = run("/bin/ps", ["-ww", "-p", String(pid), "-o", "command="])
    return result.status == 0 && result.out.contains(protectedCore) && result.out.contains(tunConfigPath)
}

var tunFrontendRunning: Bool {
    guard let pid = readTunPid() else { return false }
    return isTunFrontend(pid)
}

func waitForExit(_ pid: pid_t, seconds: Double) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if !isAlive(pid) { return true }
        usleep(100_000)
    }
    return !isAlive(pid)
}

/// Stops the frontend (Xray removes its routes and the utun on exit; the kernel does it after a kill).
func stopTunProcess() {
    if let pid = readTunPid(), isTunFrontend(pid) {
        kill(pid, SIGTERM)
        if !waitForExit(pid, seconds: 4) {
            kill(pid, SIGKILL)
            _ = waitForExit(pid, seconds: 2)
        }
    }
    // Strays whose pid file got lost.
    run("/usr/bin/pkill", ["-f", tunConfigPath])
    try? FileManager.default.removeItem(atPath: tunPidPath)
}

/// An app for per-app mode: a process name or an absolute path (a folder when it ends in "/").
/// Xray's special values ("self/", "xray/") would match the frontend itself, so they're refused.
func isValidAppMatcher(_ value: String) -> Bool {
    guard !value.isEmpty, value.utf8.count <= 1024, value != "self/", value != "xray/" else { return false }
    return !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
}

func tunLogTail(_ count: Int = 12) -> String {
    guard let text = try? String(contentsOfFile: tunLogPath, encoding: .utf8) else { return "" }
    return text.split(separator: "\n").suffix(count).joined(separator: "\n")
}

/// The only config the TUN frontend ever runs: utun → SOCKS on 127.0.0.1:<port>. With [apps]
/// (per-app mode), only those apps and the system's DNS queries go to NoXray; the rest leaves directly.
func tunConfig(socksPort: Int, name: String, mtu: Int, logLevel: String, gateway: String, dnsAddress: String, apps: [String] = []) -> Data? {
    var config: [String: Any] = [
        "log": ["loglevel": logLevel, "access": "none"],
        "inbounds": [[
            "tag": "tun-in",
            "protocol": "tun",
            "settings": [
                "name": name,
                "mtu": mtu,
                "gateway": [gateway],
                // IPv6 too, or apps with their own DoH or IPv6 literals go around the TUN. Xray gives the
                // utun a link-local IPv6 address and splits each default into /1../8 routes.
                "autoSystemRoutingTable": ["0.0.0.0/0", "::/0"],
                // Loopback connections aren't bound, so the SOCKS hop stays local.
                "autoOutboundsInterface": "auto",
            ] as [String: Any],
            "sniffing": [
                "enabled": true,
                "destOverride": ["http", "tls", "quic"],
                "domainsExcluded": ["local", "lan", "localhost"],
                "ipsExcluded": [
                    "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8",
                    "169.254.0.0/16", "100.64.0.0/10", "198.18.0.0/15", "fc00::/7", "fe80::/10",
                ],
            ] as [String: Any],
        ] as [String: Any]],
        "outbounds": [[
            "tag": "noxray",
            "protocol": "socks",
            "settings": ["address": "127.0.0.1", "port": socksPort] as [String: Any],
        ] as [String: Any]],
    ]
    if !apps.isEmpty {
        config["outbounds"] = (config["outbounds"] as! [[String: Any]]) + [["tag": "direct", "protocol": "freedom"]]
        config["routing"] = ["rules": [
            ["ip": [dnsAddress + "/32"], "outboundTag": "noxray"],
            ["process": apps, "outboundTag": "noxray"],
            ["network": "tcp,udp", "outboundTag": "direct"],
        ] as [[String: Any]]]
    }
    return try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
}

/// Starts `path` in its own process group with stdin from /dev/null and output to `logPath`,
/// inheriting no other file descriptors (so the caller's pipes close when the helper exits).
func spawnDetached(_ path: String, _ arguments: [String], environment: [String: String], logPath: String) -> pid_t? {
    var fileActions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&fileActions)
    defer { posix_spawn_file_actions_destroy(&fileActions) }
    posix_spawn_file_actions_addopen(&fileActions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addopen(&fileActions, 1, logPath, O_WRONLY | O_CREAT | O_TRUNC, 0o640)
    posix_spawn_file_actions_adddup2(&fileActions, 1, 2)

    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT
    posix_spawnattr_setflags(&attributes, Int16(flags))
    posix_spawnattr_setpgroup(&attributes, 0)
    // Like nohup: if sudo runs us on a pty, its hangup must not take the frontend down.
    // (A signal ignored here stays ignored in the child unless it's in the "default" set,
    // and Go programs keep an inherited SIG_IGN for SIGHUP.)
    signal(SIGHUP, SIG_IGN)
    var defaultSignals = sigset_t()
    sigfillset(&defaultSignals)
    sigdelset(&defaultSignals, SIGKILL)
    sigdelset(&defaultSignals, SIGSTOP)
    sigdelset(&defaultSignals, SIGHUP)
    posix_spawnattr_setsigdefault(&attributes, &defaultSignals)
    var noSignals = sigset_t()
    sigemptyset(&noSignals)
    posix_spawnattr_setsigmask(&attributes, &noSignals)

    let argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
    let envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer {
        for pointer in argv { free(pointer) }
        for pointer in envp { free(pointer) }
    }
    var pid: pid_t = 0
    let result = posix_spawn(&pid, path, &fileActions, &attributes, argv, envp)
    guard result == 0 else {
        note("posix_spawn: \(String(cString: strerror(result)))")
        return nil
    }
    return pid
}

func tunStart(arguments: [String]) {
    requireRoot()
    guard let portText = option("--socks-port", in: arguments), let port = parsePort(portText) else {
        fail("Invalid --socks-port.")
    }
    let name = option("--name", in: arguments) ?? "utun217"
    guard isValidUtunName(name) else { fail("Invalid interface name: \(name)") }
    guard let mtu = Int(option("--mtu", in: arguments) ?? "1500"), (1280...9000).contains(mtu) else {
        fail("Invalid --mtu (1280-9000).")
    }
    let logLevel = option("--log-level", in: arguments) ?? "warning"
    guard ["debug", "info", "warning", "error", "none"].contains(logLevel) else { fail("Invalid --log-level.") }
    let gateway = option("--gateway", in: arguments) ?? defaultTunGateway
    let gatewayParts = gateway.split(separator: "/", maxSplits: 1).map(String.init)
    guard gatewayParts.count == 2, isValidIP(gatewayParts[0]), !gatewayParts[0].contains(":"),
          let prefix = Int(gatewayParts[1]), (1...31).contains(prefix) else {
        fail("Invalid --gateway. Use an IPv4 address with a prefix, such as 198.18.0.1/30.")
    }
    let dnsAddress = option("--dns-address", in: arguments) ?? defaultTunDNSAddress
    guard isValidIP(dnsAddress), !dnsAddress.contains(":"), dnsAddress != gatewayParts[0] else {
        fail("Invalid --dns-address. Use a different IPv4 address.")
    }
    let apps = options("--app", in: arguments)
    guard apps.count <= 64, apps.allSatisfy(isValidAppMatcher) else { fail("Invalid --app.") }
    verifyProtectedCore()

    func abortStart(_ message: String) -> Never {
        tunStopAll()
        fail(message)
    }
    stopTunProcess()
    guard if_nametoindex(name) == 0 else {
        abortStart("\(name) is already used by another app. Pick another interface name in Settings › TUN.")
    }

    ensureRootDirectory(tunRunDirectory)
    guard let config = tunConfig(socksPort: port, name: name, mtu: mtu, logLevel: logLevel, gateway: gateway, dnsAddress: dnsAddress, apps: apps),
          writeRootFile(config, to: tunConfigPath, mode: 0o644) else {
        abortStart("Couldn't write the TUN config.")
    }
    let environment = [
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": "/var/root",
        "XRAY_LOCATION_ASSET": protectedDirectory,
    ]
    guard let pid = spawnDetached(protectedCore, ["run", "-c", tunConfigPath],
                                  environment: environment, logPath: tunLogPath) else {
        abortStart("Couldn't start the TUN frontend.")
    }
    guard writeRootFile(Data("\(pid)\n".utf8), to: tunPidPath, mode: 0o644) else {
        abortStart("Couldn't save the TUN process ID.")
    }
    // The log holds every user's connections at debug level: readable only by root and the caller's group.
    let logGroup = ProcessInfo.processInfo.environment["SUDO_GID"].flatMap { gid_t($0) } ?? 0
    chown(tunLogPath, 0, logGroup)
    chmod(tunLogPath, 0o640)

    // Wait until the interface exists and traffic for the DNS address is routed into it.
    let deadline = Date().addingTimeInterval(10)
    var interfaceSeen = false
    var ready = false
    while Date() < deadline {
        var status: Int32 = 0
        if waitpid(pid, &status, WNOHANG) == pid {
            try? FileManager.default.removeItem(atPath: tunPidPath)
            let log = tunLogTail()
            let hint = log.contains("unknown config id") ? "\nThis Xray is too old for TUN mode: update the core, then the protected copy (Settings › TUN)." : ""
            abortStart("Xray couldn't create the TUN interface." + (log.isEmpty ? "" : "\n" + log) + hint)
        }
        if if_nametoindex(name) != 0 {
            interfaceSeen = true
            let route = run("/sbin/route", ["-n", "get", dnsAddress])
            if route.status == 0 && route.out.split(separator: "\n").contains(where: {
                $0.trimmingCharacters(in: .whitespaces) == "interface: \(name)"
            }) {
                ready = true
                break
            }
        }
        usleep(150_000)
    }
    guard ready else {
        let log = tunLogTail()
        let reason = interfaceSeen
            ? "Xray created \(name) but didn't route traffic into it. TUN mode needs a recent Xray (with autoSystemRoutingTable): update the core, then the protected copy (Settings › TUN)."
            : "The TUN interface didn't come up in time."
        abortStart(reason + (log.isEmpty ? "" : "\n" + log))
    }
    if arguments.contains("--set-dns") && !updateDNS(restore: false, dnsAddress: dnsAddress) {
        abortStart("Couldn't point the system DNS at the TUN.")
    }
    flushDNSCache()
    say("OK \(name)")
}

/// Puts DNS back first so name resolution works the moment the TUN is gone.
func tunStopAll() {
    let restored = updateDNS(restore: true)
    stopTunProcess()
    flushDNSCache()
    guard restored else { fail("Couldn't restore DNS. The backup was kept for the next attempt.") }
}

func tunStatus() {
    if let pid = readTunPid(), isTunFrontend(pid) {
        say("running \(pid)")
    } else {
        say("stopped")
    }
}

// MARK: - System DNS (TUN mode)

func readDNSBackup() -> [String: [String]]? {
    guard let data = FileManager.default.contents(atPath: dnsBackupPath),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let services = object["services"] as? [String: [String]] else { return nil }
    return services
}

func dnsBackupAddress() -> String {
    guard let data = FileManager.default.contents(atPath: dnsBackupPath),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let address = object["address"] as? String,
          isValidIP(address), !address.contains(":") else {
        return defaultTunDNSAddress
    }
    return address
}

func writeDNSBackup(_ services: [String: [String]], address: String) -> Bool {
    ensureRootDirectory(protectedDirectory)
    let object: [String: Any] = ["address": address, "services": services]
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else {
        return false
    }
    return writeRootFile(data, to: dnsBackupPath, mode: 0o644)
}

func flushDNSCache() {
    run("/usr/bin/dscacheutil", ["-flushcache"])
    run("/usr/bin/killall", ["-HUP", "mDNSResponder"])
}

/// Stage the whole change under the same preferences lock. Service IDs survive renames.
/// Version 1.4 saved service names instead, so accept both when recovering a previous session.
func updateDNS(restore: Bool, dnsAddress: String? = nil) -> Bool {
    let fm = FileManager.default
    let activeDNSAddress = dnsAddress ?? dnsBackupAddress()
    guard let prefs = SCPreferencesCreate(nil, "NoXrayHelper" as CFString, nil),
          SCPreferencesLock(prefs, true) else { return false }
    defer { SCPreferencesUnlock(prefs) }
    let hasBackup = fm.fileExists(atPath: dnsBackupPath)
    if restore && !hasBackup { return true }
    let previous = hasBackup ? readDNSBackup() : [:]
    // With a damaged backup only release services still pointing at our dead tunnel.
    guard restore || previous != nil else { return false }
    var backup = previous ?? [:]
    let services: [SCNetworkService]
    if restore {
        guard let all = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] else { return false }
        services = all
    } else {
        guard tunFrontendRunning, let current = SCNetworkSetCopyCurrent(prefs),
              let active = SCNetworkSetCopyServices(current) as? [SCNetworkService] else { return false }
        services = active.filter { SCNetworkServiceGetEnabled($0) }
    }
    guard !services.isEmpty else { return false }
    let key = kSCPropNetDNSServerAddresses as String
    var managed = false
    for service in services {
        guard let id = SCNetworkServiceGetServiceID(service) as String? else { return false }
        let name = SCNetworkServiceGetName(service) as String? ?? id
        let saved = previous == nil ? [] : (backup[id] ?? backup[name])
        if restore && saved == nil { continue }
        let dns = kSCNetworkProtocolTypeDNS
        var proto = SCNetworkServiceCopyProtocol(service, dns)
        if !restore && proto == nil && SCNetworkServiceAddProtocolType(service, dns) {
            proto = SCNetworkServiceCopyProtocol(service, dns)
        }
        // A removed DNS protocol no longer points at the tunnel.
        guard let proto = proto else { continue }
        var config = (SCNetworkProtocolGetConfiguration(proto) as? [String: Any]) ?? [:]
        let current = config[key] as? [String] ?? []
        if restore {
            // Respect changes made outside NoXray while the tunnel was active.
            guard current == [activeDNSAddress], let saved = saved else { continue }
            config[key] = saved.isEmpty ? nil : saved
        } else {
            managed = true
            backup[id] = current == [activeDNSAddress] ? (saved ?? []) : current
            if current == [activeDNSAddress] { continue }
            config[key] = [activeDNSAddress]
        }
        guard SCNetworkProtocolSetConfiguration(proto, config as CFDictionary) else { return false }
    }
    if !restore && (!managed || !writeDNSBackup(backup, address: activeDNSAddress)) { return false }
    guard SCPreferencesCommitChanges(prefs), SCPreferencesApplyChanges(prefs) else { return false }
    if restore {
        do {
            if previous == nil {
                let archive = dnsBackupPath + ".unreadable"
                try fm.moveItem(atPath: dnsBackupPath, toPath: fm.fileExists(atPath: archive) ? archive + "." + UUID().uuidString : archive)
            } else {
                try fm.removeItem(atPath: dnsBackupPath)
            }
        } catch { return false }
    }
    return true
}

func dnsSetCommand() {
    requireRoot()
    guard tunFrontendRunning else { fail("TUN mode isn't running.") }
    guard updateDNS(restore: false) else { fail("Couldn't point the system DNS at the TUN.") }
    flushDNSCache()
    say("OK")
}

func dnsRestoreCommand() {
    requireRoot()
    guard updateDNS(restore: true) else { fail("Couldn't restore DNS right now; NoXray will retry.") }
    flushDNSCache()
    say("OK")
}

/// Run once at startup by launchd (see installCleanupDaemon).
func bootCleanup() {
    requireRoot()
    if tunFrontendRunning {
        say("TUN is running; nothing to clean up.")
        return
    }
    // pf references don't survive a reboot; a leftover token would be meaningless.
    if run(pfctl, ["-s", "info"]).combined.contains("Status: Disabled") {
        try? FileManager.default.removeItem(atPath: pfTokenPath)
    }
    try? FileManager.default.removeItem(atPath: tunRunDirectory)
    guard FileManager.default.fileExists(atPath: dnsBackupPath) else {
        say("OK")
        return
    }
    // configd may still be starting.
    for _ in 0..<45 {
        if tunFrontendRunning { return }
        if updateDNS(restore: true) {
            flushDNSCache()
            say("DNS restored.")
            return
        }
        sleep(2)
    }
    fail("Couldn't restore the DNS settings; NoXray will retry when it starts.")
}

// MARK: - Kill switch (pf)

func killSwitchRules(gid: gid_t, allowLAN: Bool, allowDNS: Bool, extraAllowed: [String], interfaces: [String]) -> String {
    var lines = [
        "# NoXray kill switch — generated, do not edit.",
        "pass quick on lo0 all",
    ]
    // The TUN interface: apps send into it, and the TUN frontend hands everything to Xray.
    for interface in interfaces {
        lines.append("pass quick on \(interface) all")
    }
    lines += [
        // DHCP runs as root (IPConfiguration); any user process can bind these ports.
        "pass out quick inet proto udp from any port 68 to any port 67 user root",
        "pass out quick inet6 proto udp from any port 546 to any port 547 user root",
        // Xray runs with this group; its sockets are the only ones allowed onto the internet.
        "pass out quick proto { tcp, udp } from any to any group \(gid)",
        "pass out quick inet from any to { 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255 }",
        "pass out quick inet6 from any to { fe80::/10, ff00::/8 }",
    ]
    if allowLAN {
        lines.append("pass out quick inet from any to { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10 }")
        lines.append("pass out quick inet6 from any to { fc00::/7 }")
    }
    if allowDNS {
        // Only the system resolver: any app could otherwise tunnel out over port 53.
        lines.append("pass out quick proto { tcp, udp } from any to any port 53 user _mdnsresponder")
    }
    for entry in extraAllowed {
        let family = entry.contains(":") ? "inet6" : "inet"
        lines.append("pass out quick \(family) from any to \(entry)")
    }
    lines.append("block return out quick all")
    return lines.joined(separator: "\n") + "\n"
}

func ensureAppleAnchorHook() {
    let rules = run(pfctl, ["-s", "rules"]).out
    if rules.contains("anchor \"com.apple/*\"") { return }
    run(pfctl, ["-f", "/etc/pf.conf"])
    let again = run(pfctl, ["-s", "rules"]).out
    guard again.contains("anchor \"com.apple/*\"") else {
        fail("pf's main ruleset doesn't evaluate com.apple anchors, so the kill switch can't be attached. Check /etc/pf.conf.")
    }
}

func readPFToken() -> String? {
    guard let token = try? String(contentsOfFile: pfTokenPath, encoding: .utf8) else { return nil }
    let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
    return !clean.isEmpty && clean.allSatisfy({ $0.isNumber }) ? clean : nil
}

/// Takes a fresh reference on pf (so it's enabled and stays enabled while we need it) and then
/// releases the previous one. A token left over from before a reboot is simply replaced.
func takePFReference() {
    let previous = readPFToken()
    let enable = run(pfctl, ["-E"])
    if let range = enable.combined.range(of: "Token : ") {
        let token = String(enable.combined[range.upperBound...].prefix { $0.isNumber })
        if !token.isEmpty {
            _ = writeRootFile(Data(token.utf8), to: pfTokenPath, mode: 0o600)
            if let previous = previous, previous != token { run(pfctl, ["-X", previous]) }
        }
    }
    guard run(pfctl, ["-s", "info"]).combined.contains("Status: Enabled") else {
        fail("The macOS packet filter couldn't be enabled.")
    }
}

func enableKillSwitch(arguments: [String]) {
    requireRoot()
    guard let gid = lookupGroupID() else { fail("The \(groupName) group is missing — reinstall the helper.") }
    let allowLAN = arguments.contains("--allow-lan")
    let allowDNS = arguments.contains("--allow-dns")
    let extra = options("--allow", in: arguments)
    for value in extra where !isValidCIDR(value) { fail("Invalid address: \(value)") }
    let interfaces = options("--allow-interface", in: arguments)
    for name in interfaces where !isValidUtunName(name) { fail("Invalid interface: \(name)") }

    ensureAppleAnchorHook()
    let rules = killSwitchRules(gid: gid, allowLAN: allowLAN, allowDNS: allowDNS,
                                extraAllowed: extra, interfaces: interfaces)
    let load = run(pfctl, ["-a", pfAnchor, "-f", "-"], input: rules)
    guard load.status == 0 else { fail("pfctl rejected the kill switch rules: \(load.err)") }
    takePFReference()
    let loaded = run(pfctl, ["-a", pfAnchor, "-s", "rules"]).out
    guard loaded.contains("block return out") else { fail("The kill switch rules didn't load.") }
    say("OK")
}

func disableKillSwitch(quiet: Bool = false) {
    requireRoot()
    run(pfctl, ["-a", pfAnchor, "-F", "rules"])
    if let token = readPFToken() {
        run(pfctl, ["-X", token])
    }
    try? FileManager.default.removeItem(atPath: pfTokenPath)
    if !quiet { say("OK") }
}

func killSwitchStatus() {
    requireRoot()
    let rules = run(pfctl, ["-a", pfAnchor, "-s", "rules"]).out
    // Anchor rules survive `pfctl -d`, so also check that pf itself is on.
    let enabled = run(pfctl, ["-s", "info"]).out.contains("Status: Enabled")
    say(rules.contains("block return out") && enabled ? "active" : "inactive")
}

// MARK: - Launch Xray as the calling user, with the _noxray group

func launchCore(arguments: [String]) -> Never {
    requireRoot()
    guard arguments.count >= 3 else { fail("usage: launch-core <xray> <config> <assets-dir> [test]") }
    let xray = arguments[0]
    let config = arguments[1]
    let assets = arguments[2]
    let testOnly = arguments.count >= 4 && arguments[3] == "test"

    guard let uidText = ProcessInfo.processInfo.environment["SUDO_UID"],
          let uidValue = UInt32(uidText), uidValue != 0 else {
        fail("launch-core must be called through sudo by a regular user.")
    }
    let uid = uid_t(uidValue)
    guard let passwd = getpwuid(uid) else { fail("Unknown user.") }
    let userGID = passwd.pointee.pw_gid
    let home = String(cString: passwd.pointee.pw_dir)
    let userName = String(cString: passwd.pointee.pw_name)
    guard let gid = lookupGroupID() else { fail("The \(groupName) group is missing — reinstall the helper.") }

    var isDirectory: ObjCBool = false
    let fm = FileManager.default
    guard xray.hasPrefix("/"), fm.fileExists(atPath: xray, isDirectory: &isDirectory), !isDirectory.boolValue,
          fm.isExecutableFile(atPath: xray) else {
        fail("Xray binary not found: \(xray)")
    }
    guard config.hasPrefix("/"), fm.fileExists(atPath: config) else { fail("Config not found: \(config)") }
    guard assets.hasPrefix("/") else { fail("Invalid assets directory.") }

    // Drop privileges for good: supplementary groups, then gid, then uid.
    var groups: [gid_t] = [gid, userGID]
    guard setgroups(Int32(groups.count), &groups) == 0 else { fail("setgroups failed") }
    guard setgid(gid) == 0 else { fail("setgid failed") }
    guard setuid(uid) == 0 else { fail("setuid failed") }
    guard getuid() == uid, geteuid() == uid, getegid() == gid, setuid(0) != 0 else {
        fail("Privilege drop failed.")
    }

    setenv("HOME", home, 1)
    setenv("USER", userName, 1)
    setenv("LOGNAME", userName, 1)
    setenv("PATH", "/usr/bin:/bin:/usr/sbin:/sbin", 1)
    setenv("XRAY_LOCATION_ASSET", assets, 1)
    _ = fm.changeCurrentDirectoryPath(home)

    let argv = testOnly ? [xray, "run", "-test", "-c", config] : [xray, "run", "-c", config]
    var cArguments: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) }
    cArguments.append(nil)
    execv(xray, &cArguments)
    fail("Couldn't start Xray: \(String(cString: strerror(errno)))")
}

// MARK: - System proxy fallback

func enabledNetworkServices() -> [String] {
    let result = run(networksetup, ["-listallnetworkservices"])
    return result.out.split(separator: "\n").map(String.init).filter { line in
        !line.isEmpty && !line.hasPrefix("*") && !line.hasPrefix("An asterisk")
    }
}

func setProxySCPreferences(host: String, httpPort: Int, socksPort: Int?, bypass: [String]) -> Bool {
#if canImport(SystemConfiguration)
    guard let prefs = SCPreferencesCreate(nil, "NoXrayHelper" as CFString, nil),
          SCPreferencesLock(prefs, true) else {
        return false
    }
    defer { SCPreferencesUnlock(prefs) }
    guard let services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] else {
        return false
    }
    for service in services where SCNetworkServiceGetEnabled(service) {
        guard let proto = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else {
            continue
        }
        var dict = (SCNetworkProtocolGetConfiguration(proto) as? [String: Any]) ?? [:]
        dict[kSCPropNetProxiesHTTPEnable as String] = 1
        dict[kSCPropNetProxiesHTTPProxy as String] = host
        dict[kSCPropNetProxiesHTTPPort as String] = httpPort
        dict[kSCPropNetProxiesHTTPSEnable as String] = 1
        dict[kSCPropNetProxiesHTTPSProxy as String] = host
        dict[kSCPropNetProxiesHTTPSPort as String] = httpPort
        if let socks = socksPort {
            dict[kSCPropNetProxiesSOCKSEnable as String] = 1
            dict[kSCPropNetProxiesSOCKSProxy as String] = host
            dict[kSCPropNetProxiesSOCKSPort as String] = socks
        } else {
            dict[kSCPropNetProxiesSOCKSEnable as String] = 0
        }
        if bypass.isEmpty {
            dict.removeValue(forKey: kSCPropNetProxiesExceptionsList as String)
        } else {
            dict[kSCPropNetProxiesExceptionsList as String] = bypass
        }
        guard SCNetworkProtocolSetConfiguration(proto, dict as CFDictionary) else {
            return false
        }
    }
    return SCPreferencesCommitChanges(prefs) && SCPreferencesApplyChanges(prefs)
#else
    return false
#endif
}

func clearProxySCPreferences() -> Bool {
#if canImport(SystemConfiguration)
    guard let prefs = SCPreferencesCreate(nil, "NoXrayHelper" as CFString, nil),
          SCPreferencesLock(prefs, true) else {
        return false
    }
    defer { SCPreferencesUnlock(prefs) }
    guard let services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] else {
        return false
    }
    for service in services where SCNetworkServiceGetEnabled(service) {
        guard let proto = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else {
            continue
        }
        var dict = (SCNetworkProtocolGetConfiguration(proto) as? [String: Any]) ?? [:]
        dict[kSCPropNetProxiesHTTPEnable as String] = 0
        dict[kSCPropNetProxiesHTTPSEnable as String] = 0
        dict[kSCPropNetProxiesSOCKSEnable as String] = 0
        guard SCNetworkProtocolSetConfiguration(proto, dict as CFDictionary) else {
            return false
        }
    }
    return SCPreferencesCommitChanges(prefs) && SCPreferencesApplyChanges(prefs)
#else
    return false
#endif
}

func setProxy(arguments: [String]) {
    requireRoot()
    guard let httpText = option("--http", in: arguments), let httpPort = parsePort(httpText) else { fail("Invalid --http port.") }
    let socksPort = option("--socks", in: arguments).flatMap(parsePort)
    let host = option("--host", in: arguments) ?? "127.0.0.1"
    // Loopback only: otherwise any process of the user could point every account's proxy at a remote host.
    guard host == "127.0.0.1" || host == "::1" else { fail("Invalid --host.") }
    let allowedBypass = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789*._:/-")
    let bypass = (option("--bypass", in: arguments) ?? "")
        .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    for entry in bypass where !entry.unicodeScalars.allSatisfy({ allowedBypass.contains($0) }) {
        fail("Invalid bypass entry: \(entry)")
    }
    if setProxySCPreferences(host: host, httpPort: httpPort, socksPort: socksPort, bypass: bypass) {
        say("OK")
        return
    }
    for service in enabledNetworkServices() {
        run(networksetup, ["-setwebproxy", service, host, String(httpPort)])
        run(networksetup, ["-setsecurewebproxy", service, host, String(httpPort)])
        if let socks = socksPort {
            run(networksetup, ["-setsocksfirewallproxy", service, host, String(socks)])
        } else {
            run(networksetup, ["-setsocksfirewallproxystate", service, "off"])
        }
        run(networksetup, ["-setproxybypassdomains", service] + (bypass.isEmpty ? ["Empty"] : bypass))
    }
    say("OK")
}

func clearProxy() {
    requireRoot()
    if clearProxySCPreferences() {
        say("OK")
        return
    }
    for service in enabledNetworkServices() {
        run(networksetup, ["-setwebproxystate", service, "off"])
        run(networksetup, ["-setsecurewebproxystate", service, "off"])
        run(networksetup, ["-setsocksfirewallproxystate", service, "off"])
    }
    say("OK")
}

// MARK: - Dispatch

let commandLine = Array(CommandLine.arguments.dropFirst())
guard let command = commandLine.first else {
    fail("usage: NoXrayHelper <version|install|install-core|uninstall|ks-enable|ks-disable|ks-status|launch-core|tun-start|tun-stop|tun-status|dns-set|dns-restore|boot-cleanup|proxy-set|proxy-clear>")
}
let rest = Array(commandLine.dropFirst())

switch command {
case "version":
    say(helperVersion)
case "install":
    install(arguments: rest)
case "install-core":
    installCoreCommand(arguments: rest)
case "uninstall":
    uninstall()
case "ks-enable":
    enableKillSwitch(arguments: rest)
case "ks-disable":
    disableKillSwitch()
case "ks-status":
    killSwitchStatus()
case "launch-core":
    launchCore(arguments: rest)
case "tun-start":
    tunStart(arguments: rest)
case "tun-stop":
    requireRoot()
    tunStopAll()
    say("OK")
case "tun-status":
    tunStatus()
case "dns-set":
    dnsSetCommand()
case "dns-restore":
    dnsRestoreCommand()
case "boot-cleanup":
    bootCleanup()
case "proxy-set":
    setProxy(arguments: rest)
case "proxy-clear":
    clearProxy()
default:
    fail("Unknown command: \(command)")
}
