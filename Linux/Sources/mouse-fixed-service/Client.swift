import FoundationEssentials
import MouseLinux
import Musl

/// A program in the user's session that is connected to the service.
final class Client {
    let file: Int32
    var isHelper = false
    var isCapturing = false
    private var buffer = Data()

    /// Returns nil for a user who isn't sitting at the computer.
    init?(accepting listener: Int32) {
        file = accept4(listener, nil, nil, SOCK_NONBLOCK | SOCK_CLOEXEC)
        guard file >= 0 else { return nil }
        guard Self.isAllowed(file) else {
            close(file)
            return nil
        }
    }

    deinit { close(file) }

    /// Settings can press keys, so a user in the background or a system account must not change them.
    private static func isAllowed(_ file: Int32) -> Bool {
        var peer = ucred()
        var size = socklen_t(MemoryLayout<ucred>.size)
        guard getsockopt(file, SOL_SOCKET, SO_PEERCRED, &peer, &size) == 0 else { return false }
        if peer.uid == 0 { return true }
        let state = try? String(contentsOfFile: "/run/systemd/users/\(peer.uid)", encoding: .utf8)
        return state?.split(separator: "\n").contains("STATE=active") ?? false
    }

    /// The requests that have arrived completely, or nil when the client is gone or talks nonsense.
    func read() -> [Request]? {
        var bytes = [UInt8](repeating: 0, count: 65536)
        let size = recv(file, &bytes, bytes.count, 0)
        guard size > 0 else { return size < 0 && (errno == EAGAIN || errno == EINTR) ? [] : nil }
        buffer.append(contentsOf: bytes.prefix(size))
        var requests: [Request] = []
        while let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            do {
                requests.append(try JSONDecoder().decode(Request.self, from: buffer[..<end]))
            } catch {
                var reply = Reply()
                reply.error = "\(error)"
                send(reply)
            }
            buffer = Data(buffer[(end + 1)...])
        }
        return buffer.count < 1_000_000 ? requests : nil
    }

    func send(_ reply: Reply) {
        guard var data = try? JSONEncoder().encode(reply) else { return }
        data.append(UInt8(ascii: "\n"))
        // A client that doesn't read its replies loses them. The mouse can't wait for it.
        _ = data.withUnsafeBytes { Musl.send(file, $0.baseAddress, $0.count, MSG_NOSIGNAL) }
    }
}
