import Foundation

/// A private folder for one test, under `$TMPDIR/minibox-tests/`.
/// Several test runs may share one Mac. `scripts/test.sh` removes only folders here untouched for 3 hours.
enum TestScratchFolder {
    static let parent = FileManager.default.temporaryDirectory.appendingPathComponent("minibox-tests", isDirectory: true)

    static func make(_ prefix: String) -> URL {
        parent.appendingPathComponent("\(prefix).\(UUID().uuidString)", isDirectory: true)
    }
}
