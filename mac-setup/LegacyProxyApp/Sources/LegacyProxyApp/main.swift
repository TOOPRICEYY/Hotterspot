import AppKit
import Foundation

enum ForwarderMode: String, CaseIterable {
    case socat
    case tun2socks

    var displayName: String {
        switch self {
        case .socat: return "socat HTTP forwarder"
        case .tun2socks: return "tun2socks route tunnel"
        }
    }
}

struct ProxyConfiguration: Equatable {
    var forwarderMode: ForwarderMode = .tun2socks
    var serviceName: String = "AdHoc"
    var localHost: String = "127.0.0.1"
    var localPort: Int = 9877
    var remoteHost: String = "192.168.2.5"
    var remotePort: Int = 9877
    var socatPath: String = "/opt/homebrew/bin/socat"
    var tun2socksPath: String = "/opt/homebrew/bin/tun2socks"
    var socksHost: String = "192.168.2.5"
    var socksPort: Int = 9876
    var upstreamInterface: String = "bridge100"
    var upstreamAddress: String = "192.168.2.1"
    var upstreamNetmask: String = "255.255.255.0"
    var tunDevice: String = "utun233"
    var tunAddress: String = "198.18.0.1"
    var tunNetmask: String = "255.255.0.0"
    var dnsServers: String = "1.1.1.1 1.0.0.1 8.8.8.8"
    var healthInterval: TimeInterval = 5
    var failureThreshold: Int = 2
    var proxySmokeURL: String = "http://example.com/"
}

enum AppLog {
    static let directoryURL: URL = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Logs/LegacyProxyApp", isDirectory: true)
    }()

    static let fileURL = directoryURL.appendingPathComponent("legacy-proxy.log")
}

enum PrivilegedNetworkHelper {
    static let tun2socksStateDirectoryURL = URL(fileURLWithPath: "/tmp/ios-socks-server-tun2socks", isDirectory: true)
    static let tun2socksPIDURL = tun2socksStateDirectoryURL.appendingPathComponent("tun2socks.pid")
    static let tun2socksLogURL = tun2socksStateDirectoryURL.appendingPathComponent("tun2socks.log")

    private static let commandDirectoryURL = URL(fileURLWithPath: "/Library/Application Support/Hotterspot/commands", isDirectory: true)

    static func run(action: String, arguments: [String], timeout: TimeInterval = 15) throws -> Bool {
        let requestID = UUID().uuidString
        let commandURL = commandDirectoryURL.appendingPathComponent("\(requestID).cmd")
        let doneURL = commandDirectoryURL.appendingPathComponent("\(requestID).done")
        let fields = [requestID, action] + arguments
        let payload = fields.joined(separator: "\t") + "\n"

        do {
            try payload.write(to: commandURL, atomically: true, encoding: .utf8)
        } catch {
            return false
        }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: doneURL.path) {
                let response = (try? String(contentsOf: doneURL, encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                try? FileManager.default.removeItem(at: doneURL)
                if response == "OK" {
                    return true
                }
                throw Shell.ShellError.launchFailed(response.isEmpty ? "Privileged helper failed." : response)
            }
            Thread.sleep(forTimeInterval: 0.1)
        }

        throw Shell.ShellError.launchFailed("Timed out waiting for the Hotterspot privileged helper.")
    }
}

enum ProxyState: String {
    case stopped = "Stopped"
    case starting = "Starting"
    case healthy = "Healthy"
    case degraded = "Degraded"
    case recovering = "Recovering"
    case stopping = "Stopping"
    case failed = "Failed"
}

struct CommandResult {
    let status: Int32
    let output: String
}

struct HealthSnapshot {
    let checkedAt: Date
    let mode: ForwarderMode
    let socatRunning: Bool
    let tun2socksRunning: Bool
    let externalForwarderDetected: Bool
    let localPortReachable: Bool
    let remotePortReachable: Bool
    let proxyConfigured: Bool
    let proxyFetchSucceeded: Bool
    let details: String

    var isHealthy: Bool {
        switch mode {
        case .socat:
            if externalForwarderDetected {
                return localPortReachable
            }
            return socatRunning && proxyConfigured
        case .tun2socks:
            return tun2socksRunning && proxyFetchSucceeded
        }
    }
}

final class Shell {
    enum ShellError: LocalizedError {
        case launchFailed(String)
        case failed(CommandResult)

        var errorDescription: String? {
            switch self {
            case .launchFailed(let message):
                return message
            case .failed(let result):
                return result.output.isEmpty ? "Command failed with status \(result.status)" : result.output
            }
        }
    }

