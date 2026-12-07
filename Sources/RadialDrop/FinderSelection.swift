import Foundation

/// Asks Finder (via AppleScript) which files are selected.
/// The first time, macOS asks the user to allow RadialDrop to control Finder.
enum FinderSelection {
    private static let script = """
    tell application "Finder"
        set output to ""
        repeat with anItem in (get selection)
            set output to output & POSIX path of (anItem as alias) & linefeed
        end repeat
        return output
    end tell
    """

    static func urls() throws -> [URL] {
        var error: NSDictionary?
        let result = NSAppleScript(source: script)?.executeAndReturnError(&error)

        if let error {
            if error[NSAppleScript.errorNumber] as? Int == -1743 {
                throw ToolError("Allow Finder control in System Settings › Privacy › Automation")
            }
            throw ToolError(error[NSAppleScript.errorMessage] as? String ?? "Couldn't read the Finder selection")
        }
        return (result?.stringValue ?? "")
            .split(separator: "\n")
            .map { URL(fileURLWithPath: String($0)) }
    }
}
