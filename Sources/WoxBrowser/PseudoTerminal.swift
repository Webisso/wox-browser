import Darwin
import Foundation

/// Sanal terminalde çalışan bir program.
final class PseudoTerminal {
    var onOutput: ([UInt8]) -> Void = { _ in }
    /// Çıkış kodu; bütün çıktı işlendikten sonra bir kez çağrılır.
    var onExit: (Int32) -> Void = { _ in }

    private let master: Int32
    let pid: pid_t
    private var reader: DispatchSourceRead?, watcher: DispatchSourceProcess?
    private var pending: [UInt8] = [], isWaiting = false, isClosed = false

    init(_ program: String, _ arguments: [String], environment: [String: String], columns: Int, rows: Int) throws {
        func fail(_ code: Int32) -> Error { NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        var m: Int32 = -1, s: Int32 = -1
        var size = winsize(ws_row: UInt16(rows), ws_col: UInt16(columns), ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&m, &s, nil, nil, &size) == 0 else { throw fail(errno) }
        defer { Darwin.close(s) }
        let name = String(cString: ttyname(s))
        _ = fcntl(m, F_SETFD, FD_CLOEXEC)
        _ = fcntl(m, F_SETFL, O_NONBLOCK)

        var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions); posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        posix_spawn_file_actions_addopen(&actions, 0, name, O_RDWR, 0)
        posix_spawn_file_actions_adddup2(&actions, 0, 1)
        posix_spawn_file_actions_adddup2(&actions, 0, 2)
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all); sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        // macOS yukarıdaki dosyayı oturum kurulmadan açar ve terminal programa bağlanmaz: boyut değişimi iletilmez,
        // tarayıcı çökerse program arkada kalır. Kabuk aynı ucu oturum kurulduktan sonra açar, sonra yerini programa bırakır.
        var argv: [UnsafeMutablePointer<CChar>?] = (["/bin/sh", "-c", "exec <>\"$0\" >&0 2>&0 && exec \"$@\"", name, program] + arguments).map { strdup($0) } + [nil]
        var env: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; env.forEach { free($0) } }
        var child: pid_t = 0
        let result = posix_spawn(&child, "/bin/sh", &actions, &attributes, &argv, &env)
        guard result == 0 else { Darwin.close(m); throw fail(result) }
        master = m
        pid = child
    }

    /// `onOutput` ve `onExit` verildikten sonra çağrılır.
    func start() {
        let r = DispatchSource.makeReadSource(fileDescriptor: master, queue: .main)
        r.setEventHandler { [weak self] in MainActor.assumeIsolated { _ = self?.readOnce() } }
        r.resume()
        reader = r
        let w = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        w.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.exited() } }
        w.resume()
        watcher = w
    }

    private func readOnce() -> Bool {
        guard !isClosed else { return false }
        var buffer = [UInt8](repeating: 0, count: 65536)
        let n = read(master, &buffer, buffer.count)
        if n > 0 { onOutput(Array(buffer[..<n])); return true }
        if n == 0 || (errno != EAGAIN && errno != EINTR) { reader?.cancel(); reader = nil }
        return false
    }

    private func exited() {
        var status: Int32 = 0
        waitpid(pid, &status, WNOHANG)
        watcher?.cancel(); watcher = nil
        while readOnce() {}
        close()
        onExit(status & 0x7F == 0 ? status >> 8 & 0xFF : 128 + (status & 0x7F))
    }

    func write(_ bytes: [UInt8]) {
        pending += bytes
        if !isWaiting { flush() }
    }

    private func flush() {
        isWaiting = false
        guard !isClosed else { return pending = [] }
        while !pending.isEmpty {
            let n = Darwin.write(master, pending, min(pending.count, 4096))
            if n > 0 { pending.removeFirst(n) } else {
                guard errno == EAGAIN || errno == EINTR else { return pending = [] }
                // Karşı taraf henüz okumadı.
                isWaiting = true
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(5)) { [weak self] in self?.flush() }
                return
            }
        }
    }

    func resize(columns: Int, rows: Int) {
        guard !isClosed else { return }
        var size = winsize(ws_row: UInt16(rows), ws_col: UInt16(columns), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &size)
    }

    private func close() {
        guard !isClosed else { return }
        isClosed = true
        // Dosya, kaynak bırakıldıktan sonra kapanmalı.
        let fd = master
        if let reader { reader.setCancelHandler { @Sendable in Darwin.close(fd) }; reader.cancel() } else { Darwin.close(fd) }
        reader = nil
    }

    /// Programı kapatır; `onExit` yine çağrılır.
    func hangUp() { if watcher != nil { kill(pid, SIGHUP) } }
}