    @discardableResult
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval = 15, environment: [String: String]? = nil) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            throw ShellError.launchFailed("\(executable): \(error.localizedDescription)")
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.2)
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return CommandResult(status: process.terminationStatus, output: output)
    }

    static func runChecked(_ executable: String, _ arguments: [String], timeout: TimeInterval = 15, environment: [String: String]? = nil) throws -> CommandResult {
        let result = try run(executable, arguments, timeout: timeout, environment: environment)
        guard result.status == 0 else {
            throw ShellError.failed(result)
        }
        return result
    }

    static func runPrivilegedScript(_ script: String) throws {
        let encodedScript = Data(script.utf8).base64EncodedString()
        let command = "/bin/echo \(shellQuote(encodedScript)) | /usr/bin/base64 --decode | /bin/bash"
        let appleScript = """
        use scripting additions
        do shell script \(appleScriptLiteral(command)) with administrator privileges
        """
        let result = try runChecked("/usr/bin/osascript", ["-e", appleScript], timeout: 90)
        _ = result
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptLiteral(_ value: String) -> String {
        "\"" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }
}

final class LegacyProxyController: @unchecked Sendable {
    private(set) var configuration = ProxyConfiguration()
    private(set) var state: ProxyState = .stopped
    private(set) var lastHealth: HealthSnapshot?
    private(set) var lastError: String?
    private(set) var isDesiredRunning = false

    var onChange: (() -> Void)?
    var onLog: ((String) -> Void)?

    private let workQueue = DispatchQueue(label: "LegacyProxyApp.controller")
    private let logQueue = DispatchQueue(label: "LegacyProxyApp.log")
    private var healthTimer: DispatchSourceTimer?
    private var socatProcess: Process?
    private var expectedSocatExitPIDs = Set<Int32>()
    private var externalForwarderDetected = false
    private var suppressOwnedSocatStartUntil: Date?
    private var didApplyNetworkState = false
    private var consecutiveFailures = 0
    private var isRecovering = false

    func updateConfiguration(_ newConfiguration: ProxyConfiguration) {
        workQueue.async {
            guard !self.isDesiredRunning else {
                self.log("Stop the proxy before changing configuration.")
                return
            }
            self.configuration = newConfiguration
            self.publishChange()
        }
    }

    func start() {
        workQueue.async {
            guard !self.isDesiredRunning else { return }
            self.isDesiredRunning = true
            self.setState(.starting)
            self.lastError = nil
            self.prepareLogFile()
            self.log("Starting legacy proxy.")
            self.log("Log file: \(AppLog.fileURL.path)")

            do {
                switch self.configuration.forwarderMode {
                case .socat:
                    try self.startSocatMode()
                case .tun2socks:
                    try self.startTun2SocksMode()
                }
                self.startHealthTimer()
                self.runHealthCheck(allowRecovery: true)
            } catch {
                self.lastError = error.localizedDescription
                self.log("Start failed: \(error.localizedDescription)")
                self.stopHealthTimer()
                self.stopSocat()
                if self.configuration.forwarderMode == .tun2socks {
                    try? self.stopTun2Socks()
                }
                self.isDesiredRunning = false
                self.setState(.failed)
            }
        }
    }

    func stop() {
        workQueue.async {
            self.stopOnQueue()
        }
    }

    func stopBlocking(timeout: TimeInterval = 15) {
        let semaphore = DispatchSemaphore(value: 0)
        workQueue.async {
            self.stopOnQueue()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + timeout)
    }

    func checkNow() {
        workQueue.async {
            self.runHealthCheck(allowRecovery: true)
        }
    }

    func recoverNow() {
        workQueue.async {
            guard self.isDesiredRunning else { return }
            self.recover(reason: "Manual recovery requested.", allowPrivilegedRepair: true)
        }
    }

    private func startSocatMode() throws {
        try ensureSocatExists()
        let externalForwarderAlreadyRunning = hasExternalSocatForwarder()

        if externalForwarderAlreadyRunning {
            externalForwarderDetected = true
            log("Detected existing socat forwarder for \(configuration.localHost):\(configuration.localPort); adopting it without privileged setup, probes, or app-owned socat.")
            if !checkProxyConfiguration(configuration) {
                log("Global proxy state is not pointed at \(configuration.localHost):\(configuration.localPort); leaving current manual state unchanged.")
            }
            logLocalPortOwner()
        } else {
            try applyNetworkState()
            didApplyNetworkState = true
            if hasExternalSocatForwarder() {
                externalForwarderDetected = true
                log("Detected existing listener on \(configuration.localHost):\(configuration.localPort); monitoring it instead of starting an app-owned socat.")
                logLocalPortOwner()
            } else {
                externalForwarderDetected = false
                try startSocat()
            }
        }
    }

    private func startTun2SocksMode() throws {
        try ensureTun2SocksExists()
        externalForwarderDetected = false
        stopSocat()
        try startTun2Socks()
        didApplyNetworkState = true
    }

    private func ensureSocatExists() throws {
        if FileManager.default.isExecutableFile(atPath: configuration.socatPath) {
            return
        }

        let fallbackPaths = ["/opt/homebrew/bin/socat", "/usr/local/bin/socat", "/usr/bin/socat"]
        if let path = fallbackPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            configuration.socatPath = path
            return
        }

