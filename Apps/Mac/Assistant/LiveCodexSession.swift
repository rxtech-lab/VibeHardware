import Foundation
import RxAgentSDK
import VibeHardwareAgent

/// Owns one app-server per live design call. The SDK's startRealtime helper
/// doesn't expose thread/start's dynamicTools, so use its RPC transport here.
@MainActor
final class LiveCodexSession {
    private var process: ManagedProcess?
    private var connection: JSONRPCConnection?
    private var threadID: String?
    private var started = false
    private var closed = false

    func start(binary: String, accountDirectory: URL?, workingDirectory: URL, model: String?, offer: String,
               instructions: String, onEvent: @escaping @MainActor (String, JSONValue) -> Void,
               onTool: @escaping @MainActor (String, String, Data) async -> JSONValue) async throws {
        let runtime = NativeAgentRuntime(.codex, binaryPath: binary, accountDirectory: accountDirectory)
        let environment = try await runtime.environment()
        guard !closed, process == nil, !Task.isCancelled else { throw CancellationError() }
        let process = try ManagedProcess.launch(
            executable: binary,
            arguments: ["app-server", "--listen", "stdio://", "-c", "features.apps=false",
                        "-c", "features.plugins=false", "-c", "features.remote_plugin=false",
                        "-c", "features.shell_tool=false", "-c", "web_search=\"disabled\""],
            environment: environment, workingDirectory: workingDirectory.path
        )
        self.process = process
        let rpc = JSONRPCConnection(process: process)
        connection = rpc
        Task { [weak self] in
            _ = await process.waitForExit()
            guard let self, !closed else { return }
            if started { onEvent("disconnected", [:]) }
            await close()
        }
        await rpc.start(onRequest: { [weak self] method, params in
            guard method == "item/tool/call", await self?.owns(params) == true,
                  params["namespace"]?.isNull != false,
                  let turnID = params["turnId"]?.stringValue, !turnID.isEmpty,
                  let tool = params["tool"]?.stringValue, ["inspect_design", "show_preview", "edit_design"].contains(tool),
                  let args = params["arguments"], args.objectValue != nil, !Task.isCancelled
            else { return .failure(.methodNotFound) }
            return .success(await onTool(turnID, tool, Data(args.jsonString.utf8)))
        }, onNotification: { [weak self] method, params in
            guard method.hasPrefix("thread/realtime/") || method.hasPrefix("turn/") || method == "error",
                  await self?.owns(params) == true else { return }
            await onEvent(method, params)
        })

        do {
            try await rpc.request("initialize", params: [
                "clientInfo": ["name": "VibeHardware", "version": "1.0"],
                "capabilities": ["experimentalApi": true]
            ])
            try await rpc.notify("initialized", params: [:])
            // Keep unrelated MCP servers in the user's account out of a voice call.
            let cwd = JSONValue.string(workingDirectory.path)
            let settings = try await rpc.request("config/read", params: ["cwd": cwd])
            guard let config = CodexMCPInventoryVerifier.isolatedThreadConfig(
                from: settings["config"], requiredBridgeName: nil, computerUsePluginOnly: true
            ) else { throw AgentError.protocolViolation("Couldn’t isolate the design tools.") }
            let context = JSONValue.string(instructions)
            var params: [String: JSONValue] = [
                "cwd": cwd, "ephemeral": true, "environments": [],
                "sandbox": "read-only", "approvalPolicy": "never", "config": .object(config),
                "developerInstructions": context, "dynamicTools": Self.tools
            ]
            // The model picker controls the backing agent. Codex negotiates
            // the voice model separately for the signed-in account.
            if let model { params["model"] = .string(model) }
            let thread = try await rpc.request("thread/start", params: .object(params))
            guard let id = thread["thread"]?["id"]?.stringValue ?? thread["threadId"]?.stringValue,
                  !id.isEmpty else { throw AgentError.protocolViolation("Missing Codex voice thread.") }
            guard !closed else { throw CancellationError() }
            threadID = id
            // The speaking model receives initialItems. developerInstructions
            // alone reach only the backing model that calls the design tools.
            try await rpc.request("thread/realtime/start", params: [
                "threadId": .string(id), "version": "v3", "outputModality": "audio",
                "transport": ["type": "webrtc", "sdp": .string(offer)],
                "includeStartupContext": false, "initialItems": [["role": "developer", "text": context]]
            ])
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            started = true
        } catch {
            await close()
            throw error
        }
    }

    private func owns(_ params: JSONValue) -> Bool {
        guard !closed, let threadID else { return false }
        return params["threadId"]?.stringValue == threadID
    }

    private static var tools: JSONValue {
        [
            [
                "type": "function", "name": "inspect_design", "deferLoading": false,
                "description": "Read the current product or circuit, revision and latest shared 3D or AR view before editing.",
                "inputSchema": ["type": "object", "properties": [:], "additionalProperties": false]
            ],
            [
                "type": "function", "name": "show_preview", "deferLoading": false,
                "description": "Show the current interactive 3D design on the Mac and paired iPhone without changing it.",
                "inputSchema": ["type": "object", "properties": [:], "additionalProperties": false]
            ],
            [
                "type": "function", "name": "edit_design", "deferLoading": false,
                "description": "Edit the inspected design. Use product for physical layouts. Wait for the result before reporting success.",
                "inputSchema": .init(any: LiveDesignEdit.schema)
            ]
        ]
    }

    func close() async {
        guard !closed else { return }
        closed = true
        if let connection {
            if started, let threadID, await process?.isRunning == true {
                // A stalled server must never prevent hanging up.
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        _ = try? await connection.request("thread/realtime/stop", params: ["threadId": .string(threadID)])
                    }
                    group.addTask { try? await Task.sleep(for: .milliseconds(750)) }
                    await group.next()
                    group.cancelAll()
                }
            }
            await connection.close()
            self.connection = nil
        }
        if let process {
            process.closeStdin()
            await process.terminate()
            _ = await process.waitForExit()
            self.process = nil
        }
    }

    deinit {
        if let process, !closed {
            Task { [connection] in
                await connection?.close()
                process.closeStdin()
                await process.terminate()
            }
        }
    }
}
