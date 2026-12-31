#!/usr/bin/env swift
// Builds a Pixel Psyche LLC Developer ID signed release of island4mac (zero Xcode required)
// using scripts/build-release.sh, producing build/Release/island4mac-<version>.dmg and
// build/Release/island4mac.dmg (plus SHA-256 checksums).
//
// Usage:
//   ./Release.command                              build & Developer ID sign v2.0.0 DMGs
//   ./Release.command --notarize macdrive-notary   also Apple-notarize, staple & spctl-verify
//   ./Release.command --publish                    also publish GitHub release v<version>
//   ./Release.command --version 2.0.0 --build 200  override version/build number
//   ./Release.command --no-sign                    ad-hoc compile & bundle smoke test
import Foundation

let teamID = "3K364SBQT3"
let identity = ProcessInfo.processInfo.environment["ISLAND4MAC_SIGN_IDENTITY"]
    ?? "Developer ID Application: Pixel Psyche LLC (\(teamID))"
let bundleID = "com.pixelpsyche.island4mac"

var version = "2.0.0"
var buildNumber = "200"
var notaryProfile: String?
var publish = false
var noSign = false

let args = CommandLine.arguments
var idx = 1
while idx < args.count {
    switch args[idx] {
    case "--publish":
        publish = true
    case "--no-sign", "--adhoc":
        noSign = true
    case "--notarize":
        guard idx + 1 < args.count else {
            fputs("error: --notarize requires a notarytool keychain profile name\n", stderr)
            exit(2)
        }
        notaryProfile = args[idx + 1]
        idx += 1
    case "--version":
        guard idx + 1 < args.count else {
            fputs("error: --version requires a version string\n", stderr)
            exit(2)
        }
        version = args[idx + 1]
        idx += 1
    case "--build":
        guard idx + 1 < args.count else {
            fputs("error: --build requires a build number\n", stderr)
            exit(2)
        }
        buildNumber = args[idx + 1]
        idx += 1
    case "-h", "--help":
        print("""
        Usage: ./Release.command [options]
          --notarize <profile>   Submit DMG to Apple Notarization, staple & spctl-verify (e.g. macdrive-notary)
          --publish              Publish GitHub release v<version> with DMGs and checksums
          --version <ver>        Bundle marketing version (default: 2.0.0)
          --build <num>          Bundle build number (default: 200)
          --no-sign              Ad-hoc compile & bundle smoke test (cannot be combined with --publish/--notarize)
        """)
        exit(0)
    default:
        fputs("error: unknown flag '\(args[idx])'\n", stderr)
        exit(2)
    }
    idx += 1
}

let root = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
let buildScript = root.appendingPathComponent("scripts/build-release.sh")
let output = root.appendingPathComponent("build/Release")
let versionedDMG = output.appendingPathComponent("island4mac-\(version).dmg")
let latestDMG = output.appendingPathComponent("island4mac.dmg")
let checksumFile = output.appendingPathComponent("island4mac-\(version).dmg.sha256")
let app = output.appendingPathComponent("island4mac.app")
let tag = "v\(version)"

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

func capture(_ tool: String, _ arguments: [String]) -> String? {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.currentDirectoryURL = root
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func fail(_ message: String) -> Never {
    fputs("\nerror: \(message)\n", stderr)
    if isatty(STDIN_FILENO) != 0 {
        fputs("Press Return to close.\n", stderr)
        _ = readLine()
    }
    exit(1)
}

/// Extract "## <version>" section from spec/docs/08-changelog.md.
func changelog(for version: String) -> String? {
    guard let text = try? String(contentsOf: root.appendingPathComponent("spec/docs/08-changelog.md"), encoding: .utf8) else {
        return nil
    }
    var section: [Substring]?
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
        if line.hasPrefix("## ") {
            if section != nil { break }
            if line.dropFirst(3).split(separator: " ").first == Substring(version) {
                section = []
            }
        } else {
            section?.append(line)
        }
    }
    let notes = section?.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return notes.isEmpty ? nil : notes
}

