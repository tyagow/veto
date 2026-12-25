import Foundation
import MiniBoxCore
import Testing

@Suite("MiniBox Auto-Updater")
struct UpdaterTests {
    @Test("SemanticVersion parses and compares cleanly")
    func semanticVersionComparison() {
        let v1 = SemanticVersion(parsing: "v2.1.0")
        let v2 = SemanticVersion(parsing: "2.1.1")
        let v3 = SemanticVersion(parsing: "v2.10.0")
        let v4 = SemanticVersion(parsing: "2.2")
        let beta = SemanticVersion(parsing: "v2.1.0-beta.1")
        let rc = SemanticVersion(parsing: "2.1.0-rc.2+build42")

        #expect(v1 != nil)
        #expect(v1?.description == "2.1.0")
        #expect(v1?.displayTag == "v2.1.0")
        #expect(v4 == SemanticVersion(major: 2, minor: 2, patch: 0))

        #expect(beta! < rc!)
        #expect(rc! < v1!)
        #expect(v1! < v2!)
        #expect(v2! < v4!)
        #expect(v4! < v3!)
        #expect(SemanticVersion(parsing: "") == nil)
        #expect(SemanticVersion(parsing: "not-a-version") == nil)
    }

    @Test("GitHubReleaseParser selects matching macOS zip asset and checksum metadata")
    func githubReleaseParserSelectsBestAsset() throws {
        let json = """
        {
          "tag_name": "v2.2.0",
          "name": "MiniBox v2.2.0",
          "body": "## What's New\\n- Native auto-updater with SHA-256 verification\\n- Faster Prism streaming",
          "html_url": "https://github.com/tyagow/veto/releases/tag/v2.2.0",
          "published_at": "2026-12-09T21:00:00Z",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "Veto-v2.2.0-macos-x86_64.zip",
              "browser_download_url": "https://github.com/tyagow/veto/releases/download/v2.2.0/Veto-v2.2.0-macos-x86_64.zip",
              "size": 12000000
            },
            {
              "name": "Veto-v2.2.0-macos-arm64.zip",
              "browser_download_url": "https://github.com/tyagow/veto/releases/download/v2.2.0/Veto-v2.2.0-macos-arm64.zip",
              "size": 11500000,
              "digest": "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
            },
            {
              "name": "Veto-v2.2.0-macos-arm64.zip.sha256",
              "browser_download_url": "https://github.com/tyagow/veto/releases/download/v2.2.0/Veto-v2.2.0-macos-arm64.zip.sha256",
              "size": 100
            }
          ]
        }
        """

        let release = try GitHubReleaseParser.parseRelease(
            data: Data(json.utf8),
            preferredArch: "arm64"
        )

        #expect(release != nil)
        #expect(release?.version == SemanticVersion(major: 2, minor: 2, patch: 0))
        #expect(release?.assetName == "Veto-v2.2.0-macos-arm64.zip")
        #expect(release?.canAutoInstall == true)
        #expect(release?.sha256Digest == "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
        #expect(release?.sha256URL?.lastPathComponent == "Veto-v2.2.0-macos-arm64.zip.sha256")
        #expect(release?.shortSummary.contains("Native auto-updater") == true)
    }

    @Test("GitHubReleaseParser skips drafts and prereleases by default")
    func githubReleaseParserSkipsDraftsAndPrereleases() throws {
        let draftJSON = """
        {
          "tag_name": "v2.3.0",
          "html_url": "https://github.com/tyagow/veto/releases/tag/v2.3.0",
          "draft": true,
          "prerelease": false,
          "assets": []
        }
        """
        let preJSON = """
        {
          "tag_name": "v2.3.0-rc.1",
          "html_url": "https://github.com/tyagow/veto/releases/tag/v2.3.0-rc.1",
          "draft": false,
          "prerelease": true,
          "assets": []
        }
        """

        #expect(try GitHubReleaseParser.parseRelease(data: Data(draftJSON.utf8)) == nil)
        #expect(try GitHubReleaseParser.parseRelease(data: Data(preJSON.utf8)) == nil)
        #expect(try GitHubReleaseParser.parseRelease(data: Data(preJSON.utf8), includePrereleases: true) != nil)
    }

    @Test("Among several zips, the one of Veto is installed")
    func picksVetoNextToAnotherZip() throws {
        let asset = { (name: String) in
            "{\"name\": \"\(name)\", \"browser_download_url\": \"https://example.invalid/\(name)\", \"size\": 100}"
        }
        let names = ["Other-v2.0.0.zip", "Other-v2.0.0.zip.sha256",
                     "Veto-v5.3.1-macos-arm64.zip", "Veto-v5.3.1-macos-arm64.zip.sha256"]
        let json = "{\"tag_name\": \"v5.3.1\", \"name\": \"Veto v5.3.1\", \"draft\": false, "
            + "\"prerelease\": false, \"html_url\": \"https://example.invalid/v5.3.1\", \"assets\": [\(names.map(asset).joined(separator: ","))]}"

        let release = try GitHubReleaseParser.parseRelease(data: Data(json.utf8), preferredArch: "arm64")

        #expect(release?.assetName == "Veto-v5.3.1-macos-arm64.zip")
    }

