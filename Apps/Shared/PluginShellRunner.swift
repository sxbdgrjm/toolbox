import Darwin
import Foundation

struct PluginShellResult: Sendable {
    let status: Int32
    let output: String
    let timedOut: Bool
    let truncated: Bool
    let cancelled: Bool
}

private final class ShellState: @unchecked Sendable {
    let lock = NSLock()
    var collected = Data()
    var finished = false
    var timedOut = false
    var truncated = false
    var cancelled = false
    var eof = false
    var exitStatus: Int32?
}

/// 供 Task 取消使用：记录进程组并尽快终止它。
private final class ShellCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: pid_t?
    private var cancelled = false
    private weak var state: ShellState?

    func configure(state: ShellState) {
        lock.lock()
        self.state = state
        lock.unlock()
    }

    /// 返回是否在 attach 之前就已被取消。
    @discardableResult
    func attach(pid: pid_t) -> Bool {
        lock.lock()
        self.pid = pid
        let alreadyCancelled = cancelled
        lock.unlock()
        if alreadyCancelled {
            _ = kill(-pid, SIGTERM)
            scheduleKill(pid: pid)
        }
        return alreadyCancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let pid = self.pid
        let state = self.state
        lock.unlock()
        if let state {
            state.lock.lock()
            state.cancelled = true
            state.lock.unlock()
        }
        guard let pid else { return }
        _ = kill(-pid, SIGTERM)
        scheduleKill(pid: pid)
    }

    private func scheduleKill(pid: pid_t) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            let stillRunning: Bool
            if let state = self.state {
                state.lock.lock()
                stillRunning = !state.finished
                state.lock.unlock()
            } else {
                stillRunning = true
            }
            guard stillRunning else { return }
            _ = kill(-pid, SIGKILL)
        }
    }
}

/// 插件 shell 动作的执行器：posix_spawn + POSIX_SPAWN_SETPGROUP，
/// 在 exec 前建立独立进程组，避免 fork 后再 setpgid 的竞态。
enum PluginShellRunner {
    static let maxOutputBytes = 1_000_000

    /// 传给插件脚本的最小环境：只保留运行所需变量与插件自己的 TOOLBOX_*，
    /// 不把宿主环境里的 TOKEN / KEY / SECRET 等秘密带给插件。
    static func sanitizedEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        let allowedExact: Set<String> = [
            "PATH", "HOME", "LANG", "LC_ALL", "LC_CTYPE", "TMPDIR",
            "USER", "LOGNAME", "SHELL", "TERM",
        ]
        var result: [String: String] = [:]
        for (key, value) in environment {
            if allowedExact.contains(key) || key.hasPrefix("TOOLBOX_") {
                result[key] = value
            }
        }
        if result["PATH"]?.isEmpty ?? true {
            result["PATH"] = "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        }
        return result
    }

    static func execute(
        _ command: String,
        workingDirectory: URL,
        timeout: TimeInterval = 30
    ) async -> PluginShellResult {
        let cancellation = ShellCancellation()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(
                        returning: PluginShellResult(
                            status: -1,
                            output: "",
                            timedOut: false,
                            truncated: false,
                            cancelled: true
                        )
                    )
                    return
                }

                var fds: [Int32] = [-1, -1]
                guard pipe(&fds) == 0 else {
                    continuation.resume(
                        returning: PluginShellResult(
                            status: -1,
                            output: L10n.t("无法创建管道"),
                            timedOut: false,
                            truncated: false,
                            cancelled: false
                        )
                    )
                    return
                }

