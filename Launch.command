#!/usr/bin/env swift
// Double-click or run from Terminal to build the dev app ("island4mac Dev", ad-hoc signed,
// zero Xcode required) via scripts/build-release.sh --dev and launch it.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
let buildScript = root.appendingPathComponent("scripts/build-release.sh")
let devOut = root.appendingPathComponent("build/Dev")
let appPath = devOut.appendingPathComponent("island4mac.app").path

@discardableResult
func run(_ tool: String, _ arguments: [String]) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.currentDirectoryURL = root
    do { try process.run() } catch { return 127 }
    process.waitUntilExit()
    return process.terminationStatus
}

func fail(_ message: String) -> Never {
    fputs("\nerror: \(message)\n", stderr)
    if isatty(STDIN_FILENO) != 0 {
        fputs("Press Return to close.\n", stderr)
        _ = readLine()
    }
    exit(1)
}

print("Building island4mac Dev (pure Swift CLT)...")
let build = run("/bin/bash", [buildScript.path, "--dev", "--out", devOut.path])
guard build == 0 else {
    fail("Build failed (scripts/build-release.sh exit \(build)). Check the output above.")
}

// Quit any running dev build so the freshly built copy launches cleanly.
let devBundleIDs = ["com.pixelpsyche.island4mac.dev", "com.nyaaorick.island4mac.dev"]
let running = devBundleIDs.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
running.forEach { $0.forceTerminate() }
let deadline = Date().addingTimeInterval(5)
while running.contains(where: { !$0.isTerminated }), Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}

guard run("/usr/bin/open", [appPath]) == 0 else {
    fail("Could not open \(appPath).")
}
print("Launched island4mac Dev.")