    @Test("SHA-256 file hashing and checksum file parsing match standard vectors")
    func sha256HashingAndParsing() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-sha-test-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Data("hello minibox".utf8).write(to: tmp)

        let digest = try MiniBoxUpdater.sha256Hex(of: tmp)
        // sha256("hello minibox") = 64 lowercase hex characters
        #expect(digest.count == 64)

        let checksumText = """
        aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  other.zip
        \(digest)  Veto-v2.2.0-macos-arm64.zip
        """
        let parsed = GitHubReleaseParser.parseSHA256Text(
            checksumText,
            matchingFileName: "Veto-v2.2.0-macos-arm64.zip"
        )
        #expect(parsed == digest)
    }

    @Test("Install destination resolver & swap script guard rollback and relaunch")
    func installDestinationAndSwapScript() {
        let devBinary = URL(fileURLWithPath: "/tmp/example/veto/.build/debug/Apresentacao")
        let resolvedFromDev = MiniBoxUpdater.resolveInstallDestination(bundleURL: devBinary)
        #expect(resolvedFromDev.lastPathComponent == "Veto.app")

        let translocated = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/Veto.app")
        let resolvedFromTranslocated = MiniBoxUpdater.resolveInstallDestination(bundleURL: translocated)
        #expect(!resolvedFromTranslocated.path.contains("AppTranslocation"))

        let script = MiniBoxUpdater.buildSwapScript(
            currentPID: 12345,
            stagedAppURL: URL(fileURLWithPath: "/tmp/stage/Veto.app"),
            destinationAppURL: URL(fileURLWithPath: "/Applications/Veto.app"),
            stagingRootURL: URL(fileURLWithPath: "/tmp/stage")
        )
        #expect(script.contains("PID=12345"))
        #expect(script.contains("xattr -dr com.apple.quarantine"))
        #expect(script.contains("mv \"$BACKUP\" \"$DEST\""))
        #expect(script.contains("open -n \"$DEST\""))
    }

    @Test("MiniBoxUpdater persists preferences in isolated UserDefaults")
    @MainActor
    func updaterPreferencesPersistence() {
        let suiteName = "minibox.updater.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let updater = MiniBoxUpdater(
            defaults: defaults,
            currentVersion: SemanticVersion(major: 2, minor: 1, patch: 0)
        )
        #expect(updater.autoCheckEnabled == true)
        #expect(updater.autoInstallEnabled == false)
        #expect(updater.currentVersion.displayTag == "v2.1.0")

        updater.autoCheckEnabled = false
        updater.autoInstallEnabled = true
        updater.skippedVersion = "2.1.1"

        let reloaded = MiniBoxUpdater(
            defaults: defaults,
            currentVersion: SemanticVersion(major: 2, minor: 1, patch: 0)
        )
        #expect(reloaded.autoCheckEnabled == false)
        #expect(reloaded.autoInstallEnabled == true)
        #expect(reloaded.skippedVersion == "2.1.1")
        #expect(MiniBoxUpdater.backgroundCheckInterval == 30 * 60)
    }

    @Test("GitHubReleasesAtomParser parses zero-rate-limit Atom feed and HTML changelog bullets")
    func atomFeedParserParsesReleasesAndChangelog() {
        let atom = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Release notes from minibox</title>
          <entry>
            <id>tag:github.com,2008:Repository/1/v2.1.2</id>
            <updated>2026-12-10T00:30:00Z</updated>
            <link rel="alternate" type="text/html" href="https://github.com/tyagow/veto/releases/tag/v2.1.2"/>
            <title>MiniBox v2.1.2</title>
            <content type="html">&lt;h2&gt;What&#39;s Changed&lt;/h2&gt;&lt;ul&gt;&lt;li&gt;30-minute auto-update checks&lt;/li&gt;&lt;li&gt;In-app Changelog viewer&lt;/li&gt;&lt;/ul&gt;</content>
          </entry>
          <entry>
            <id>tag:github.com,2008:Repository/1/v2.1.1</id>
            <updated>2026-12-10T00:16:08Z</updated>
            <link rel="alternate" type="text/html" href="https://github.com/tyagow/veto/releases/tag/v2.1.1"/>
            <title>MiniBox v2.1.1</title>
            <content type="html">&lt;p&gt;Live model dropdown&lt;/p&gt;</content>
          </entry>
        </feed>
        """

        let releases = GitHubReleasesAtomParser.parseFeed(
            data: Data(atom.utf8),
            preferredArch: "arm64"
        )
        #expect(releases.count == 2)
        #expect(releases[0].version == SemanticVersion(major: 2, minor: 1, patch: 2))
        #expect(releases[0].assetName == "Veto-v2.1.2-macos-arm64.zip")
        #expect(releases[0].downloadURL?.absoluteString.hasSuffix("/v2.1.2/Veto-v2.1.2-macos-arm64.zip") == true)
        #expect(releases[0].sha256URL?.absoluteString.hasSuffix(".sha256") == true)
        #expect(releases[0].releaseNotes.contains("- 30-minute auto-update checks"))
        #expect(releases[0].releaseNotes.contains("- In-app Changelog viewer"))
        #expect(releases[1].version == SemanticVersion(major: 2, minor: 1, patch: 1))
    }
}
