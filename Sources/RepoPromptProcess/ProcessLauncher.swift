#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(ucrt)
    import ucrt
#endif
import Foundation
import RepoPromptC
import RepoPromptShared

#if os(Windows)
    // The ucrt overlay has no pid_t/mode_t/uid_t; the process layer's API
    // is expressed in those types and Windows process IDs fit in Int32.
    package typealias pid_t = Int32
    package typealias mode_t = UInt16
    package typealias uid_t = UInt32
    package typealias gid_t = UInt32
#endif

package struct SpawnedProcess: @unchecked Sendable {
    package init(
        pid: pid_t,
        processGroupID: pid_t?,
        stdin: FileHandle?,
        stdinDescriptor: Int32?,
        stdout: FileHandle,
        stderr: FileHandle,
        stdoutDescriptor: Int32? = nil,
        stderrDescriptor: Int32? = nil
    ) {
        self.pid = pid
        self.processGroupID = processGroupID
        self.stdin = stdin
        self.stdinDescriptor = stdinDescriptor
        self.stdout = stdout
        self.stderr = stderr
        self.stdoutDescriptor = stdoutDescriptor
        self.stderrDescriptor = stderrDescriptor
    }

    package let pid: pid_t
    package let processGroupID: pid_t?
    package let stdin: FileHandle?
    package let stdinDescriptor: Int32?
    package let stdout: FileHandle
    package let stderr: FileHandle

    /// Non-owning aliases of the CRT descriptors backing `stdout` /
    /// `stderr`. Exposed because FileHandle offers no fd accessor on
    /// Windows; consumers must dup, never close these while the process
    /// is running. On Windows the handles own duplicate descriptors (see
    /// `spawnWindows`), so these originals are owned by no one until
    /// `closeSpawnDescriptors()` runs.
    package let stdoutDescriptor: Int32?
    package let stderrDescriptor: Int32?

    /// Closes the retained spawn descriptors once every consumer drain
    /// has finished. Windows-only effect: POSIX descriptors are owned by
    /// the file handles above, so this is a no-op there. Callers must
    /// invoke it exactly at run completion (after drains finish), never
    /// while a monitor may still poll or read through the descriptors.
    package func closeSpawnDescriptors() {
#if os(Windows)
        for descriptor in [stdinDescriptor, stdoutDescriptor, stderrDescriptor] {
            if let descriptor, descriptor >= 0 {
                _ = rpce_close_fd(descriptor)
            }
        }
#endif
    }
}

package enum ProcessLauncherError: LocalizedError {
    case pipeCreationFailed(label: String, errno: Int32)
    case descriptorConfigurationFailed(label: String, fd: Int32, underlying: POSIXDescriptorConfigurationError)
    case spawnFileActionsFailed(operation: String, errno: Int32)
    case changeDirectoryFailed(path: String, errno: Int32)
    case spawnAttributesFailed(operation: String, errno: Int32)
    case spawnFailed(errno: Int32)

    package var errorDescription: String? {
        let reason = String(cString: strerror(Int32(processLaunchFailure.code)))
        switch self {
        case .changeDirectoryFailed(let path, ENOENT):
            return "Can’t find the folder “\(path)”. It may have been moved or deleted."
        case .changeDirectoryFailed(let path, ENOTDIR):
            return "“\(path)” is no longer a folder. The original folder may have been moved or deleted."
        case let .changeDirectoryFailed(path, _):
            return "Can’t open the folder “\(path)”. \(reason)"
        case let .pipeCreationFailed(label, _):
            return "Can’t create the \(label) pipe. \(reason)"
        case let .descriptorConfigurationFailed(label, _, _):
            return "Can’t configure the \(label) pipe. \(reason)"
        case .spawnFileActionsFailed, .spawnAttributesFailed:
            return "Can’t prepare the process for launch. \(reason)"
        case .spawnFailed:
            return "Can’t start the process. \(reason)"
        }
    }

    package var processLaunchFailure: (domain: String, code: Int) {
        let errnoValue: Int32 = switch self {
        case let .pipeCreationFailed(_, errnoValue),
             let .spawnFileActionsFailed(_, errnoValue),
             let .changeDirectoryFailed(_, errnoValue),
             let .spawnAttributesFailed(_, errnoValue),
             let .spawnFailed(errnoValue):
            errnoValue
        case let .descriptorConfigurationFailed(_, _, underlying):
            underlying.errnoValue
        }
        return (NSPOSIXErrorDomain, Int(errnoValue))
    }
}