                var actions: posix_spawn_file_actions_t? = nil
                posix_spawn_file_actions_init(&actions)
                defer { posix_spawn_file_actions_destroy(&actions) }
                posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO)
                posix_spawn_file_actions_adddup2(&actions, fds[1], STDERR_FILENO)
                posix_spawn_file_actions_addclose(&actions, fds[0])
                posix_spawn_file_actions_addclose(&actions, fds[1])
                _ = workingDirectory.path.withCString {
                    posix_spawn_file_actions_addchdir_np(&actions, $0)
                }

                var attr: posix_spawnattr_t? = nil
                posix_spawnattr_init(&attr)
                defer { posix_spawnattr_destroy(&attr) }
                posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
                posix_spawnattr_setpgroup(&attr, 0)

                var pid: pid_t = 0
                let argvStrings = ["/bin/sh", "-c", command]
                let argv = argvStrings.map { strdup($0) }
                defer { argv.forEach { free($0) } }
                var argvPointers: [UnsafeMutablePointer<CChar>?] = argv + [nil]
                let envStrings = sanitizedEnvironment().map { "\($0.key)=\($0.value)" }
                var envp = envStrings.map { strdup($0) } + [nil]
                defer { envp.forEach { free($0) } }

                let spawnResult = argvPointers.withUnsafeMutableBufferPointer { argvBuffer in
                    envp.withUnsafeMutableBufferPointer { envBuffer in
                        posix_spawn(
                            &pid,
                            "/bin/sh",
                            &actions,
                            &attr,
                            argvBuffer.baseAddress,
                            envBuffer.baseAddress
                        )
                    }
                }
                close(fds[1])
                guard spawnResult == 0 else {
                    close(fds[0])
                    let message = String(cString: strerror(spawnResult))
                    continuation.resume(
                        returning: PluginShellResult(
                            status: -1,
                            output: L10n.format("无法启动命令：%@", message),
                            timedOut: false,
                            truncated: false,
                            cancelled: false
                        )
                    )
                    return
                }

                let processID = pid
                let handle = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true)
                let state = ShellState()
                cancellation.configure(state: state)
                let alreadyCancelled = cancellation.attach(pid: processID)
                if alreadyCancelled {
                    state.lock.lock()
                    state.cancelled = true
                    state.lock.unlock()
                }

                // 只有「管道 EOF + 主进程退出码」都就绪才完成，避免丢掉管道里尚未读完的尾部输出。
                func completeIfReady(force: Bool = false) {
                    state.lock.lock()
                    guard !state.finished else {
                        state.lock.unlock()
                        return
                    }
                    let ready = state.eof && state.exitStatus != nil
                    guard ready || force else {
                        state.lock.unlock()
                        return
                    }
                    state.finished = true
                    let finalStatus = state.exitStatus ?? -1
                    let data = state.collected
                    let wasTimedOut = state.timedOut
                    let wasTruncated = state.truncated
                    let wasCancelled = state.cancelled
                    state.lock.unlock()

                    handle.readabilityHandler = nil
                    try? handle.close()
                    continuation.resume(
                        returning: PluginShellResult(
                            status: finalStatus,
                            output: String(data: data, encoding: .utf8) ?? "",
                            timedOut: wasTimedOut,
                            truncated: wasTruncated,
                            cancelled: wasCancelled
                        )
                    )
                }

                handle.readabilityHandler = { fileHandle in
                    let chunk = fileHandle.availableData
                    state.lock.lock()
                    if chunk.isEmpty {
                        // EOF 只是「读端结束」；还需要等 waitpid 给出退出码。
                        state.eof = true
                        state.lock.unlock()
                        completeIfReady()
                        return
                    }
                    if !state.truncated {
                        state.collected.append(chunk)
                        if state.collected.count > maxOutputBytes {
                            state.collected = Data(state.collected.prefix(maxOutputBytes))
                            state.truncated = true
                        }
                    }
                    state.lock.unlock()
                    // 输出超限只截断并继续排空管道，不杀死仍在运行的命令。
                }

                // 后台 waitpid：只负责记录退出码；完成信号是管道 EOF。
                DispatchQueue.global().async {
                    var status: Int32 = 0
                    waitpid(processID, &status, 0)
                    let signal = status & 0x7F
                    let exitCode: Int32 = signal == 0
                        ? (status >> 8) & 0xFF
                        : (signal == 0x7F ? -1 : 128 + signal)
                    state.lock.lock()
                    state.exitStatus = exitCode
                    state.lock.unlock()
                    completeIfReady()

                    // 主进程退出后管道仍未 EOF，说明后台子进程还持有 stdout。
                    // 短暂等待后只在该进程组仍存活时清理，避免对已回收/可能被复用的进程组误发信号。
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) {
                        state.lock.lock()
                        let finished = state.finished
                        state.lock.unlock()
                        guard !finished, groupHasMembers(processID) else { return }
                        NSLog("PluginShellRunner: 主进程 %d 已退出但管道未关闭，清理残留进程组", processID)
                        _ = kill(-processID, SIGTERM)
                        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                            state.lock.lock()
                            let stillUnfinished = !state.finished
                            state.lock.unlock()
                            if stillUnfinished, groupHasMembers(processID) {
                                _ = kill(-processID, SIGKILL)
                            }
                            // 若后代进程脱离了进程组仍持有管道，兜底结束，避免永远等待。
                            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                                completeIfReady(force: true)
                            }
                        }
                    }
                }

                let timeoutSeconds = max(timeout, 1)
                DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds) {
                    state.lock.lock()
                    let running = !state.finished
                    if running { state.timedOut = true }
                    state.lock.unlock()
                    guard running else { return }
                    _ = kill(-processID, SIGTERM)
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                        state.lock.lock()
                        let stillUnfinished = !state.finished
                        state.lock.unlock()
                        if stillUnfinished { _ = kill(-processID, SIGKILL) }
                    }
                    // 兜底：即使有脱离进程组的后代持有管道，也必须在超时后结束。
                    DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
                        completeIfReady(force: true)
                    }
                }
            }
        }, onCancel: {
            cancellation.cancel()
        })
    }

    /// 进程组内是否还有成员（已完全退出则返回 false，避免误杀被复用的 pgid）。
    private static func groupHasMembers(_ processID: pid_t) -> Bool {
        if kill(-processID, 0) == 0 { return true }
        return errno == EPERM
    }
}
