import Foundation
import VibeHardwareAgent
import VibeHardwareCore

/// Blender isn't installed, can't be launched or is too old to export USDZ.
struct BlenderUnavailable: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

/// A Blender executable that answered `--version` with a supported release.
struct BlenderInstallation: Equatable, Sendable {
    static let minimum = (major: 4, minor: 2)
    static let overrideKey = "blenderExecutable"

    let executable: URL
    let version: String

    /// The user's choice first, then the usual app and Homebrew locations.
    static var candidates: [URL] {
        var paths = [String]()
        if let chosen = UserDefaults.standard.string(forKey: overrideKey) { paths.append(chosen) }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        paths += [
            "/Applications/Blender.app/Contents/MacOS/Blender",
            "\(home)/Applications/Blender.app/Contents/MacOS/Blender",
            "/opt/homebrew/bin/blender", "/usr/local/bin/blender"
        ]
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }.map { URL(fileURLWithPath: $0) }
    }

    /// A chosen app bundle or executable, normalized to the executable.
    static func executable(for url: URL) -> URL {
        url.pathExtension == "app" ? url.appending(path: "Contents/MacOS/Blender") : url
    }

    static func locate() async throws -> BlenderInstallation {
        var tooOld: String?
        for url in candidates where FileManager.default.isExecutableFile(atPath: url.path) {
            switch await inspect(url) {
            case .success(let installation): return installation
            case .failure(let error): tooOld = tooOld ?? error.reason
            case nil: continue
            }
        }
        throw BlenderUnavailable(reason: tooOld ?? "Blender isn’t installed on this Mac.")
    }

    /// nil when the file doesn't behave like Blender at all.
    static func inspect(_ url: URL) async -> Result<BlenderInstallation, BlenderUnavailable>? {
        guard let output = try? await Subprocess.run(url, ["--version"], environment: Subprocess.minimalEnvironment(),
                                                     timeout: .seconds(20)),
              output.status == 0,
              let line = output.text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("Blender ") })
        else { return nil }
        let version = String(line.dropFirst("Blender ".count).split(separator: " ").first ?? "")
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        guard parts[0] > minimum.major || (parts[0] == minimum.major && parts[1] >= minimum.minor) else {
            return .failure(BlenderUnavailable(
                reason: "Blender \(version) is too old. Install Blender \(minimum.major).\(minimum.minor) or later."))
        }
        return .success(BlenderInstallation(executable: url, version: version))
    }
}

