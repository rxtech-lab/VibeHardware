import Foundation
import VibeHardwareAgent
import VibeHardwareCore
import VibeHardwareExport

/// Stands in for the Mac app's Blender runner: every requested job becomes a small box USDZ.
enum FakeBlender {
    static func build(_ jobs: [BlenderJob]) throws -> [BlenderJob: Data] {
        var built = [BlenderJob: Data]()
        for job in jobs {
            let shape = ModelShape(kind: "box", size: [12, 6, 12], center: .zero, color: 0x5588CC)
            built[job] = try USDZ.generate(name: job.name, shapes: [shape])
        }
        return built
    }

    static func build(_ arguments: Data) throws -> [BlenderJob: Data] {
        try build(LiveDesignEdit.blenderJobs(in: arguments))
    }

    static func apply(_ arguments: Data, to project: HardwareProject, revision: UInt64) throws -> HardwareProject {
        try LiveDesignEdit.apply(arguments, to: project, revision: revision, built: build(arguments))
    }
}