        throw Shell.ShellError.launchFailed("socat was not found. Install it with Homebrew or set the socat path in Settings.")
    }

    private func ensureTun2SocksExists() throws {
        if FileManager.default.isExecutableFile(atPath: configuration.tun2socksPath) {
            return
        }

        let fallbackPaths = ["/opt/homebrew/bin/tun2socks", "/usr/local/bin/tun2socks", "/usr/bin/tun2socks"]
        if let path = fallbackPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            configuration.tun2socksPath = path
            return
        }

        throw Shell.ShellError.launchFailed("tun2socks was not found. Install it with Homebrew or set the tun2socks path in Settings.")
    }

    private func applyNetworkState() throws {
        let config = configuration
        do {
            if try PrivilegedNetworkHelper.run(action: "apply", arguments: [config.serviceName, config.localHost, "\(config.localPort)"]) {
                log("Applied network state through Hotterspot helper; lo0 restored to 127.0.0.1/8.")
                return
            }
        } catch {
            log("Hotterspot helper failed; falling back to administrator prompt: \(error.localizedDescription)")
        }

        let script = """
        /usr/sbin/networksetup -createnetworkservice \(shQuote(config.serviceName)) lo0 >/dev/null 2>&1 || true
        /usr/sbin/networksetup -setnetworkserviceenabled \(shQuote(config.serviceName)) on
        /usr/sbin/networksetup -setmanual \(shQuote(config.serviceName)) 127.0.0.1 255.0.0.0
        /sbin/ifconfig lo0 inet 127.0.0.1 netmask 255.0.0.0 up || /sbin/ifconfig lo0 127.0.0.1 255.0.0.0
        /usr/sbin/scutil <<'SCUTIL_EOF'
        d.init
        d.add HTTPEnable # 1
        d.add HTTPProxy \(config.localHost)
        d.add HTTPPort # \(config.localPort)
        d.add HTTPSEnable # 1
        d.add HTTPSProxy \(config.localHost)
        d.add HTTPSPort # \(config.localPort)
        set State:/Network/Global/Proxies
        quit
        SCUTIL_EOF
        """
        try Shell.runPrivilegedScript(script)
        log("Applied AdHoc service, restored lo0 to 127.0.0.1/8, and applied global HTTP/HTTPS proxy state.")
    }

    private func clearNetworkState() throws {
        let config = configuration
        do {
            if try PrivilegedNetworkHelper.run(action: "clear", arguments: [config.serviceName]) {
                log("Cleared network state through Hotterspot helper; lo0 restored to 127.0.0.1/8.")
                return
            }
        } catch {
            log("Hotterspot helper failed; falling back to administrator prompt: \(error.localizedDescription)")
        }

        let script = """
        /usr/sbin/scutil <<'SCUTIL_EOF' >/dev/null 2>&1 || true
        remove State:/Network/Global/Proxies
        quit
        SCUTIL_EOF
        /usr/sbin/networksetup -setmanual \(shQuote(config.serviceName)) 127.0.0.1 255.0.0.0 || true
        /sbin/ifconfig lo0 inet 127.0.0.1 netmask 255.0.0.0 up || /sbin/ifconfig lo0 127.0.0.1 255.0.0.0 || true
        /usr/sbin/networksetup -setnetworkserviceenabled \(shQuote(config.serviceName)) off || true
        """
        try Shell.runPrivilegedScript(script)
    }

    private func startSocat() throws {
        stopSocat()

        let config = configuration
        let process = Process()
        process.executableURL = URL(fileURLWithPath: config.socatPath)
        process.arguments = [
            "TCP-LISTEN:\(config.localPort),bind=\(config.localHost),reuseaddr,fork",
            "TCP:\(config.remoteHost):\(config.remotePort)"
        ]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.terminationHandler = { [weak self] terminated in
            guard let controller = self else { return }
            let pid = terminated.processIdentifier
            let status = terminated.terminationStatus
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            controller.workQueue.async {
                if !output.isEmpty {
                    controller.log("socat output (pid \(pid)): \(output)")
                }
                if output.localizedCaseInsensitiveContains("Address already in use") {
                    controller.externalForwarderDetected = true
                    controller.suppressOwnedSocatStartUntil = Date().addingTimeInterval(60)
                    controller.log("Local port is already owned; suppressing app-owned socat starts for 60 seconds and monitoring the existing listener.")
                    controller.logLocalPortOwner()
                }

                if controller.expectedSocatExitPIDs.remove(pid) != nil {
                    controller.log("socat exited during controlled restart/stop (pid \(pid), status \(status)).")
                    return
                }

                guard controller.socatProcess === terminated else { return }
                controller.log("socat exited with status \(status).")
                controller.logLocalPortOwner()
                controller.socatProcess = nil
                if controller.isDesiredRunning {
                    controller.runHealthCheck(allowRecovery: true)
                }
            }
        }

        try process.run()
        socatProcess = process
        externalForwarderDetected = false
        log("socat forwarding \(config.localHost):\(config.localPort) -> \(config.remoteHost):\(config.remotePort) (pid \(process.processIdentifier)).")
    }

    private func stopSocat() {
        guard let process = socatProcess else { return }
        expectedSocatExitPIDs.insert(process.processIdentifier)
        process.terminate()
        Thread.sleep(forTimeInterval: 0.25)
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        socatProcess = nil
    }

    private func startTun2Socks() throws {
        let config = configuration
        let arguments = [
            config.serviceName,
            config.tun2socksPath,
            config.socksHost,
            "\(config.socksPort)",
            config.upstreamInterface,
            config.upstreamAddress,
            config.upstreamNetmask,
            config.tunDevice,
            config.tunAddress,
            config.tunNetmask,
            config.dnsServers
        ]

        guard try PrivilegedNetworkHelper.run(action: "start-tun2socks", arguments: arguments, timeout: 45) else {
            throw Shell.ShellError.launchFailed("Hotterspot helper is not installed. Reinstall Hotterspot with the installer package.")
        }

        log("tun2socks forwarding normal routes through socks5://\(config.socksHost):\(config.socksPort) on \(config.tunDevice).")
        log("tun2socks log file: \(PrivilegedNetworkHelper.tun2socksLogURL.path)")
    }

    private func stopTun2Socks() throws {
        let config = configuration
        guard try PrivilegedNetworkHelper.run(action: "stop-tun2socks", arguments: [config.serviceName], timeout: 30) else {
            throw Shell.ShellError.launchFailed("Hotterspot helper is not installed. Reinstall Hotterspot with the installer package.")
        }
        log("tun2socks stopped and route/DNS state cleared.")
    }

    private func stopOnQueue() {
        guard isDesiredRunning || state != .stopped else { return }
        setState(.stopping)
        log("Stopping legacy proxy.")
        isDesiredRunning = false
        stopHealthTimer()

        do {
            switch configuration.forwarderMode {
            case .socat:
                stopSocat()
                if didApplyNetworkState {
                    try clearNetworkState()
                    didApplyNetworkState = false
                } else {
                    log("Leaving network proxy state in place because this app did not apply it.")
                }
            case .tun2socks:
                try stopTun2Socks()
                didApplyNetworkState = false
            }
            lastError = nil
            setState(.stopped)
            log("Legacy proxy stopped.")
        } catch {
            lastError = error.localizedDescription
            setState(.failed)
            log("Stop cleanup failed: \(error.localizedDescription)")
        }
    }

    private func startHealthTimer() {
        stopHealthTimer()

        let timer = DispatchSource.makeTimerSource(queue: workQueue)
        timer.schedule(deadline: .now() + configuration.healthInterval, repeating: configuration.healthInterval)
        timer.setEventHandler { [weak self] in
            self?.runHealthCheck(allowRecovery: true)
        }
        timer.resume()
        healthTimer = timer
    }

    private func stopHealthTimer() {
        healthTimer?.cancel()
        healthTimer = nil
    }

    private func runHealthCheck(allowRecovery: Bool) {
        guard isDesiredRunning else { return }

        let snapshot = collectHealth()
        lastHealth = snapshot

        if snapshot.isHealthy {
            consecutiveFailures = 0
            lastError = nil
            setState(.healthy)
        } else {
            consecutiveFailures += 1
            lastError = snapshot.details
            setState(.degraded)
            log("Health check failed (\(consecutiveFailures)/\(configuration.failureThreshold)): \(snapshot.details)")

            if allowRecovery && consecutiveFailures >= configuration.failureThreshold {
                recover(reason: snapshot.details, allowPrivilegedRepair: false)
            }
        }

        publishChange()
    }

    private func collectHealth() -> HealthSnapshot {
        let config = configuration

        if config.forwarderMode == .tun2socks {
            return collectTun2SocksHealth(config)
        }

        let socatRunning = socatProcess?.isRunning == true
        let proxyConfigured = checkProxyConfiguration(config)

        if externalForwarderDetected {
            let externalProcessDetected = hasExternalSocatForwarder()
            let details = externalProcessDetected
                ? "External socat forwarder detected; manual setup left unchanged."
                : "External socat forwarder disappeared; app-owned failover is needed."

            return HealthSnapshot(
                checkedAt: Date(),
                mode: .socat,
                socatRunning: false,
                tun2socksRunning: false,
                externalForwarderDetected: externalProcessDetected,
                localPortReachable: externalProcessDetected,
                remotePortReachable: false,
                proxyConfigured: proxyConfigured,
                proxyFetchSucceeded: false,
                details: details
            )
        }

        var failures: [String] = []
        if !socatRunning {
            failures.append("app-owned socat listener is not running")
        }
        if !proxyConfigured {
            failures.append("global HTTP/HTTPS proxy is not pointed at \(config.localHost):\(config.localPort)")
        }

        let details: String
        if failures.isEmpty {
            details = "App-owned socat listener is running; no synthetic traffic probes are active."
        } else if socatRunning {
            details = "App-owned socat listener is running; \(failures.joined(separator: "; "))"
        } else {
            details = failures.joined(separator: "; ")
        }

        return HealthSnapshot(
            checkedAt: Date(),
            mode: .socat,
            socatRunning: socatRunning,
            tun2socksRunning: false,
            externalForwarderDetected: false,
            localPortReachable: socatRunning,
            remotePortReachable: false,
            proxyConfigured: proxyConfigured,
            proxyFetchSucceeded: false,
            details: details
        )
    }

    private func collectTun2SocksHealth(_ config: ProxyConfiguration) -> HealthSnapshot {
        let running = isTun2SocksRunning()
        let httpProbeSucceeded = running ? checkTun2SocksFetch(config) : false

        var failures: [String] = []
        if !running {
            failures.append("tun2socks process is not running")
        }
        if running && !httpProbeSucceeded {
            failures.append("HTTP health probe failed for \(config.proxySmokeURL)")
        }

        let details: String
        if failures.isEmpty {
            details = "tun2socks is running; HTTP health probe succeeded for \(config.proxySmokeURL)."
        } else {
            details = failures.joined(separator: "; ")
        }

        return HealthSnapshot(
            checkedAt: Date(),
            mode: .tun2socks,
            socatRunning: false,
            tun2socksRunning: running,
            externalForwarderDetected: false,
            localPortReachable: running,
            remotePortReachable: false,
            proxyConfigured: false,
            proxyFetchSucceeded: httpProbeSucceeded,
            details: details
        )
    }

    private func recover(reason: String, allowPrivilegedRepair: Bool) {
        guard !isRecovering else { return }
        isRecovering = true
        setState(.recovering)
        log("Recovering legacy proxy: \(reason)")

        defer {
            isRecovering = false
            consecutiveFailures = 0
            runHealthCheck(allowRecovery: false)
        }

        let snapshot = collectHealth()

        do {
            if configuration.forwarderMode == .tun2socks {
                if !snapshot.tun2socksRunning || !snapshot.proxyFetchSucceeded || allowPrivilegedRepair {
                    try startTun2Socks()
                    log("tun2socks recovery completed.")
                } else {
                    log("No tun2socks recovery needed.")
                }
                return
            }

            if externalForwarderDetected {
                if snapshot.externalForwarderDetected {
                    log("External forwarder mode is active; automatic recovery will not probe, kill, or replace the manual socat setup.")
                    return
                }

                log("External forwarder disappeared; starting app-owned socat failover without privileged network changes.")
                externalForwarderDetected = false
                try startSocat()
                log("App-owned socat failover started.")
                return
            }

            if !snapshot.proxyConfigured {
                guard allowPrivilegedRepair else {
                    log("Global proxy state needs admin repair. Automatic recovery will not prompt; use Recover Now from the menu.")
                    return
                }
                try applyNetworkState()
                didApplyNetworkState = true
            }

            if !snapshot.remotePortReachable {
                log("Skipping direct remote reachability gate; starting local listener so traffic can flow when the phone path is available.")
            }

            if let suppressedUntil = suppressOwnedSocatStartUntil, Date() < suppressedUntil {
                log("Skipping app-owned socat start while an existing local listener is being monitored.")
                return
            }

            if !snapshot.socatRunning || !snapshot.localPortReachable || !snapshot.proxyFetchSucceeded || allowPrivilegedRepair {
                try startSocat()
                log("Recovery completed.")
            } else {
                log("No local process recovery needed.")
            }
        } catch {
            lastError = error.localizedDescription
            log("Recovery failed: \(error.localizedDescription)")
            setState(.failed)
        }
    }

    private func checkPort(host: String, port: Int) -> Bool {
        let result = try? Shell.run("/usr/bin/nc", ["-G", "2", "-z", host, "\(port)"], timeout: 3)
        return result?.status == 0
    }

    private func hasExternalSocatForwarder() -> Bool {
        let config = configuration
        guard let result = try? Shell.run("/bin/ps", ["-axo", "pid=,ppid=,user=,command="], timeout: 5), result.status == 0 else {
            return false
        }

        let listenNeedle = "TCP-LISTEN:\(config.localPort),bind=\(config.localHost)"
        let targetNeedle = "TCP:\(config.remoteHost):\(config.remotePort)"
        return result.output
            .split(separator: "\n")
            .contains { line in
                line.contains("socat")
                    && line.contains(listenNeedle)
                    && line.contains(targetNeedle)
                    && !line.contains("LegacyProxyApp")
            }
    }

    private func logLocalPortOwner() {
        let config = configuration
        let result = try? Shell.run(
            "/usr/sbin/lsof",
            ["-nP", "-iTCP:\(config.localPort)", "-sTCP:LISTEN"],
            timeout: 5
        )
        if let result, result.status == 0, !result.output.isEmpty {
            log("Listener on local port \(config.localPort):\n\(result.output)")
        } else {
            log("No listener found on local port \(config.localPort).")
        }
    }

    private func checkProxyConfiguration(_ config: ProxyConfiguration) -> Bool {
        guard let result = try? Shell.run("/usr/sbin/scutil", ["--proxy"], timeout: 5), result.status == 0 else {
            return false
        }

        let output = result.output
        return output.contains("HTTPEnable : 1")
            && output.contains("HTTPProxy : \(config.localHost)")
            && output.contains("HTTPPort : \(config.localPort)")
            && output.contains("HTTPSEnable : 1")
            && output.contains("HTTPSProxy : \(config.localHost)")
            && output.contains("HTTPSPort : \(config.localPort)")
    }

    private func checkProxyFetch(_ config: ProxyConfiguration) -> Bool {
        let env = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": NSHomeDirectory()
        ]
        let result = try? Shell.run(
            "/usr/bin/curl",
            [
                "--silent",
                "--show-error",
                "--head",
                "--max-time", "8",
                "--proxy", "http://\(config.localHost):\(config.localPort)",
                config.proxySmokeURL
            ],
            timeout: 10,
            environment: env
        )
        return result?.status == 0
    }

    private func isTun2SocksRunning() -> Bool {
        guard
            let pidString = try? String(contentsOf: PrivilegedNetworkHelper.tun2socksPIDURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
            !pidString.isEmpty
        else {
            return false
        }

        let result = try? Shell.run("/bin/ps", ["-p", pidString, "-o", "command="], timeout: 5)
        return result?.status == 0 && (result?.output.contains("tun2socks") == true)
    }

    private func checkTun2SocksFetch(_ config: ProxyConfiguration) -> Bool {
        let env = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": NSHomeDirectory()
        ]
        let result = try? Shell.run(
            "/usr/bin/curl",
            [
                "--silent",
                "--show-error",
                "--head",
                "--max-time", "8",
                "--noproxy", "*",
                config.proxySmokeURL
            ],
            timeout: 10,
            environment: env
        )
        return result?.status == 0
    }

    private func shQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func setState(_ newState: ProxyState) {
        state = newState
        publishChange()
    }

    private func log(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        DispatchQueue.main.async {
            self.onLog?(line)
        }
        logQueue.async {
            self.appendLineToLogFile(line)
        }
    }

    private func publishChange() {
        DispatchQueue.main.async {
            self.onChange?()
        }
    }

    private func prepareLogFile() {
        do {
            try FileManager.default.createDirectory(at: AppLog.directoryURL, withIntermediateDirectories: true)
            let header = "\n=== Hotterspot session \(Date()) ==="
            appendLineToLogFile(header)
        } catch {
            DispatchQueue.main.async {
                self.onLog?("Unable to create log directory \(AppLog.directoryURL.path): \(error.localizedDescription)")
            }
        }
    }

    private func appendLineToLogFile(_ line: String) {
        do {
            try FileManager.default.createDirectory(at: AppLog.directoryURL, withIntermediateDirectories: true)
            let data = Data((line + "\n").utf8)
            if FileManager.default.fileExists(atPath: AppLog.fileURL.path) {
                let handle = try FileHandle(forWritingTo: AppLog.fileURL)
                defer {
                    try? handle.close()
                }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: AppLog.fileURL, options: .atomic)
            }
        } catch {
            DispatchQueue.main.async {
                self.onLog?("Unable to write log file \(AppLog.fileURL.path): \(error.localizedDescription)")
            }
        }
    }
}

