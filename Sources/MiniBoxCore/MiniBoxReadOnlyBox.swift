import Foundation

/// A cage made by macOS for a program that only reads. An instruction to a model can be ignored; a refusal of macOS cannot.
/// Inside it, the program reads the allowed folders and its own files, writes only in its own folder, and talks only to one
/// port, the one of the private AI. It starts no other program than the named ones.
package struct MiniBoxReadOnlyBox: Equatable, Sendable {
    package var folders: [URL]
    package var files: [URL] = []
    /// Settings and temporary files of the program.
    package var own: URL
    /// Where the program itself is installed, to read.
    package var installs: [URL] = []
    package var programs: [URL]
    /// The address of the private AI.
    package var endpoint: URL?

    package init(folders: [URL], files: [URL] = [], own: URL, installs: [URL] = [], programs: [URL], endpoint: URL? = nil) {
        self.folders = folders
        self.files = files
        self.own = own
        self.installs = installs
        self.programs = programs
        self.endpoint = endpoint
    }

    /// Files with keys and passwords, also inside an allowed folder. The rules of the cage and of the app are these same ones.
    private static let secrets = [
        #"/\.env[^/]*$"#, #"/\.(netrc|npmrc|pypirc|pgpass|git-credentials)$"#, #"/id_(rsa|dsa|ecdsa|ed25519)[^/]*$"#,
        #"\.(pem|key|p8|p12|pfx|jks|keystore|keychain|keychain-db|tfstate|ovpn|kdbx)$"#,
        #"/(credentials|secrets?|service-account[^/]*)\.(json|ya?ml|toml|txt|plist)$"#, #"/\.(ssh|gnupg|aws|git)(/|$)"#,
    ]

    package static func isSecret(_ file: URL) -> Bool {
        let path = file.path.lowercased()
        return secrets.contains { path.range(of: $0, options: .regularExpression) != nil }
    }

    /// The language of the cage has no switch for capitals.
    private static func anyCase(_ pattern: String) -> String {
        pattern.map { $0.isLetter ? "[\($0)\($0.uppercased())]" : String($0) }.joined()
    }

    /// The rules in the language of `sandbox-exec`. Paths are real ones: macOS compares after it follows the links.
    package var rules: String {
        func quoted(_ url: URL) -> String {
            "\"" + Self.real(url).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        // The folders above an allowed one can be listed by name, so that a program can walk down to it. Nothing in them can be read.
        let above = Set((folders + files + installs + [own]).flatMap { url -> [String] in
            var all: [String] = [], at = URL(filePath: Self.real(url)).deletingLastPathComponent()
            while at.path != "/" { all.append(at.path); at.deleteLastPathComponent() }
            return all
        }).sorted().map { "(literal \(quoted(URL(filePath: $0))))" }
        var lines = [
            "(version 1)", "(allow default)",
            "(deny file-write*)", "(allow file-write* (subpath \(quoted(own))) (literal \"/dev/null\") (literal \"/dev/tty\") (literal \"/dev/dtracehelper\"))",
            "(deny file-read-data \(["/Users", "/Volumes", "/private/tmp", "/private/var/folders", "/private/var/root", "/Library/Keychains"].map { "(subpath \"\($0)\")" }.joined(separator: " ")))",
            "(allow file-read-data \(((folders + installs + [own]).map { "(subpath \(quoted($0)))" } + files.map { "(literal \(quoted($0)))" } + above).joined(separator: " ")))",
            "(deny file-read-data \(Self.secrets.map { "(regex #\"\(Self.anyCase($0))\")" }.joined(separator: " ")))",
            "(deny process-exec*)", "(allow process-exec* \(programs.map { "(literal \(quoted($0)))" }.joined(separator: " ")))",
            "(deny appleevent-send)", "(deny network*)",
        ]
        if let endpoint, let host = endpoint.host() {
            // The language knows only "localhost" or any host, so another computer is limited by its port.
            let isHere = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
            lines.append("(allow network-outbound (remote ip \"\(isHere ? "localhost" : "*"):\(endpoint.port ?? (endpoint.scheme == "https" ? 443 : 80))\"))")
        }
        return lines.joined(separator: "\n")
    }

    static func real(_ url: URL) -> String {
        guard let path = realpath(url.path, nil) else { return url.path }
        defer { free(path) }
        return String(cString: path)
    }

    /// The program and its arguments, to be started inside the cage.
    package func command(_ program: String, _ arguments: [String]) -> (binary: String, arguments: [String]) {
        ("/usr/bin/sandbox-exec", ["-p", rules, program] + arguments)
    }

    /// Whether the cage lets this file be read. The app asks before it shows or trusts a file that the agent named.
    package func allows(_ file: URL) -> Bool {
        let path = Self.real(file)
        guard !Self.isSecret(URL(filePath: path)) else { return false }
        return files.contains { Self.real($0) == path } || folders.contains { path.hasPrefix(Self.real($0) + "/") }
    }
}
