import AppKit

@main
struct AdobeCompositeRegistrationTests {
    @MainActor static func main() async throws {
        for text in ["", "quotes: \" and backslash: \\", "\r\n\t", "あいうえお 😀", "\"\nend tell\nerror \"injected\""] {
            let source = "return " + AdobeCompositeRegistration.literal(text)
            var error: NSDictionary?
            let result = NSAppleScript(source: source)!.executeAndReturnError(&error)
            precondition(error == nil, "AppleScript string must compile: \(String(describing: error))")
            precondition(result.stringValue == text, "JavaScript must survive outer AppleScript quoting unchanged")
        }
        let definition = try AdobeCompositeFont(name: "Blocked", japanese: "Japanese", latin: "Latin", numbers: "Latin")
        for replaceExisting in [false, true] {
            do {
                _ = try await AdobeCompositeRegistration.register(definition, target: .illustrator, replaceExisting: replaceExisting)
                preconditionFailure("Do not launch Illustrator or send Apple Events while the target is unavailable")
            } catch {
                precondition(error.localizedDescription == AdobeCompositeFont.availabilityMessage(for: .illustrator))
            }
        }
        print("PASS: native quoting and Illustrator registration/update gate; no Adobe app invoked")
    }
}
