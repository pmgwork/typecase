import AppKit
import Foundation

/// Sends only TypeCase's generated registration script to the selected Adobe
/// application. The Adobe process writes its own preferences, outside our sandbox.
@MainActor
enum AdobeCompositeRegistration {
    enum Result: Sendable { case registered, exists }
    private static let queue = DispatchQueue(label: "pmgwork.typecase.adobe-registration", qos: .userInitiated)

    static func register(_ definition: AdobeCompositeFont, target: AdobeCompositeFont.Target,
                         replaceExisting: Bool = false) async throws -> Result {
        if let message = AdobeCompositeFont.availabilityMessage(for: target) { throw Failure(message: message) }
        let bundleID = target == .illustrator ? "com.adobe.illustrator" : "com.adobe.InDesign"
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil else {
            throw Failure(message: String(localized: "The selected Adobe application is not installed."))
        }
        let javascript = try definition.script(for: target, replaceExisting: replaceExisting, automated: true)
        let command = target == .illustrator ? "do javascript" : "do script"
        let language = target == .indesign ? " language javascript" : ""
        let source = """
        with timeout of 120 seconds
            tell application id "\(bundleID)"
                \(command) \(literal(javascript))\(language)
            end tell
        end timeout
        """
        let response: String = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try execute(source)) }
                catch { continuation.resume(throwing: error) }
            }
        }
        switch response {
        case "TYPECASE_OK": return .registered
        case "TYPECASE_EXISTS": return .exists
        case let message where message.hasPrefix("TYPECASE_ERROR\n"):
            throw Failure(message: String(message.dropFirst("TYPECASE_ERROR\n".count)))
        default:
            throw Failure(message: String(localized: "Adobe returned an unexpected response. Check Adobe before retrying."))
        }
    }

    nonisolated private static func execute(_ source: String) throws -> String {
        var error: NSDictionary?
        let reply = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            let code = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            if code == -1743 {
                throw Failure(message: String(localized: "Allow TypeCase to control Adobe in System Settings > Privacy & Security > Automation, then try again."))
            }
            if code == -1712 {
                throw Failure(message: String(localized: "Adobe did not respond in time. Check Adobe before retrying; registration may already have finished."))
            }
            throw Failure(message: error[NSAppleScript.errorMessage] as? String
                          ?? String(localized: "The composite font could not be registered:"))
        }
        return reply?.stringValue ?? ""
    }

    // AppleScript string escaping is separate from the JavaScript escaping in
    // AdobeCompositeFont: the generated script is data in this outer language.
    nonisolated static func literal(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    nonisolated private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
