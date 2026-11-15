// swiftc typecase/AdobeCompositeFont.swift Tests/AdobeCompositeFontTests.swift -o /tmp/typecase-adobe-tests
// /tmp/typecase-adobe-tests /tmp/typecase-adobe-fixtures
import Foundation

@main
struct AdobeCompositeFontTests {
    static func main() throws {
        for name in ["", "日本語", "bad/name", "bad:name", "bad name", "bad\nname", String(repeating: "a", count: 30)] {
            precondition(!AdobeCompositeFont.isValidName(name), name)
        }
        precondition(AdobeCompositeFont.isValidName(String(repeating: "a", count: 29)))
        precondition(AdobeCompositeFont.isValidName("TypeCase-123"))
        do {
            _ = try AdobeCompositeFont(name: "Safe", japanese: "Font/Injected", latin: "Latin", numbers: "Numbers")
            preconditionFailure("PostScript delimiters must not be accepted")
        } catch AdobeCompositeFont.ValidationError.invalidFontName {}
        precondition(AdobeCompositeFont.literal("\"\\\nあ\u{2028}😀") == "\"\\u0022\\u005c\\u000a\\u3042\\u2028\\ud83d\\ude00\"")
        precondition(AdobeCompositeFont.ranges { (0x30...0x39).contains($0.value) } == [0x30...0x39])
        precondition(AdobeCompositeFont.ranges { $0.value == 0 || $0.value == 0x301 }.isEmpty)

        let coverage = Foundation.CharacterSet(charactersIn: "ABDEF１２")
        precondition(AdobeCompositeFont.supportedRanges([0x41...0x46, 0xFF10...0xFF19], coverage: coverage)
                     == [0x41...0x42, 0x44...0x46, 0xFF11...0xFF12],
                     "Only supported glyphs may be exported, with gaps preserved and contiguous codes merged")
        precondition(AdobeCompositeFont.supportedRanges([0x41...0x46], coverage: Foundation.CharacterSet()).isEmpty)
        precondition(AdobeCompositeFont.supportedRanges([0xFFFF...0xFFFF], coverage: Foundation.CharacterSet(charactersIn: "\u{FFFF}")).count == 1)

        let base = try AdobeCompositeFont(name: "TypeCase-Test", japanese: "HiraKakuProN-W3", latin: "Helvetica", numbers: "Courier")
        let custom = try AdobeCompositeFont(name: "TypeCase-Test", japanese: "HiraKakuProN-W3", latin: "Helvetica", numbers: "Courier", customSets: [
            .init(name: "TypeCase-Symbols", font: "Times-Roman", ranges: [0x21...0x2F, 0x00A5...0x00A5])
        ])
        for automated in [false, true] {
            for replaceExisting in [false, true] {
                do {
                    _ = try custom.script(for: .illustrator, replaceExisting: replaceExisting, automated: automated)
                    preconditionFailure("Illustrator payload generation must be blocked for export, registration and updates")
                } catch AdobeCompositeFont.ValidationError.unavailableTarget {}
            }
        }
        let large = try AdobeCompositeFont(name: "TypeCase-Large", japanese: "HiraKakuProN-W3", latin: "Helvetica", numbers: "Courier", customSets: [
            .init(name: "Many-Ranges", font: "Helvetica", ranges: (0..<201).map { index in
                let code = UInt16(0x1000 + index * 2)
                return code...code
            })
        ])
        let largeText = String(decoding: large.illustratorData(), as: UTF8.self)
        precondition(largeText.contains("201 beginbfrange"))
        precondition(!largeText.contains("100 beginbfrange"))
        precondition(largeText.components(separatedBy: "beginbfrange").count - 1 == large.fonts.count - 1,
                     "Illustrator expects exactly one range block per non-base font, even beyond 100 ranges")
        let reference = try Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/AdobeCompositeLargeRanges.bin"))
        precondition(large.illustratorData() == reference,
                     "Large-range output must match the independently generated CompositeFontMaker fixture byte for byte")
        for (definition, count) in [(base, 6), (custom, 7)] {
            let data = definition.illustratorData()
            func word(_ offset: Int) -> Int { Int(data[offset]) * 256 + Int(data[offset + 1]) }
            func dword(_ offset: Int) -> Int { word(offset) * 65536 + word(offset + 2) }
            precondition(String(data: data.prefix(4), encoding: .ascii) == "typ1")
            precondition(word(4) == 4)
            var tables: [String: (offset: Int, length: Int)] = [:]
            for index in 0..<4 {
                let record = 12 + index * 16
                let tag = String(data: data[record..<(record + 4)], encoding: .ascii)!
                let offset = dword(record + 8), length = dword(record + 12)
                precondition(offset >= 76 && offset + length <= data.count)
                tables[tag] = (offset, length)
            }
            let sorted = tables.values.sorted { $0.offset < $1.offset }
            precondition(sorted.first!.offset == 76)
            for index in 1..<sorted.count {
                precondition(sorted[index - 1].offset + sorted[index - 1].length == sorted[index].offset)
            }
            precondition(sorted.last!.offset + sorted.last!.length == data.count)
            let cfma = tables["CFMA"]!.offset
            precondition(word(cfma + 8) == count)
            precondition(dword(cfma + 10 + count * 8) == 100 * 65536)
            let rlbl = tables["RLBL"]!.offset
            precondition(word(rlbl + 8) == count)
            let cid = tables["CID "]!
            precondition(dword(cid.offset + 8) == cid.length - 22)
            let postscript = String(data: data[(cid.offset + 22)..<(cid.offset + cid.length)], encoding: .ascii)!
            precondition(postscript.contains("/Courier-UniJIS-UTF16-H"))
            precondition(postscript.hasSuffix("%%EOF\r"))
            if count == 7 { precondition(postscript.contains("<0021> <002f> <0021>")) }
        }
        if CommandLine.arguments.count > 1 {
            let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try base.illustratorData().write(to: folder.appendingPathComponent("base.bin"))
            try custom.illustratorData().write(to: folder.appendingPathComponent("custom.bin"))
            for target in [AdobeCompositeFont.Target.indesign] {
                try custom.script(for: target).write(to: folder.appendingPathComponent(target.rawValue + ".jsx"), atomically: true, encoding: .utf8)
                try custom.script(for: target, automated: true).write(to: folder.appendingPathComponent(target.rawValue + "-automated.jsx"), atomically: true, encoding: .utf8)
                try custom.script(for: target, replaceExisting: true, automated: true).write(to: folder.appendingPathComponent(target.rawValue + "-update.jsx"), atomically: true, encoding: .utf8)
            }
        }
        print("PASS: Adobe composite names, escaping, character ranges, and binary table structure")
    }
}
