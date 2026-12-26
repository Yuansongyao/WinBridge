import AppKit

@main
struct DropChecks {
    @MainActor static func main() async throws {
        let samples = URL(fileURLWithPath: CommandLine.arguments[1])
        let model = BridgeModel()
        guard model.ready else { throw BridgeError("请先正常打开一次小桥，准备运行组件。") }
        func drop(_ names: [String]) throws {
            let items = names.map { NSItemProvider(object: samples.appendingPathComponent($0) as NSURL) }
            guard model.drop(items) else { throw BridgeError("drop rejected") }
        }
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            throw BridgeError(model.notice ?? "unexpected drop state")
        }
        let zip = "RiverNote-main.zip", exe = "RiverNote.exe"
        for (checking, names, separate) in [(true, [exe, zip], false), (false, ["no-version.zip", exe], false),
                                             (true, [zip, exe], true), (false, [exe, "no-version.zip"], true)] {
            model.reset()
            model.inspectOnly = checking
            if separate {
                try drop([names[0]])
                try await waitFor { if case .waiting = model.stage { return true }; return false }
                try drop([names[0]])
                try await waitFor { model.notice != nil }
                guard case .waiting(let held) = model.stage, held.lastPathComponent == names[0] else {
                    throw BridgeError("wrong file replaced first input")
                }
                model.notice = nil
                try drop([names[1]])
            } else {
                try drop(names)
            }
            try await waitFor { if case .paired = model.stage { return true }; return false }
            guard case .paired(let pair, let checkOnly) = model.stage, checkOnly == checking,
                  pair.matched == checking, let entry = model.selected, !model.acceptedPair else {
                throw BridgeError(model.notice ?? "incorrect drop review")
            }
            model.installEntry(entry)
            guard case .paired = model.stage else { throw BridgeError("review guard failed") }
            if checking {
                model.sourceOnly()
                guard case .paired = model.stage else { throw BridgeError("inspect-only bypass") }
            }
            print("PASS", separate ? "separate drops and wrong-type retry" : "joint drop", names, checking ? "inspection only" : "unknown version requires confirmation")
        }
        let first = samples.appendingPathComponent(zip)
        let program = samples.appendingPathComponent(exe)
        model.reset()
        model.receive([first])
        guard case .waiting = model.stage else { throw BridgeError("ZIP started on its own") }
        model.reset()
        model.receive([program])
        guard case .waiting(let held) = model.stage, held == program else { throw BridgeError("stale first file") }
        model.processSingle(program)
        guard case .review = model.stage else { throw BridgeError("single EXE review") }
        model.reset()
        model.inspectOnly = true
        model.receive([program])
        model.processSingle(program)
        guard case .waiting = model.stage else { throw BridgeError("standalone EXE in inspection mode") }
        model.reset()
        model.receive([first])
        model.processSingle(first)
        try await waitFor { if case .checked = model.stage { return true }; return false }
        model.reset()
        model.receive([first, samples.appendingPathComponent("web.zip")])
        try await waitFor { if case .batch(let items) = model.stage { return items.count == 2 }; return false }
        print("PASS reset, explicit single ZIP check and single EXE review, inspection guard, ZIP batch")
    }
}
