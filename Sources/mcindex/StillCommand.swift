import Foundation
import MCRAWCore

/// `mcindex still`: a frame saved as the app's Still key saves it, in the folder and the kinds chosen in Settings.
///
///   still <clipId> [--frame N] [--stored] [grade flags as for `grade`] [--picture jpg|png|none] [--no-dng] [--check]
///
/// `--check` compares the picture with the player's own frame of the same grade.
enum StillCommand {
    static func run(_ args: [String], catalog: Catalog) throws {
        func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        guard let id = args.first.flatMap(Int64.init), let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
            print("still <clipId> [--frame N] [--stored] [grade flags] [--picture jpg|png|none] [--no-dng] [--check]"); exit(2)
        }
        let input = try GradeCommand.logInput(path: clip.path, known: clip), index = Int(arg("--frame") ?? "") ?? clip.numFrames / 2
        var grade = args.contains("--stored") ? try catalog.grade(fingerprint: clip.gradeKey) ?? Grade() : Grade()
        try GradeCommand.applyFlags(args, to: &grade)
        grade = grade.clamped().active
        grade.lookID = nil
        let colour = input == nil ? CameraColour.load(url: URL(fileURLWithPath: clip.path)) : nil
        let (cube, local) = GradeRender.make(grade: grade, colour: colour, look: nil, size: GradeCube.finalSize, input: input)
        let film = GradeRender.film(grade: grade, colour: colour, input: input), rotation = catalog.playbackRotation(for: clip)
        var choice = StillExport.Choice.stored()
        if let p = arg("--picture") { choice.picture = .init(rawValue: p) }
        if args.contains("--no-dng") { choice.dng = false }
        let request = GradedExport.Request(path: clip.path, width: clip.width, height: clip.height, fps: clip.fps ?? 24, frameCount: clip.numFrames,
                                           rotation: rotation, cube: cube, local: local, preset: .share, output: URL(fileURLWithPath: "/dev/null"),
                                           input: input, film: film)
        let t = Date()
        let saved = StillExport.save(clipID: id, path: clip.path, index: index, grade: grade, request: request, choice: choice, catalog: catalog)
        print(String(format: "frame %d in %.1f s", index, Date().timeIntervalSince(t)))
        for url in saved.files { print("  \(url.path)") }
        if let g = saved.dngGrade { print("  DNG carries: \(g.line)") }
        if saved.filmOnlyInPicture { print("  the film is in the picture only") }
        for p in saved.problems { print("  ✗ \(p)") }
        if args.contains("--check") {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-still-check-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let file = work.appendingPathComponent("grade.cube")
            try cube.text().write(to: file, atomically: true, encoding: .utf8)
            let player = try GradeCommand.render(path: clip.path, geo: (clip.width, clip.height, clip.fps ?? 24, clip.numFrames, rotation), frame: index,
                                                 look: ResolvedLook(source: .user(id: "grade", cube: file), name: "Grade", local: local, film: film),
                                                 maxWidth: 0, input: input).image
            let own = try StillExport.picture(request, index: index)
            guard own.width == player.width, own.height == player.height, let data = own.dataProvider?.data as Data? else { throw GradeCommand.Failure("sizes differ") }
            let px = data.withUnsafeBytes { $0.bindMemory(to: UInt16.self).map { Double($0) / 65535 } }
            let d = LookCheck.pixelDiff(.init(width: own.width, height: own.height, px: px), player)
            print(String(format: "  against the player: %dx%d, mean |diff| %.3f/255, max %.0f/255", own.width, own.height, d.meanAbs, d.maxAbs))
        }
        if !saved.problems.isEmpty { exit(1) }
    }
}
