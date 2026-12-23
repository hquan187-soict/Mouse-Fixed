import CInput
// Not all of Foundation, which would add 40 MB of tables for languages.
import FoundationEssentials
import MouseLinux
import Musl

func log(_ text: String) {
    fputs(text + "\n", stderr)
}

func now() -> Double {
    var time = timespec()
    clock_gettime(CLOCK_MONOTONIC, &time)
    return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
}

/// Tells systemd that the loop is alive. If it hangs, systemd ends the program and the real mouse works again.
func notify(_ state: String) {
    guard let path = ProcessInfo.processInfo.environment["NOTIFY_SOCKET"] else { return }
    let file = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0)
    defer { close(file) }
    _ = withAddress(path.hasPrefix("@") ? "\0" + path.dropFirst() : path) { address, size in
        sendto(file, state, state.utf8.count, 0, address, size)
    }
}

func withAddress<Result>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result) -> Result {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8.prefix(MemoryLayout.size(ofValue: address.sun_path) - 1))
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    let size = socklen_t(MemoryLayout<sa_family_t>.size + bytes.count + (bytes.first == 0 ? 0 : 1))
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, size) }
    }
}

final class Service {
    // shortcut: all users share these settings, keep one file per user if a shared computer needs it.
    private let settingsPath: String
    private let folder = "/dev/input"
    private let mouseOut: VirtualDevice
    private let padOut: VirtualDevice
    private let keyboardOut: VirtualDevice
    private let listener: Int32
    private let folderWatch: Int32

    private var translator: Translator
    private var mice: [String: Mouse] = [:]
    /// Devices that were looked at and are not mice.
    private var others: Set<String> = []
    private var clients: [Client] = []
    private var nextScan = 0.0
    private var nextSign = 0.0
    /// The process number of the desktop, when the service had to look for it.
    private var shell: String?

    init(socketPath: String, settingsPath: String) throws {
        self.settingsPath = settingsPath
        translator = Translator(settings: Self.load(settingsPath), desktop: Desktop(name: "", session: ""))
        mouseOut = try .mouse()
        padOut = try .pad()
        keyboardOut = try .keyboard()

        unlink(socketPath)
        let listener = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0)
        self.listener = listener
        guard withAddress(socketPath, { bind(listener, $0, $1) }) == 0, listen(listener, 8) == 0,
            // Everyone may knock. `Client` decides who gets in.
            chmod(socketPath, 0o666) == 0
        else { throw Failure("Can't listen on \(socketPath)") }

