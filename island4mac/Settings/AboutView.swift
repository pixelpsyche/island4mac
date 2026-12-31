import SwiftUI

struct AboutView: View {
    @Environment(\.openURL) private var openURL
    @ObservedObject private var updates = UpdateStore.shared
    @ObservedObject private var settings = SettingsDefaults.shared

    private let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0.0"
    private let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"

    var body: some View {
        SettingsForm {
            Section {
                HStack(spacing: 12) {
                    if let icon = NSImage(named: "AppIcon") {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 48, height: 48)
                    } else {
                        Image(systemName: "app.fill")
                            .resizable()
                            .frame(width: 48, height: 48)
                            .foregroundStyle(Color.accentColor)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("island4mac")
                            .font(.title3.weight(.semibold))
                        SettingsNote("Version \(appVersion) (\(buildNumber))")
                    }
                }
            }

            updateSection

            Section(header: Text("Info")) {
                LabeledContent("Developer") { link("Pixel Psyche LLC", to: Self.developerURL) }
                LabeledContent("Based on") { link("boring.notch", to: Self.boringNotchURL) }
                LabeledContent("macOS", value: ProcessInfo.processInfo.operatingSystemVersionString)
            }

            Section {
                link("GitHub repository", to: Self.repositoryURL)
                link("Releases", to: Self.repositoryURL.appending(path: "releases"))
                link("Plugins", to: Self.pluginsURL)
                link("Report an issue", to: Self.repositoryURL.appending(path: "issues"))
            } header: {
                Text("Links")
            } footer: {
                SettingsNote("© 2026 Pixel Psyche LLC · GPL-3.0")
            }
        }
    }

    // MARK: - Software Update

    private var updateSection: some View {
        Section {
            updateStatusRow

            ToggleSettingsRow(
                key: SettingsDefaults.automaticallyCheckForUpdates,
                title: "Automatically check for updates",
                help: "Check GitHub Releases on launch and periodically in the background using ETag caching"
            )

            ToggleSettingsRow(
                key: SettingsDefaults.automaticallyInstallUpdates,
                title: "Automatically download and install updates",
                help: "Download, verify SHA-256 and Developer ID signature, install, and relaunch automatically when a new release is published"
            )
            .disabled(!settings.get(SettingsDefaults.automaticallyCheckForUpdates))
        } header: {
            Text("Software Update")
        } footer: {
            SettingsNote("Updates are fetched from GitHub Releases and verified against Pixel Psyche LLC's Developer ID signature before installing.")
        }
    }

    @ViewBuilder
    private var updateStatusRow: some View {
        switch updates.state {
        case .idle:
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Check GitHub Releases for updates")
                    if let checked = updates.lastCheckedAt {
                        SettingsNote("Last checked \(checked.formatted(.relative(presentation: .named)))")
                    }
                }
                Spacer()
                Button("Check Now") {
                    Task { await updates.checkNow(userInitiated: true) }
                }
            }

        case .checking:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking GitHub Releases…")
                    .foregroundStyle(.secondary)
                Spacer()
            }

        case .upToDate(let checkedAt):
            StatusSettingsRow(
                title: "island4mac is up to date",
                isOK: true,
                note: "Version \(appVersion) · Checked \(checkedAt.formatted(.relative(presentation: .named)))"
            ) {
                Button("Check Now") {
                    Task { await updates.checkNow(userInitiated: true) }
                }
            }

        case .available(let release):
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("island4mac \(release.version) is available")
                            .fontWeight(.medium)
                        if let published = release.publishedAt {
                            SettingsNote("Released \(published.formatted(date: .abbreviated, time: .omitted)) · Settings and permissions stay intact")
                        } else {
                            SettingsNote("Settings, plugins, and permissions stay intact")
                        }
                    }
                    Spacer()
                }

                if let notes = release.notes, !notes.isEmpty {
                    ScrollView {
                        Text(notes)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 110)
                    .padding(8)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }

                HStack(spacing: 8) {
                    #if DEBUG
                    Button("Open Release on GitHub") { openURL(release.page) }
                        .buttonStyle(.borderedProminent)
                    SettingsNote("Debug builds aren't replaced in place")
                    #else
                    Button("Install and Relaunch") {
                        updates.installAndRelaunch(release)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Release Notes") { openURL(release.page) }
                    Spacer()
                    Button("Skip This Version") {
                        updates.skipVersion(release.version)
                    }
                    #endif
                }
            }
            .padding(.vertical, 2)

        case .downloading(let release, let progress):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if let progress {
                        Text("Downloading island4mac \(release.version) (\(Int((progress * 100).rounded()))%)…")
                    } else {
                        Text("Downloading island4mac \(release.version)…")
                    }
                    Spacer()
                    Button("Cancel") { updates.cancelInstall() }
                }
                if let progress {
                    ProgressView(value: progress, total: 1.0)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
            .padding(.vertical, 2)

        case .verifying(let release):
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verifying island4mac \(release.version)…")
                    SettingsNote("Checking SHA-256 checksum and Developer ID signature")
                }
                Spacer()
                Button("Cancel") { updates.cancelInstall() }
            }

        case .installing(let release):
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Installing island4mac \(release.version)…")
                    SettingsNote("Replacing app bundle and relaunching")
                }
                Spacer()
            }

        case .failed(let message, let release):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(release.map { "Couldn't install island4mac \($0.version)" } ?? "Update check failed")
                            .fontWeight(.medium)
                        SettingsNote(message, color: .secondary)
                    }
                }
                HStack(spacing: 8) {
                    if let release {
                        Button("Retry") { updates.installAndRelaunch(release) }
                            .buttonStyle(.borderedProminent)
                        Button("Open Download Page") { openURL(release.page) }
                    } else {
                        Button("Try Again") {
                            Task { await updates.checkNow(userInitiated: true) }
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private static let developerURL = URL(string: "https://github.com/pixelpsyche")!
    private static let repositoryURL = URL(string: "https://github.com/pixelpsyche/island4mac")!
    private static let pluginsURL = URL(string: "https://github.com/pixelpsyche/island4mac/tree/main/plugins")!
    /// The window physics, drag detection and now-playing approach come from there
    private static let boringNotchURL = URL(string: "https://github.com/TheBoredTeam/boring.notch")!

    private func link(_ title: String, to url: URL) -> some View {
        Button(title) { openURL(url) }
            .buttonStyle(.link)
    }
}