/// Runs agent-written Blender scripts headless and returns USDZ bytes.
/// Each run gets an empty scene, no network and write access to its own
/// scratch folder only, so a script can't touch the user's files.
actor BlenderBuilder {
    static let shared = BlenderBuilder()
    private static let timeout = Duration.seconds(180)
    private static let maxModelBytes = 32 * 1_024 * 1_024

    private var installation: BlenderInstallation?
    private var cache: [BlenderJob: Data] = [:]
    private var recent: [BlenderJob] = []

    func forgetInstallation() { installation = nil }

    func build(_ jobs: [BlenderJob]) async throws -> [BlenderJob: Data] {
        guard !jobs.isEmpty else { return [:] }
        let blender = try await currentInstallation()
        var built = [BlenderJob: Data]()
        try await withThrowingTaskGroup(of: (BlenderJob, Data).self) { group in
            var pending = jobs.filter { job in
                guard let data = cache[job] else { return true }
                built[job] = data
                return false
            }[...]
            // Blender is memory hungry. A few at a time keeps a 16-model edit reasonable.
            for _ in 0..<min(3, pending.count) {
                let job = pending.removeFirst()
                group.addTask { (job, try await Self.run(job, with: blender)) }
            }
            while let (job, data) = try await group.next() {
                built[job] = data
                remember(job, data)
                if let next = pending.popFirst() {
                    group.addTask { (next, try await Self.run(next, with: blender)) }
                }
            }
        }
        return built
    }

    private func currentInstallation() async throws -> BlenderInstallation {
        if let installation, FileManager.default.isExecutableFile(atPath: installation.executable.path) {
            return installation
        }
        let found = try await BlenderInstallation.locate()
        installation = found
        return found
    }

    private func remember(_ job: BlenderJob, _ data: Data) {
        cache[job] = data
        recent.removeAll { $0 == job }
        recent.append(job)
        while recent.count > 24 { cache[recent.removeFirst()] = nil }
    }

    private static func run(_ job: BlenderJob, with blender: BlenderInstallation) async throws -> Data {
        let scratch = FileManager.default.temporaryDirectory.appending(path: "VibeHardware-Blender/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        // Sandbox rules match resolved paths, and /var is a link to /private/var.
        guard let real = realpath(scratch.path, nil) else { throw ProjectIssue("Couldn’t prepare a Blender workspace.") }
        let folder = String(cString: real)
        free(real)
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try Data(job.script.utf8).write(to: directory.appending(path: "model.py"))
        try Data(wrapper.utf8).write(to: directory.appending(path: "export.py"))
        try Data(profile(writable: folder).utf8).write(to: directory.appending(path: "sandbox.sb"))

        var environment = Subprocess.minimalEnvironment()
        environment["TMPDIR"] = folder + "/"
        let output = try await Subprocess.run(
            URL(fileURLWithPath: "/usr/bin/sandbox-exec"),
            ["-f", "sandbox.sb", blender.executable.path, "--background", "--factory-startup",
             "--python-exit-code", "3", "--python", "export.py", "--", "model.py", "model.usdz"],
            environment: environment, directory: directory, timeout: timeout
        )
        if output.timedOut {
            throw ProjectIssue("Blender took longer than three minutes to build \(job.name).")
        }
        let result = directory.appending(path: "model.usdz")
        guard output.status == 0, let size = try? result.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            throw ProjectIssue("Blender couldn’t build \(job.name).\n\(failure(in: output.text))")
        }
        guard size <= maxModelBytes else { throw ProjectIssue("\(job.name) is larger than 32 MB.") }
        let data = try Data(contentsOf: result)
        try USDZModel(name: job.name, data: data).validate()
        return data
    }

    private static func failure(in log: String) -> String {
        let relevant = log.range(of: "VH_ERROR: ").map { log[$0.upperBound...] } ?? log[...]
        let lines = relevant.split(whereSeparator: \.isNewline).map(String.init).filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("Blender ") && !$0.hasPrefix("00:")
        }
        return lines.suffix(10).joined(separator: "\n")
    }

    private static func profile(writable folder: String) -> String {
        let quoted = folder.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
        (version 1)
        (allow default)
        (deny network*)
        (deny file-write*)
        (allow file-write* (subpath "\(quoted)") (literal "/dev/null") (literal "/dev/dtracehelper") (regex #"^/dev/tty"))
        """
    }

    /// Runs the agent's script in an empty scene, then exports every visible
    /// mesh. Scripts model in millimetres with Z up; USDZ is metres with Y up.
    private static let wrapper = #"""
    import sys
    import traceback

    import bpy

    args = sys.argv[sys.argv.index("--") + 1:]
    script_path, output_path = args[0], args[1]


    def fail(message):
        print("VH_ERROR: " + message, file=sys.stderr, flush=True)
        sys.exit(2)


    bpy.ops.wm.read_factory_settings(use_empty=True)

    with open(script_path, encoding="utf-8") as handle:
        source = handle.read()
    try:
        exec(compile(source, "model.py", "exec"), {"__name__": "__main__", "__file__": "model.py"})
    except SystemExit:
        fail("The script exited before building the model.")
    except BaseException as error:
        # Skip this wrapper's frame so the traceback starts in model.py.
        lines = "".join(traceback.format_exception(type(error), error, error.__traceback__.tb_next)).strip().splitlines()
        fail("The script raised an error.\n" + "\n".join(lines[-8:]))

    scene = bpy.context.scene
    if bpy.context.object is not None and bpy.context.object.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")


    def visible(obj):
        return (obj.visible_get() and not obj.hide_render
                and obj.display_type not in {"WIRE", "BOUNDS"})


    convertible = [o for o in scene.objects if o.type in {"CURVE", "SURFACE", "META", "FONT"} and visible(o)]
    if convertible:
        bpy.ops.object.select_all(action="DESELECT")
        for obj in convertible:
            obj.select_set(True)
        bpy.context.view_layer.objects.active = convertible[0]
        bpy.ops.object.convert(target="MESH")

    meshes = [o for o in scene.objects if o.type == "MESH" and visible(o)]
    if not meshes:
        fail("The script made no visible mesh.")
    if sum(len(o.data.polygons) for o in meshes) > 2_000_000:
        fail("The model has more than two million faces.")

    root = bpy.data.objects.new("Model", None)
    scene.collection.objects.link(root)
    for obj in list(scene.objects):
        if obj is not root and obj.parent is None:
            obj.parent = root
    root.scale = (0.001, 0.001, 0.001)
    bpy.context.view_layer.update()

    bpy.ops.object.select_all(action="DESELECT")
    root.select_set(True)
    for obj in meshes:
        obj.select_set(True)
        parent = obj.parent
        while parent is not None:
            parent.select_set(True)
            parent = parent.parent

    supported = {p.identifier for p in bpy.ops.wm.usd_export.get_rna_type().properties}
    options = {
        "filepath": output_path,
        "selected_objects_only": True,
        "visible_objects_only": True,
        "export_materials": True,
        "generate_preview_surface": True,
        "export_uvmaps": True,
        "export_normals": True,
        "export_lights": False,
        "export_cameras": False,
        "export_animation": False,
        "convert_world_material": False,
        "convert_orientation": True,
        "export_global_forward_selection": "NEGATIVE_Z",
        "export_global_up_selection": "Y",
        "evaluation_mode": "RENDER",
        "root_prim_path": "/root",
        "triangulate_meshes": False,
    }
    try:
        result = bpy.ops.wm.usd_export(**{k: v for k, v in options.items() if k in supported})
    except RuntimeError as error:
        fail("USDZ export failed. " + str(error).strip())
    if "FINISHED" not in result:
        fail("USDZ export failed.")
    """#
}

/// Minimal async wrapper around Process with a timeout and a bounded log.
enum Subprocess {
    struct Output {
        let status: Int32
        let text: String
        let timedOut: Bool
    }

    /// Keep secrets in the app's environment away from child processes.
    static func minimalEnvironment() -> [String: String] {
        let inherited = ProcessInfo.processInfo.environment
        var environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                           "LANG": "en_US.UTF-8"]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR"] { environment[key] = inherited[key] }
        return environment
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var partial = Data()
        private var closed = false
        let onLine: (@Sendable (String) -> Void)?

        init(onLine: (@Sendable (String) -> Void)?) { self.onLine = onLine }

        func append(_ chunk: Data) {
            var lines = [String]()
            lock.lock()
            if chunk.isEmpty {
                closed = true
                lock.unlock()
                return
            }
            data.append(chunk)
            if data.count > 512 * 1_024 { data.removeFirst(data.count - 256 * 1_024) }
            if onLine != nil {
                partial.append(chunk)
                while let newline = partial.firstIndex(of: 0x0A) {
                    lines.append(String(decoding: partial[..<newline], as: UTF8.self))
                    partial.removeSubrange(...newline)
                }
            }
            lock.unlock()
            for line in lines { onLine?(line) }
        }

        var isClosed: Bool {
            lock.lock()
            defer { lock.unlock() }
            return closed
        }

        var text: String {
            lock.lock()
            defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }
    }

    static func run(_ executable: URL, _ arguments: [String], environment: [String: String]? = nil,
                    directory: URL? = nil, timeout: Duration,
                    onLine: (@Sendable (String) -> Void)? = nil) async throws -> Output {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let directory { process.currentDirectoryURL = directory }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        let log = Log(onLine: onLine)
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil }
            log.append(chunk)
        }
        let expired = TimedOut()
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    pipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                    return
                }
                Task.detached {
                    try? await Task.sleep(for: timeout)
                    if process.isRunning {
                        expired.set()
                        process.terminate()
                    }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        // A lingering grandchild can hold the pipe open. Don't wait on it forever.
        for _ in 0..<20 where !log.isClosed {
            try? await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        return Output(status: status, text: log.text, timedOut: expired.value)
    }

    private final class TimedOut: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        func set() { lock.lock(); flag = true; lock.unlock() }
        var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    }
}
