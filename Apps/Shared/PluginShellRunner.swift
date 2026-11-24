import Darwin
import Foundation

struct PluginShellResult: Sendable {
    let status: Int32
    let output: String
    let timedOut: Bool
    let truncated: Bool
}

private final class ShellState: @unchecked Sendable {
    let lock = NSLock()
    var collected = Data()
    var finished = false
    var timedOut = false
    var truncated = false
}

/// 插件 shell 动作的执行器：posix_spawn + POSIX_SPAWN_SETPGROUP，
/// 在 exec 前建立独立进程组，避免 fork 后再 setpgid 的竞态。
enum PluginShellRunner {
    static func execute(
        _ command: String,
        workingDirectory: URL,
        timeout: TimeInterval = 30
    ) async -> PluginShellResult {
        await withCheckedContinuation { continuation in
            var fds: [Int32] = [-1, -1]
            guard pipe(&fds) == 0 else {
                continuation.resume(
                    returning: PluginShellResult(
                        status: -1,
                        output: "无法创建管道",
                        timedOut: false,
                        truncated: false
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
            let envStrings = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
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
                        output: "无法启动命令：\(message)",
                        timedOut: false,
                        truncated: false
                    )
                )
                return
            }

            let processID = pid
            let handle = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true)
            let state = ShellState()

            func finish(_ status: Int32) {
                state.lock.lock()
                guard !state.finished else { state.lock.unlock(); return }
                state.finished = true
                handle.readabilityHandler = nil
                let data = state.collected
                let timeout = state.timedOut
                let wasTruncated = state.truncated
                state.lock.unlock()
                continuation.resume(
                    returning: PluginShellResult(
                        status: status,
                        output: String(data: data, encoding: .utf8) ?? "",
                        timedOut: timeout,
                        truncated: wasTruncated
                    )
                )
            }

            handle.readabilityHandler = { fileHandle in
                let chunk = fileHandle.availableData
                if chunk.isEmpty { return }
                state.lock.lock()
                if !state.truncated {
                    state.collected.append(chunk)
                    if state.collected.count > 1_000_000 {
                        state.collected = Data(state.collected.prefix(1_000_000))
                        state.truncated = true
                    }
                }
                let shouldStop = state.truncated
                state.lock.unlock()
                if shouldStop {
                    kill(-processID, SIGTERM)
                }
            }

            // 后台 waitpid；不依赖 DispatchSource（快速退出时事件可能丢）
            DispatchQueue.global().async {
                var status: Int32 = 0
                waitpid(processID, &status, 0)
                // 进程组内可能还有后台子进程：先 TERM，再尽快 KILL
                kill(-processID, SIGTERM)
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                    kill(-processID, SIGKILL)
                }
                let signal = status & 0x7F
                let exitCode: Int32 = signal == 0
                    ? (status >> 8) & 0xFF
                    : (signal == 0x7F ? -1 : 128 + signal)
                finish(exitCode)
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + max(timeout, 1)) {
                state.lock.lock()
                let running = !state.finished
                if running { state.timedOut = true }
                state.lock.unlock()
                if running { kill(-processID, SIGTERM) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + max(timeout, 1) + 5) {
                state.lock.lock()
                let running = !state.finished
                state.lock.unlock()
                if running { kill(-processID, SIGKILL) }
            }
        }
    }
}