        folderWatch = inotify_init1(IN_NONBLOCK | IN_CLOEXEC)
        guard inotify_add_watch(folderWatch, folder, UInt32(IN_CREATE | IN_DELETE | IN_ATTRIB)) >= 0 else {
            throw Failure("Can't watch \(folder)")
        }
    }

    private static func load(_ path: String) -> Settings {
        guard let data = FileManager.default.contents(atPath: path) else { return Settings() }
        do {
            return try JSONDecoder().decode(Settings.self, from: data)
        } catch {
            log("The settings can't be read and are not used: \(error)")
            return Settings()
        }
    }

    func run() throws {
        // The desktop needs a moment to find the new devices before the real mouse hides behind them.
        sleep(1)
        notify("READY=1")
        log("Ready")
        while true {
            let time = now()
            if time >= nextSign {
                notify("WATCHDOG=1")
                nextSign = time + 2
                findDesktop()
            }
            if time >= nextScan {
                nextScan = .infinity
                scan()
            }
            try send(translator.advance(to: now()))
            try wait(until: min(nextSign, nextScan, translator.deadline ?? .infinity))
        }
    }

    private func wait(until deadline: Double) throws {
        let mice = mice, clients = clients
        let paths = Array(mice.keys)
        var files = ([listener, folderWatch] + paths.map { mice[$0]!.file } + clients.map(\.file)).map {
            pollfd(fd: $0, events: Int16(POLLIN), revents: 0)
        }
        let seconds = max(deadline - now(), 0)
        var timeout = timespec(tv_sec: Int(seconds), tv_nsec: Int(seconds.truncatingRemainder(dividingBy: 1) * 1e9))
        guard ppoll(&files, nfds_t(files.count), &timeout, nil) > 0 else { return }

        for (path, file) in zip(paths, files.dropFirst(2)) where file.revents != 0 {
            try read(path)
        }
        if files[1].revents != 0 {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while Musl.read(folderWatch, &buffer, buffer.count) > 0 {}
            nextScan = 0
        }
        for (client, file) in zip(clients, files.dropFirst(2 + paths.count)) where file.revents != 0 {
            guard let requests = client.read() else {
                remove(client)
                continue
            }
            for request in requests {
                try handle(request, from: client)
            }
        }
        if files[0].revents != 0, let client = Client(accepting: listener) {
            self.clients.append(client)
        }
    }

    // MARK: Mice

    private func scan() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        let paths = Set(names.filter { $0.hasPrefix("event") }.map { "\(folder)/\($0)" })
        others.formIntersection(paths)
        guard translator.settings.isEnabled else { return }
        for path in paths.subtracting(others).subtracting(mice.keys).sorted() {
            switch Mouse.take(path) {
            case .taken(let mouse):
                log("Using \(mouse.name)")
                mice[path] = mouse
            case .busy:
                nextScan = now() + 0.5
            case .notForUs:
                others.insert(path)
            }
        }
    }

    private func read(_ path: String) throws {
        guard let mouse = mice[path] else { return }
        let number = Int(mouse.file)
        guard let reports = mouse.read() else {
            return try release(path)
        }
        for report in reports {
            switch report {
            case .events(let events): try send(translator.handle(events, from: number, at: now()))
            case .buttons(let down): try send(translator.resync(down, of: number, at: now()))
            }
        }
    }

    private func release(_ path: String) throws {
        guard let mouse = mice.removeValue(forKey: path) else { return }
        log("Not using \(mouse.name) any more")
        try send(translator.remove(Int(mouse.file), at: now()))
    }

    private func send(_ output: [Output]) throws {
        for item in output {
            switch item {
            case .mouse(let frame): try mouseOut.send(frame)
            case .pad(let frame): try padOut.send(frame)
            case .keyboard(let frame): try keyboardOut.send(frame)
            case .openApp(let app):
                var reply = Reply()
                reply.open = app
                clients.last(where: \.isHelper)?.send(reply)
            case .captured(let button):
                var reply = Reply()
                reply.button = button
                for client in clients where client.isCapturing {
                    client.isCapturing = false
                    client.send(reply)
                }
            }
        }
    }

    // MARK: Clients

    private func handle(_ request: Request, from client: Client) throws {
        if let desktop = request.desktop {
            client.isHelper = true
            translator.desktop = desktop
            log("Desktop: \(desktop.name) \(desktop.session), from the helper")
        }
        if let settings = request.settings {
            translator.settings = settings
            if !settings.isEnabled {
                try mice.keys.forEach(release)
            }
            nextScan = 0
            do {
                try JSONEncoder().encode(settings).write(to: URL(fileURLWithPath: settingsPath), options: .atomic)
            } catch {
                log("Can't save the settings: \(error)")
                var reply = Reply()
                reply.error = "\(error)"
                client.send(reply)
            }
        }
        if let capture = request.capture {
            client.isCapturing = capture
            translator.isCapturing = clients.contains(where: \.isCapturing)
        }
        if request.get == true {
            var reply = Reply()
            reply.settings = translator.settings
            reply.defaults = Settings()
            reply.mice = mice.values.map(\.name).sorted()
            client.send(reply)
        }
    }

    /// The helper knows the desktop best, but right after the installation it doesn't run yet.
    private func findDesktop() {
        guard !clients.contains(where: \.isHelper) else { return }
        let files = FileManager.default
        func text(_ path: String) -> String? {
            // Not `contentsOfFile`, which finds nothing in /proc, where every file claims to be empty.
            guard let file = fopen(path, "r") else { return nil }
            defer { fclose(file) }
            var bytes = [UInt8](repeating: 0, count: 4096)
            let size = fread(&bytes, 1, bytes.count, file)
            return String(decoding: bytes.prefix(size), as: UTF8.self)
        }
        func name(of process: String) -> String? {
            text("/proc/\(process)/comm").flatMap { Desktop.name(ofProcess: String($0.prefix { $0 != "\n" })) }
        }
        let folder = "/run/systemd/sessions"
        let session = ((try? files.contentsOfDirectory(atPath: folder)) ?? [])
            .lazy.compactMap { text("\(folder)/\($0)").flatMap(Desktop.session) }.first
        if session == nil || shell.flatMap(name) == nil {
            shell = session.flatMap { session in
                ((try? files.contentsOfDirectory(atPath: "/proc")) ?? []).first { process in
                    guard UInt32(process) != nil, name(of: process) != nil else { return false }
                    var info = stat()
                    // The login screen can run the same program as another user.
                    return stat("/proc/\(process)", &info) == 0 && String(info.st_uid) == session.user
                }
            }
        }
        let desktop = Desktop(name: shell.flatMap(name) ?? "", session: session?.type ?? "")
        guard desktop != translator.desktop else { return }
        translator.desktop = desktop
        log("Desktop: \(desktop.name) \(desktop.session)")
    }

    private func remove(_ client: Client) {
        clients.removeAll { $0 === client }
        translator.isCapturing = clients.contains(where: \.isCapturing)
        if client.isHelper, !clients.contains(where: \.isHelper) {
            findDesktop()
        }
    }
}

do {
    let environment = ProcessInfo.processInfo.environment
    let service = try Service(
        socketPath: (environment["RUNTIME_DIRECTORY"] ?? "/run/mouse-fixed") + "/socket",
        settingsPath: (environment["STATE_DIRECTORY"] ?? "/var/lib/mouse-fixed") + "/settings.json")
    try service.run()
} catch {
    log("\(error)")
    exit(1)
}