package typealias ProviderProcessLaunchPolicy = RepoPromptShared.ProviderProcessLaunchPolicy

package enum ProcessLauncher {
    #if DEBUG
        package static let onSpawnedOutputWritersForTestingTaskLocal = BoxedTaskLocal<(@Sendable (Int32, Int32) -> Void)?>(nil)
        package static var onSpawnedOutputWritersForTesting: (@Sendable (Int32, Int32) -> Void)? {
            onSpawnedOutputWritersForTestingTaskLocal.get()
        }
    #endif

    package enum Purpose: Equatable {
        case tool
        case provider
    }

    package static func spawn(
        command: String,
        arguments: [String],
        environment: [String: String],
        workingDirectory: String?,
        purpose: Purpose = .provider,
        allowsProviderProcessLaunchForTesting: Bool = false,
        mergeStandardError: Bool = false,
        terminalDescriptor: Int32? = nil
    ) throws -> SpawnedProcess {
        try spawn(
            command: command,
            arguments: arguments,
            environment: environment,
            workingDirectory: workingDirectory,
            initializationFailure: nil,
            mergeStandardError: mergeStandardError,
            terminalDescriptor: terminalDescriptor,
            purpose: purpose,
            allowsProviderProcessLaunchForTesting: allowsProviderProcessLaunchForTesting
        )
    }

    #if DEBUG
        package enum DebugInitializationFailure {
            case fileActions(errno: Int32)
            case attributes(errno: Int32)
        }

        package static func debugSpawn(
            command: String,
            arguments: [String],
            environment: [String: String],
            workingDirectory: String?,
            initializationFailure: DebugInitializationFailure
        ) throws -> SpawnedProcess {
            let failure: InitializationFailure = switch initializationFailure {
            case let .fileActions(errno): .fileActions(errno: errno)
            case let .attributes(errno): .attributes(errno: errno)
            }
            return try spawn(
                command: command,
                arguments: arguments,
                environment: environment,
                workingDirectory: workingDirectory,
                initializationFailure: failure,
                purpose: .tool,
                allowsProviderProcessLaunchForTesting: false
            )
        }
    #endif

    private enum InitializationFailure {
        case fileActions(errno: Int32)
        case attributes(errno: Int32)
    }

    private static func spawn(
        command: String,
        arguments: [String],
        environment: [String: String],
        workingDirectory: String?,
        initializationFailure: InitializationFailure?,
        mergeStandardError: Bool = false,
        terminalDescriptor: Int32? = nil,
        purpose: Purpose,
        allowsProviderProcessLaunchForTesting: Bool
    ) throws -> SpawnedProcess {
        if purpose == .provider {
            try ProviderProcessLaunchPolicy.check(allowsLaunchInTests: allowsProviderProcessLaunchForTesting)
        }

        #if os(Windows)
            if terminalDescriptor != nil {
                throw ProcessLauncherError.spawnFailed(errno: ENOTSUP)
            }
            return try spawnWindows(
                command: command,
                arguments: arguments,
                environment: environment,
                workingDirectory: workingDirectory,
                mergeStandardError: mergeStandardError
            )
        #else

            var stdinPipe: [Int32] = [-1, -1]
            var stdoutPipe: [Int32] = [-1, -1]
            var stderrPipe: [Int32] = [-1, -1]

            func closePipe(_ pipe: inout [Int32]) {
                if pipe[0] != -1 { close(pipe[0]) }
                if pipe[1] != -1 { close(pipe[1]) }
                pipe = [-1, -1]
            }

            func closePipes() {
                closePipe(&stdinPipe)
                closePipe(&stdoutPipe)
                closePipe(&stderrPipe)
            }

            func configureCloseOnExec(_ descriptors: [Int32], label: String) throws {
                for fd in descriptors {
                    do {
                        try POSIXDescriptorSupport.setCloseOnExec(fd)
                    } catch let error as POSIXDescriptorConfigurationError {
                        throw ProcessLauncherError.descriptorConfigurationFailed(label: label, fd: fd, underlying: error)
                    }
                }
            }

            guard pipe(&stdinPipe) == 0 else {
                let failure = errno
                throw ProcessLauncherError.pipeCreationFailed(label: "stdin", errno: failure)
            }
            do {
                try configureCloseOnExec(stdinPipe, label: "stdin")
            } catch {
                closePipe(&stdinPipe)
                throw error
            }

            guard pipe(&stdoutPipe) == 0 else {
                let failure = errno
                closePipe(&stdinPipe)
                throw ProcessLauncherError.pipeCreationFailed(label: "stdout", errno: failure)
            }
            do {
                try configureCloseOnExec(stdoutPipe, label: "stdout")
            } catch {
                closePipe(&stdinPipe)
                closePipe(&stdoutPipe)
                throw error
            }

            guard pipe(&stderrPipe) == 0 else {
                let failure = errno
                closePipe(&stdinPipe)
                closePipe(&stdoutPipe)
                throw ProcessLauncherError.pipeCreationFailed(label: "stderr", errno: failure)
            }
            do {
                try configureCloseOnExec(stderrPipe, label: "stderr")
            } catch {
                closePipe(&stdinPipe)
                closePipe(&stdoutPipe)
                closePipe(&stderrPipe)
                throw error
            }

            _ = FDWriteSupport.configureNoSigPipe(fd: stdinPipe[1])

            #if canImport(Darwin)
                var fileActions: posix_spawn_file_actions_t? = nil
            #else
                var fileActions = posix_spawn_file_actions_t()
            #endif
            let fileActionsInitResult: Int32 = if case let .fileActions(errno)? = initializationFailure {
                errno
            } else {
                posix_spawn_file_actions_init(&fileActions)
            }
            if fileActionsInitResult != 0 {
                closePipes()
                throw ProcessLauncherError.spawnFileActionsFailed(operation: "init", errno: fileActionsInitResult)
            }
            defer { posix_spawn_file_actions_destroy(&fileActions) }

            func checkFileAction(_ operation: String, result: Int32) throws {
                if result != 0 {
                    closePipes()
                    throw ProcessLauncherError.spawnFileActionsFailed(operation: operation, errno: result)
                }
            }

            try checkFileAction("adddup2(stdin)", result: posix_spawn_file_actions_adddup2(&fileActions, terminalDescriptor ?? stdinPipe[0], STDIN_FILENO))
            try checkFileAction("adddup2(stdout)", result: posix_spawn_file_actions_adddup2(&fileActions, terminalDescriptor ?? stdoutPipe[1], STDOUT_FILENO))
            // Combined capture must share the child's actual pipe, preserving write order.
            // The returned stderr reader is an empty, independently owned pipe in this mode.
            let stderrWriter = mergeStandardError ? stdoutPipe[1] : stderrPipe[1]
            try checkFileAction("adddup2(stderr)", result: posix_spawn_file_actions_adddup2(&fileActions, terminalDescriptor ?? stderrWriter, STDERR_FILENO))
            try checkFileAction("addclose(stdin write)", result: posix_spawn_file_actions_addclose(&fileActions, stdinPipe[1]))
            try checkFileAction("addclose(stdout read)", result: posix_spawn_file_actions_addclose(&fileActions, stdoutPipe[0]))
            try checkFileAction("addclose(stderr read)", result: posix_spawn_file_actions_addclose(&fileActions, stderrPipe[0]))

            if let workingDirectory {
                let result = workingDirectory.withCString { pointer -> Int32 in
                    #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS) || os(Linux)
                        return posix_spawn_file_actions_addchdir_np(&fileActions, pointer)
                    #else
                        return 0
                    #endif
                }
                if result != 0 {
                    closePipe(&stdinPipe)
                    closePipe(&stdoutPipe)
                    closePipe(&stderrPipe)
                    throw ProcessLauncherError.changeDirectoryFailed(path: workingDirectory, errno: result)
                }
            }

            #if canImport(Darwin)
                var attributes: posix_spawnattr_t? = nil
            #else
                var attributes = posix_spawnattr_t()
            #endif
            let attributesInitResult: Int32 = if case let .attributes(errno)? = initializationFailure {
                errno
            } else {
                posix_spawnattr_init(&attributes)
            }
            if attributesInitResult != 0 {
                closePipes()
                throw ProcessLauncherError.spawnAttributesFailed(operation: "init", errno: attributesInitResult)
            }
            defer { posix_spawnattr_destroy(&attributes) }

            // Parent-side write paths use no-SIGPIPE hardening; restore the default SIGPIPE and
            // SIGTERM dispositions in spawned children so CLI/tool processes keep normal signal semantics.
            var defaultSignals = sigset_t()
            sigemptyset(&defaultSignals)
            sigaddset(&defaultSignals, SIGPIPE)
            sigaddset(&defaultSignals, SIGTERM)

            var spawnFlags: Int16 = 0
            let getFlagsResult = posix_spawnattr_getflags(&attributes, &spawnFlags)
            if getFlagsResult != 0 {
                closePipe(&stdinPipe)
                closePipe(&stdoutPipe)
                closePipe(&stderrPipe)
                throw ProcessLauncherError.spawnAttributesFailed(operation: "getflags", errno: getFlagsResult)
            }

            let setSigDefaultResult = posix_spawnattr_setsigdefault(&attributes, &defaultSignals)
            if setSigDefaultResult != 0 {
                closePipe(&stdinPipe)
                closePipe(&stdoutPipe)
                closePipe(&stderrPipe)
                throw ProcessLauncherError.spawnAttributesFailed(operation: "setsigdefault", errno: setSigDefaultResult)
            }

            // `posix_spawn` otherwise inherits the calling thread's signal mask. Provider launches
            // happen on Swift/GCD executor threads whose masks are not an application-level
            // contract; inheriting a blocked SIGCHLD can strand a child's async process waiter after
            // its shell has exited. Start every provider/tool root from an explicit empty mask.
            var childSignalMask = sigset_t()
            sigemptyset(&childSignalMask)
            let setSigMaskResult = posix_spawnattr_setsigmask(&attributes, &childSignalMask)
            if setSigMaskResult != 0 {
                closePipe(&stdinPipe)
                closePipe(&stdoutPipe)
                closePipe(&stderrPipe)
                throw ProcessLauncherError.spawnAttributesFailed(operation: "setsigmask", errno: setSigMaskResult)
            }

            // Place each spawned CLI/provider root in its own process group. Cancellation
            // and timeout cleanup can then signal the whole tool family, not just the
            // direct child PID, which prevents same-PGID descendants from surviving if
            // they are reparented away from the original process tree.
            let setProcessGroupResult = posix_spawnattr_setpgroup(&attributes, 0)
            if setProcessGroupResult != 0 {
                closePipe(&stdinPipe)
                closePipe(&stdoutPipe)
                closePipe(&stderrPipe)
                throw ProcessLauncherError.spawnAttributesFailed(operation: "setpgroup", errno: setProcessGroupResult)
            }

            var configuredSpawnFlags = spawnFlags
                | Int16(POSIX_SPAWN_SETSIGDEF)
                | Int16(POSIX_SPAWN_SETSIGMASK)
                | Int16(POSIX_SPAWN_SETPGROUP)
            #if canImport(Darwin)
                configuredSpawnFlags |= Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)
            #endif
            let setFlagsResult = posix_spawnattr_setflags(&attributes, configuredSpawnFlags)
            if setFlagsResult != 0 {
                closePipe(&stdinPipe)
                closePipe(&stdoutPipe)
                closePipe(&stderrPipe)
                throw ProcessLauncherError.spawnAttributesFailed(operation: "setflags", errno: setFlagsResult)
            }

            var argv: [UnsafeMutablePointer<CChar>?] = []
            argv.reserveCapacity(arguments.count + 2)
            argv.append(strdup(command))
            for argument in arguments {
                argv.append(strdup(argument))
            }
            argv.append(nil)
            defer {
                for pointer in argv where pointer != nil {
                    free(pointer)
                }
            }

            var envp: [UnsafeMutablePointer<CChar>?] = []
            envp.reserveCapacity(environment.count + 1)
            for (key, value) in environment {
                envp.append(strdup("\(key)=\(value)"))
            }
            envp.append(nil)
            defer {
                for pointer in envp where pointer != nil {
                    free(pointer)
                }
            }

            var pid: pid_t = 0
            let spawnResult = posix_spawnp(
                &pid,
                command,
                &fileActions,
                &attributes,
                argv,
                envp
            )

            if spawnResult != 0 {
                closePipe(&stdinPipe)
                closePipe(&stdoutPipe)
                closePipe(&stderrPipe)
                // The chdir action runs at spawn time. Distinguish a missing directory from a missing executable.
                if let workingDirectory, spawnResult == ENOENT || spawnResult == ENOTDIR {
                    var info = stat()
                    if stat(workingDirectory, &info) == 0 {
                        if info.st_mode & S_IFMT != S_IFDIR {
                            throw ProcessLauncherError.changeDirectoryFailed(path: workingDirectory, errno: ENOTDIR)
                        }
                    } else if errno == ENOENT || errno == ENOTDIR {
                        throw ProcessLauncherError.changeDirectoryFailed(path: workingDirectory, errno: errno)
                    }
                }
                throw ProcessLauncherError.spawnFailed(errno: spawnResult)
            }

            #if DEBUG
                onSpawnedOutputWritersForTesting?(stdoutPipe[1], stderrWriter)
            #endif

            close(stdinPipe[0])
            close(stdoutPipe[1])
            close(stderrPipe[1])

            let stdinHandle = FileHandle(fileDescriptor: stdinPipe[1], closeOnDealloc: true)
            let stdoutHandle = FileHandle(fileDescriptor: stdoutPipe[0], closeOnDealloc: true)
            let stderrHandle = FileHandle(fileDescriptor: stderrPipe[0], closeOnDealloc: true)

            return SpawnedProcess(
                pid: pid,
                processGroupID: pid,
                stdin: stdinHandle,
                stdinDescriptor: stdinPipe[1],
                stdout: stdoutHandle,
                stderr: stderrHandle,
                stdoutDescriptor: stdoutPipe[0],
                stderrDescriptor: stderrPipe[0]
            )
        #endif
    }

    #if os(Windows)
        /// Temporary diagnostics (RPCE_DIAG_PROBES=1) bracketing the
        /// Windows spawn steps; remove once the poll-loop bundle death is
        /// root-caused.
        private static func diagSpawnProbe(_ message: String) {
            #if os(Windows)
                let environment = ProcessInfo.processInfo.environment
                if environment["RPCE_DIAG_PROBES"] != nil {
                    let path = environment["RPCE_DIAG_LOG"] ?? "rpce-probes.log"
                    let line = Data("[rpce-probe] \(message)\n".utf8)
                    if let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: path)) {
                        _ = try? handle.seekToEnd()
                        _ = try? handle.write(contentsOf: line)
                        try? handle.close()
                    } else {
                        try? line.write(to: URL(fileURLWithPath: path))
                    }
                }
            #endif
        }

        private static func spawnWindows(
            command: String,
            arguments: [String],
            environment: [String: String],
            workingDirectory: String?,
            mergeStandardError: Bool
        ) throws -> SpawnedProcess {
            var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
            argv.append(nil)
            defer {
                for pointer in argv where pointer != nil {
                    free(pointer)
                }
            }
            var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") }
            envp.append(nil)
            defer {
                for pointer in envp where pointer != nil {
                    free(pointer)
                }
            }

            var pid: pid_t = 0
            var stdinFD: Int32 = -1
            var stdoutFD: Int32 = -1
            var stderrFD: Int32 = -1
            let result = rpce_windows_spawn(
                command, argv, envp, workingDirectory,
                mergeStandardError ? 1 : 0,
                &pid, &stdinFD, &stdoutFD, &stderrFD
            )
            if result != 0 {
                let failure = errno
                if let workingDirectory, failure == ENOENT {
                    var isDirectory: ObjCBool = false
                    if !FileManager.default.fileExists(atPath: workingDirectory, isDirectory: &isDirectory) {
                        throw ProcessLauncherError.changeDirectoryFailed(path: workingDirectory, errno: ENOENT)
                    }
                    if !isDirectory.boolValue {
                        throw ProcessLauncherError.changeDirectoryFailed(path: workingDirectory, errno: ENOTDIR)
                    }
                }
                throw ProcessLauncherError.spawnFailed(errno: failure)
            }

            #if DEBUG
                onSpawnedOutputWritersForTesting?(stdoutFD, stderrFD)
            #endif

            // corelibs FileHandle(fileDescriptor:) on Windows breaks later
            // CRT fd operations (_get_osfhandle never returns) on the fd it
            // wraps. Wrap a DuplicateHandle copy instead; the descriptors
            // exposed on SpawnedProcess stay the originals for CRT users.
            let stdinHandleFD = rpce_dup_cloexec(stdinFD)
            diagSpawnProbe("dup stdin \(stdinFD)->\(stdinHandleFD)")
            let stdoutHandleFD = rpce_dup_cloexec(stdoutFD)
            diagSpawnProbe("dup stdout \(stdoutFD)->\(stdoutHandleFD)")
            let stderrHandleFD = rpce_dup_cloexec(stderrFD)
            diagSpawnProbe("dup stderr \(stderrFD)->\(stderrHandleFD)")
            guard stdinHandleFD >= 0, stdoutHandleFD >= 0, stderrHandleFD >= 0 else {
                if stdinHandleFD >= 0 { _ = rpce_close_fd(stdinHandleFD) }
                if stdoutHandleFD >= 0 { _ = rpce_close_fd(stdoutHandleFD) }
                if stderrHandleFD >= 0 { _ = rpce_close_fd(stderrHandleFD) }
                _ = rpce_close_fd(stdinFD)
                _ = rpce_close_fd(stdoutFD)
                _ = rpce_close_fd(stderrFD)
                throw ProcessLauncherError.spawnFailed(errno: errno)
            }
            let spawned = SpawnedProcess(
                pid: pid,
                processGroupID: nil,
                stdin: FileHandle(fileDescriptor: stdinHandleFD, closeOnDealloc: true),
                stdinDescriptor: stdinFD,
                stdout: FileHandle(fileDescriptor: stdoutHandleFD, closeOnDealloc: true),
                stderr: FileHandle(fileDescriptor: stderrHandleFD, closeOnDealloc: true),
                stdoutDescriptor: stdoutFD,
                stderrDescriptor: stderrFD
            )
            diagSpawnProbe("spawned pid=\(pid) handles wrapped")
            return spawned
        }
    #endif
}