if publish && noSign {
    fail("--publish cannot be used with --no-sign.")
}
if notaryProfile != nil && noSign {
    fail("--notarize cannot be used with --no-sign.")
}

if !noSign {
    guard capture("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"])?.contains(identity) == true else {
        fail("Signing identity not found in keychain: \"\(identity)\".")
    }
}

let notes = changelog(for: version)
if publish {
    guard capture("/usr/bin/git", ["status", "--porcelain"]) == "" else {
        fail("Commit your changes first: a release is built from a clean commit.")
    }
    guard let remotes = capture("/usr/bin/git", ["branch", "-r", "--contains", "HEAD"]), !remotes.isEmpty else {
        fail("Push this commit first.")
    }
    guard notes != nil else {
        fail("spec/docs/08-changelog.md has no section \"## \(version)\". Add one: it becomes the release notes.")
    }
    guard capture("/usr/bin/env", ["gh", "release", "view", tag]) == nil else {
        fail("\(tag) is already released. Raise --version.")
    }
} else if notes == nil {
    print("Note: spec/docs/08-changelog.md has no section \"## \(version)\" yet; --publish will need one.")
}

// Build, sign, package, and optionally notarize via scripts/build-release.sh.
var buildArgs = [
    buildScript.path,
    "--version", version,
    "--build", buildNumber,
    "--bundle-id", bundleID,
    "--out", output.path,
]
if noSign {
    buildArgs.append("--no-sign")
} else {
    buildArgs.append(contentsOf: ["--identity", identity])
}
if let notaryProfile {
    buildArgs.append(contentsOf: ["--notarize", notaryProfile])
}

let status = run("/bin/bash", buildArgs)
guard status == 0 else {
    fail("Build pipeline failed (scripts/build-release.sh exit \(status)).")
}

// Sanity-check built app metadata and signature requirement.
guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
    fail("Built app signature failed verification.")
}
let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
guard plist?["CFBundleShortVersionString"] as? String == version else {
    fail("Built app version mismatch: expected \(version), got \(plist?["CFBundleShortVersionString"] as? String ?? "nil").")
}
guard plist?["CFBundleIdentifier"] as? String == bundleID else {
    fail("Built app bundle ID mismatch: expected \(bundleID), got \(plist?["CFBundleIdentifier"] as? String ?? "nil").")
}
if !noSign {
    let req = capture("/usr/bin/codesign", ["-d", "-r-", app.path]) ?? ""
    guard req.contains("identifier \"\(bundleID)\""), req.contains("subject.OU = \(teamID)") else {
        fail("Unexpected designated requirement on built app: \(req)")
    }
}

guard FileManager.default.fileExists(atPath: versionedDMG.path),
      FileManager.default.fileExists(atPath: latestDMG.path) else {
    fail("Expected DMG artifacts missing in \(output.path).")
}

guard publish, let notes else {
    print("\nReady: \(versionedDMG.path)")
    print("Stable alias: \(latestDMG.path)")
    if !noSign && notaryProfile == nil {
        print("Notarize: ./Release.command --notarize macdrive-notary")
    }
    print("Publish:  ./Release.command --publish" + (notaryProfile.map { " --notarize \($0)" } ?? ""))
    exit(0)
}

let notesFile = output.appendingPathComponent("notes.md")
try? notes.write(to: notesFile, atomically: true, encoding: .utf8)
let commit = capture("/usr/bin/git", ["rev-parse", "HEAD"]) ?? "HEAD"
let ghStatus = run("/usr/bin/env", [
    "gh", "release", "create", tag,
    versionedDMG.path,
    latestDMG.path,
    checksumFile.path,
    "--target", commit,
    "--latest",
    "--title", "island4mac \(version)",
    "--notes-file", notesFile.path,
])
guard ghStatus == 0 else {
    fail("gh release create failed (exit \(ghStatus)).")
}
print("\nPublished \(tag) with versioned DMG, island4mac.dmg alias, and SHA-256 checksum.")