@MainActor
final class SettingsWindowController: NSWindowController {
    private let controller: LegacyProxyController
    private var modePopup: NSPopUpButton!
    private var serviceField: NSTextField!
    private var localHostField: NSTextField!
    private var localPortField: NSTextField!
    private var remoteHostField: NSTextField!
    private var remotePortField: NSTextField!
    private var socatPathField: NSTextField!
    private var tun2socksPathField: NSTextField!
    private var socksHostField: NSTextField!
    private var socksPortField: NSTextField!
    private var upstreamInterfaceField: NSTextField!
    private var upstreamAddressField: NSTextField!
    private var upstreamNetmaskField: NSTextField!
    private var tunDeviceField: NSTextField!
    private var tunAddressField: NSTextField!
    private var tunNetmaskField: NSTextField!
    private var dnsServersField: NSTextField!
    private var healthURLField: NSTextField!
    private var intervalField: NSTextField!

    init(controller: LegacyProxyController) {
        self.controller = controller
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Hotterspot Settings"
        super.init(window: window)
        buildContent()
    }

    required init?(coder: NSCoder) {
        nil
    }

    private func buildContent() {
        guard let window else { return }

        let config = controller.configuration
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        modePopup = NSPopUpButton()
        ForwarderMode.allCases.forEach { modePopup.addItem(withTitle: $0.displayName) }
        modePopup.selectItem(withTitle: config.forwarderMode.displayName)
        serviceField = field(config.serviceName)
        localHostField = field(config.localHost)
        localPortField = field("\(config.localPort)")
        remoteHostField = field(config.remoteHost)
        remotePortField = field("\(config.remotePort)")
        socatPathField = field(config.socatPath)
        tun2socksPathField = field(config.tun2socksPath)
        socksHostField = field(config.socksHost)
        socksPortField = field("\(config.socksPort)")
        upstreamInterfaceField = field(config.upstreamInterface)
        upstreamAddressField = field(config.upstreamAddress)
        upstreamNetmaskField = field(config.upstreamNetmask)
        tunDeviceField = field(config.tunDevice)
        tunAddressField = field(config.tunAddress)
        tunNetmaskField = field(config.tunNetmask)
        dnsServersField = field(config.dnsServers)
        healthURLField = field(config.proxySmokeURL)
        intervalField = field("\(Int(config.healthInterval))")

        stack.addArrangedSubview(row("Mode", modePopup))
        stack.addArrangedSubview(row("Network service", serviceField))
        stack.addArrangedSubview(row("Local proxy host", localHostField))
        stack.addArrangedSubview(row("Local proxy port", localPortField))
        stack.addArrangedSubview(row("Remote proxy host", remoteHostField))
        stack.addArrangedSubview(row("Remote proxy port", remotePortField))
        stack.addArrangedSubview(row("socat path", socatPathField))
        stack.addArrangedSubview(row("tun2socks path", tun2socksPathField))
        stack.addArrangedSubview(row("SOCKS host", socksHostField))
        stack.addArrangedSubview(row("SOCKS port", socksPortField))
        stack.addArrangedSubview(row("Upstream interface", upstreamInterfaceField))
        stack.addArrangedSubview(row("Upstream address", upstreamAddressField))
        stack.addArrangedSubview(row("Upstream netmask", upstreamNetmaskField))
        stack.addArrangedSubview(row("TUN device", tunDeviceField))
        stack.addArrangedSubview(row("TUN address", tunAddressField))
        stack.addArrangedSubview(row("TUN netmask", tunNetmaskField))
        stack.addArrangedSubview(row("DNS servers", dnsServersField))
        stack.addArrangedSubview(row("Health URL", healthURLField))
        stack.addArrangedSubview(row("Health interval", intervalField))

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8
        buttons.addArrangedSubview(NSView())

        let saveButton = NSButton(title: "Save", target: self, action: #selector(save))
        saveButton.bezelStyle = .rounded
        buttons.addArrangedSubview(saveButton)
        stack.addArrangedSubview(buttons)

        window.contentView = NSView()
        window.contentView?.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: window.contentView!.bottomAnchor, constant: -20)
        ])
    }

    private func row(_ title: String, _ input: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 150).isActive = true
        label.alignment = .right

        let stack = NSStackView(views: [label, input])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        input.widthAnchor.constraint(equalToConstant: 420).isActive = true
        return stack
    }

    private func field(_ value: String) -> NSTextField {
        let field = NSTextField(string: value)
        field.lineBreakMode = .byTruncatingMiddle
        return field
    }

    @objc private func save() {
        var config = controller.configuration
        if let selectedMode = ForwarderMode.allCases.first(where: { $0.displayName == modePopup.titleOfSelectedItem }) {
            config.forwarderMode = selectedMode
        }
        config.serviceName = serviceField.stringValue
        config.localHost = localHostField.stringValue
        config.localPort = Int(localPortField.stringValue) ?? config.localPort
        config.remoteHost = remoteHostField.stringValue
        config.remotePort = Int(remotePortField.stringValue) ?? config.remotePort
        config.socatPath = socatPathField.stringValue
        config.tun2socksPath = tun2socksPathField.stringValue
        config.socksHost = socksHostField.stringValue
        config.socksPort = Int(socksPortField.stringValue) ?? config.socksPort
        config.upstreamInterface = upstreamInterfaceField.stringValue
        config.upstreamAddress = upstreamAddressField.stringValue
        config.upstreamNetmask = upstreamNetmaskField.stringValue
        config.tunDevice = tunDeviceField.stringValue
        config.tunAddress = tunAddressField.stringValue
        config.tunNetmask = tunNetmaskField.stringValue
        config.dnsServers = dnsServersField.stringValue
        config.proxySmokeURL = healthURLField.stringValue
        config.healthInterval = TimeInterval(Int(intervalField.stringValue) ?? Int(config.healthInterval))
        controller.updateConfiguration(config)
        close()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = LegacyProxyController()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var statusMenuItem: NSMenuItem!
    private var healthMenuItem: NSMenuItem!
    private var startStopMenuItem: NSMenuItem!
    private var recoverMenuItem: NSMenuItem!
    private var logWindow: NSWindow!
    private var logTextView: NSTextView!
    private var settingsWindowController: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMenu()
        configureLogWindow()

        controller.onChange = { [weak self] in self?.refreshMenu() }
        controller.onLog = { [weak self] line in self?.appendLog(line) }
        refreshMenu()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        controller.stopBlocking()
        return .terminateNow
    }

    private func configureMenu() {
        statusItem.length = NSStatusItem.squareLength
        updateStatusIcon(for: controller.state)
        statusMenuItem = NSMenuItem(title: "Status: Stopped", action: nil, keyEquivalent: "")
        healthMenuItem = NSMenuItem(title: "No health check yet", action: nil, keyEquivalent: "")
        startStopMenuItem = NSMenuItem(title: "Start", action: #selector(toggleProxy), keyEquivalent: "s")
        recoverMenuItem = NSMenuItem(title: "Recover Now", action: #selector(recoverNow), keyEquivalent: "r")

        startStopMenuItem.target = self
        recoverMenuItem.target = self

        let checkItem = NSMenuItem(title: "Check Now", action: #selector(checkNow), keyEquivalent: "k")
        checkItem.target = self
        let logsItem = NSMenuItem(title: "Show Logs", action: #selector(showLogs), keyEquivalent: "l")
        logsItem.target = self
        let copyLogPathItem = NSMenuItem(title: "Copy Log Path", action: #selector(copyLogPath), keyEquivalent: "")
        copyLogPathItem.target = self
        let settingsItem = NSMenuItem(title: "Settings", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self

        menu.addItem(statusMenuItem)
        menu.addItem(healthMenuItem)
        menu.addItem(.separator())
        menu.addItem(startStopMenuItem)
        menu.addItem(recoverMenuItem)
        menu.addItem(checkItem)
        menu.addItem(.separator())
        menu.addItem(logsItem)
        menu.addItem(copyLogPathItem)
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    private func configureLogWindow() {
        logWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 420),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        logWindow.title = "Hotterspot Logs"

        let scrollView = NSScrollView(frame: logWindow.contentView?.bounds ?? .zero)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true

        logTextView = NSTextView()
        logTextView.isEditable = false
        logTextView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        scrollView.documentView = logTextView

        logWindow.contentView = NSView()
        logWindow.contentView?.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: logWindow.contentView!.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: logWindow.contentView!.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: logWindow.contentView!.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: logWindow.contentView!.bottomAnchor)
        ])
    }

    private func refreshMenu() {
        let state = controller.state
        updateStatusIcon(for: state)
        statusMenuItem.title = "Status: \(state.rawValue)"
        startStopMenuItem.title = controller.isDesiredRunning ? "Stop" : "Start"
        recoverMenuItem.isEnabled = controller.isDesiredRunning

        if let health = controller.lastHealth {
            let formatter = DateFormatter()
            formatter.timeStyle = .medium
            formatter.dateStyle = .none
            let ownership: String
            if health.mode == .tun2socks {
                ownership = "tun2socks"
            } else {
                ownership = health.externalForwarderDetected ? "External forwarder" : "App forwarder"
            }
            healthMenuItem.title = "\(formatter.string(from: health.checkedAt)): \(ownership): \(health.details)"
        } else if let error = controller.lastError {
            healthMenuItem.title = error
        } else {
            healthMenuItem.title = "No health check yet"
        }
    }

    private func updateStatusIcon(for state: ProxyState) {
        guard let button = statusItem.button else { return }
        button.title = ""
        button.image = statusImage(for: state)
        button.imagePosition = .imageOnly
        button.toolTip = statusAccessibilityLabel(for: state)
        button.setAccessibilityLabel(statusAccessibilityLabel(for: state))
    }

    private func statusImage(for state: ProxyState) -> NSImage? {
        let symbolName: String
        switch state {
        case .stopped:
            symbolName = "circle"
        case .starting:
            symbolName = "arrow.clockwise.circle"
        case .healthy:
            symbolName = "checkmark.circle.fill"
        case .degraded:
            symbolName = "exclamationmark.triangle.fill"
        case .recovering:
            symbolName = "wrench.and.screwdriver.fill"
        case .stopping:
            symbolName = "stop.circle"
        case .failed:
            symbolName = "xmark.octagon.fill"
        }

        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: statusAccessibilityLabel(for: state))
        image?.isTemplate = true
        return image
    }

    private func statusAccessibilityLabel(for state: ProxyState) -> String {
        "Hotterspot \(state.rawValue)"
    }

    private func appendLog(_ line: String) {
        let existing = logTextView.string
        logTextView.string = existing.isEmpty ? line : existing + "\n" + line
        logTextView.scrollToEndOfDocument(nil)
    }

    @objc private func toggleProxy() {
        controller.isDesiredRunning ? controller.stop() : controller.start()
    }

    @objc private func checkNow() {
        controller.checkNow()
    }

    @objc private func recoverNow() {
        controller.recoverNow()
    }

    @objc private func showLogs() {
        logWindow.center()
        logWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func copyLogPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AppLog.fileURL.path, forType: .string)
    }

    @objc private func showSettings() {
        settingsWindowController = SettingsWindowController(controller: controller)
        settingsWindowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
