import Foundation

/// Adobe's composite-font definition refers to existing faces; it contains no
/// font outlines. The binary layout is adapted from CompositeFontMaker by
/// Masahiro Takano (MIT); see THIRD_PARTY_NOTICES.md and the exported notice.
nonisolated struct AdobeCompositeFont {
    enum Target: String, CaseIterable, Identifiable {
        case illustrator, indesign
        var id: Self { self }
        var title: String { self == .illustrator ? "Illustrator" : "InDesign" }
    }
    // Native loading and delayed responses did not establish restart safety:
    // the filtered definition still reproduced a CoolType hang on a later launch.
    static func availabilityMessage(for target: Target) -> String? {
        target == .illustrator
            ? String(localized: "Illustrator export is unavailable while a startup freeze caused by generated composite fonts is being investigated.")
            : nil
    }

    struct CharacterSet {
        let name: String
        let font: String
        let ranges: [ClosedRange<UInt16>]

        var characters: String {
            String(String.UnicodeScalarView(ranges.flatMap { range in
                range.compactMap { Unicode.Scalar(UInt32($0)) }
            }))
        }
    }

    enum ValidationError: Error { case invalidName, invalidFontName, unavailableTarget }

    let name: String
    /// Kanji, kana, punctuation, symbols, alphabetic, numerals, then custom sets.
    let fonts: [String]
    let customSets: [CharacterSet]

    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 29 && name.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45
        }
    }

    init(name: String, japanese: String, latin: String, numbers: String, customSets: [CharacterSet] = []) throws {
        guard Self.isValidName(name) else { throw ValidationError.invalidName }
        let fonts = [japanese, japanese, japanese, japanese, latin, numbers] + customSets.map(\.font)
        guard fonts.allSatisfy({ font in
            !font.isEmpty && font.utf8.count <= 127 && font.utf8.allSatisfy {
                (33...126).contains($0) && !Array("()<>[]{}/%".utf8).contains($0)
            }
        }) else { throw ValidationError.invalidFontName }
        self.name = name
        self.fonts = fonts
        self.customSets = customSets
    }

    /// Compress assigned BMP characters into ranges for Adobe's custom sets.
    /// Combining marks are left to Adobe's text shaping.
    static func ranges(where includes: (Unicode.Scalar) -> Bool) -> [ClosedRange<UInt16>] {
        var result: [ClosedRange<UInt16>] = []
        for value in UInt32(0)...0xFFFF {
            guard let scalar = Unicode.Scalar(value) else { continue }
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .unassigned, .nonspacingMark, .spacingMark, .enclosingMark:
                continue
            default: break
            }
            guard includes(scalar) else { continue }
            let code = UInt16(value)
            if let last = result.last, UInt32(last.upperBound) + 1 == value {
                result[result.count - 1] = last.lowerBound...code
            } else {
                result.append(code...code)
            }
        }
        return result
    }

    /// A composite should only map characters the chosen face actually owns.
    /// Broad Unicode script ranges include thousands of absent glyphs; Adobe's
    /// native composite reader can stall while trying to resolve those mappings.
    static func supportedRanges(_ ranges: [ClosedRange<UInt16>], coverage: Foundation.CharacterSet) -> [ClosedRange<UInt16>] {
        var result: [ClosedRange<UInt16>] = []
        for range in ranges {
            for code in range {
                guard let scalar = Unicode.Scalar(UInt32(code)), coverage.contains(scalar) else { continue }
                if let last = result.last, last.upperBound < UInt16.max, last.upperBound + 1 == code {
                    result[result.count - 1] = last.lowerBound...code
                } else { result.append(code...code) }
            }
        }
        return result
    }

    func illustratorData() -> Data {
        let internalName = "ATC-" + Data(name.utf8).hex
        let cmapNames = fonts.map { $0 + "-UniJIS-UTF16-H" }
        var lines = ["%!PS-Adobe-3.0 Resource-Font", "%ADOResourceSubCategory: RearrangedFont",
                     "%%DocumentNeededResources: ProcSet CIDInit"]
        lines += cmapNames.map { "%%+ Font " + $0 }
        lines += ["%%IncludeResource: ProcSet CIDInit"]
        lines += cmapNames.map { "%%IncludeResource: font " + $0 }
        lines += ["%%BeginResource: Font " + internalName, "%%Version: 1", "/CIDInit /ProcSet findresource begin"]
        let startPosition = lines.joined(separator: "\r").utf8.count + 1
        lines += ["%ADOStartRearrangedFont", "/" + internalName, "["]
        lines += cmapNames.map { "/" + $0 }
        lines += ["] beginrearrangedfont"]
        for index in 1..<fonts.count {
            let ranges = index < 6 ? Self.standardRanges[index] : customSets[index - 6].ranges
            lines += ["\(index) beginusematrix [1.000000 0 0 1.000000 0 0.000000] endusematrix",
                      "\(index) usefont"]
            // Illustrator's rearranged-font reader expects one range block
            // per usefont, matching RLBL's range count and the reference writer.
            // Do not split this as if it were a standalone CMap.
            lines += ["\(ranges.count) beginbfrange"]
            lines += ranges.map { range in
                let low = String(format: "%04x", Int(range.lowerBound))
                let high = String(format: "%04x", Int(range.upperBound))
                return "<\(low)> <\(high)> <\(low)> "
            }
            lines += ["endbfrange"]
        }
        lines += ["endrearrangedfont", "end", "%%EndResource", "%%EOF", ""]
        let postscript = Data(lines.joined(separator: "\r").utf8)
        var cid = Data()
        cid.words([1, 0, 1, 0x247])
        cid.dword(postscript.count)
        cid.dword(postscript.count - startPosition - 6)
        cid.words([0, 0, 0])
        cid.append(postscript)

        var cfma = Data()
        cfma.words([1, 1, 1, 0, fonts.count])
        let ones = fonts.count == 6 ? 16 : 8
        cfma.words((0..<(fonts.count * 4)).map { $0 < ones ? 1 : 0 })
        for _ in 0..<(fonts.count * 3) { cfma.dword(100 * 65536) }

        var rlbl = Self.standardLabels
        if !customSets.isEmpty {
            let offset = Int(rlbl[10]) * 256 + Int(rlbl[11])
            var records = rlbl.subdata(in: 12..<offset)
            var labels = rlbl.subdata(in: offset..<(rlbl.count - 1))
            for set in customSets {
                let label = Data(set.name.utf8)
                records.words([0, 1, set.ranges.count, 0, 0, labels.count, 3, label.count, labels.count])
                for range in set.ranges {
                    records.words([Int(range.lowerBound), Int(range.upperBound), Int(range.lowerBound)])
                }
                labels.append(label)
            }
            rlbl = Data()
            rlbl.words([1, 0, 0, 0, fonts.count, 12 + records.count])
            rlbl.append(records)
            rlbl.append(labels)
            rlbl.append(0)
        }

        var names = Data()
        let length = internalName.utf8.count
        names.words([0, 4, 54,
                     1, 0, 0, 1, length, 0,
                     1, 1, 11, 2, 0, length,
                     1, 0, 0, 6, length, length,
                     1, 1, 11, 1, name.utf8.count, length * 2])
        names.append(Data((internalName + internalName + name).utf8))

        let tables = [("CID ", cid), ("CFMA", cfma), ("RLBL", rlbl), ("name", names)]
        var offsets: [String: Int] = [:]
        var offset = 76
        for (tag, data) in tables { offsets[tag] = offset; offset += data.count }
        var result = Data("typ1".utf8)
        result.words([4, 0x80, 3, 0x70])
        for (tag, data) in tables.sorted(by: { $0.0 < $1.0 }) {
            result.append(Data(tag.utf8))
            result.dword(0xaf64c0a8)
            result.dword(offsets[tag]!)
            result.dword(data.count)
        }
        for (_, data) in tables { result.append(data) }
        return result
    }

    /// ASCII-only strings also work in ExtendScript without relying on its
    /// legacy text encoding or JSON support.
    static func literal(_ string: String) -> String {
        "\"" + string.utf16.map { unit in
            (32...126).contains(unit) && unit != 34 && unit != 92
                ? String(Unicode.Scalar(UInt32(unit))!)
                : String(format: "\\u%04x", Int(unit))
        }.joined() + "\""
    }

    func script(for target: Target, replaceExisting: Bool = false, automated: Bool = false) throws -> String {
        guard Self.availabilityMessage(for: target) == nil else { throw ValidationError.unavailableTarget }
        let missing = Self.literal(String(localized: "Activate these fonts in Adobe before registering the composite font:"))
        let exists = Self.literal(String(localized: "A composite font with this name already exists. Export again with a different name."))
        let failed = Self.literal(String(localized: "The composite font could not be registered:"))
        let fontArray = "[" + fonts.map(Self.literal).joined(separator: ",") + "]"
        let body: String
        switch target {
        case .illustrator:
            let hex = illustratorData().hex
            let chunks = stride(from: 0, to: hex.count, by: 120).map { offset in
                let start = hex.index(hex.startIndex, offsetBy: offset)
                let end = hex.index(start, offsetBy: min(120, hex.count - offset))
                return Self.literal(String(hex[start..<end]))
            }.joined(separator: " +\n")
            body = """
            function hasMissing(name) {
                for (var j = 0; j < missing.length; j++) {
                    if (missing[j] === name) return true;
                }
                return false;
            }
            var missing = [];
            for (var i = 0; i < fonts.length; i++) {
                try { app.textFonts.getByName(fonts[i]); }
                catch (_) { if (!hasMissing(fonts[i])) missing.push(fonts[i]); }
            }
            if (missing.length) throw new Error(\(missing) + "\\n" + missing.join("\\n"));
            var root = new Folder(Folder.userData.fsName + "/Adobe/Adobe Illustrator " + parseInt(app.version, 10) + "/" + app.locale);
            function ensureFolder(folder) {
                if (folder.exists) return;
                if (!folder.parent.exists) ensureFolder(folder.parent);
                if (!folder.create()) throw new Error(folder.fsName);
            }
            var folder = new Folder(root.fsName + "/" + (app.locale.indexOf("ja") === 0 ? \(Self.literal("合成フォント")) : "Composite Fonts"));
            var alternate = new Folder(root.fsName + "/" + (app.locale.indexOf("ja") === 0 ? "Composite Fonts" : \(Self.literal("合成フォント"))));
            if (!folder.exists && alternate.exists) folder = alternate;
            var destination = new File(folder.fsName + "/" + name);
            if (destination.exists && !replaceExisting) throw new Error("TYPECASE_EXISTS");
            ensureFolder(folder);
            var backup = new File(folder.fsName + "/" + name + ".typecase-backup");
            if (backup.exists) throw new Error(backup.fsName);
            var temporary = new File(folder.fsName + "/" + name + ".typecase-tmp");
            if (temporary.exists) throw new Error(temporary.fsName);
            var hex = \(chunks);
            var binary = "";
            for (var b = 0; b < hex.length; b += 2) binary += String.fromCharCode(parseInt(hex.substr(b, 2), 16));
            temporary.encoding = "BINARY";
            try {
                if (!temporary.open("w")) throw new Error(temporary.error);
                var written = temporary.write(binary);
                var closed = temporary.close();
                if (!written || !closed || temporary.length !== binary.length) throw new Error(temporary.error || "Incomplete write");
                if (destination.exists && !replaceExisting) throw new Error("TYPECASE_EXISTS");
                var backedUp = false;
                if (destination.exists) {
                    if (!destination.rename(name + ".typecase-backup")) throw new Error(destination.error);
                    backedUp = true;
                }
                if (!temporary.rename(name)) {
                    if (backedUp && !backup.rename(name)) throw new Error("Could not restore: " + backup.fsName);
                    throw new Error(temporary.error);
                }
                if (backedUp) backup.remove();
            } catch (writeError) {
                try { temporary.close(); } catch (_) {}
                if (temporary.exists) temporary.remove();
                throw writeError;
            }
            if (!automated) alert(\(Self.literal(String(localized: "The composite font is registered. Restart Illustrator to select it from the font menu."))));
            """
        case .indesign:
            let sets = customSets.map { set in
                "{name:" + Self.literal(set.name) + ",characters:" + Self.literal(set.characters) + "}"
            }.joined(separator: ",\n")
            body = """
            var available = app.fonts.everyItem().postscriptName;
            function hasMissing(name) {
                for (var j = 0; j < missing.length; j++) {
                    if (missing[j] === name) return true;
                }
                return false;
            }
            var resolved = [], missing = [];
            for (var i = 0; i < fonts.length; i++) {
                var found = null;
                for (var k = 0; k < available.length; k++) {
                    if (available[k] === fonts[i] && app.fonts[k].status === FontStatus.INSTALLED) { found = app.fonts[k]; break; }
                }
                resolved.push(found);
                if (!found && !hasMissing(fonts[i])) missing.push(fonts[i]);
            }
            if (missing.length) throw new Error(\(missing) + "\\n" + missing.join("\\n"));
            var existing = app.compositeFonts.itemByName(name);
            if (existing.isValid && !replaceExisting) throw new Error("TYPECASE_EXISTS");
            var custom = [\(sets)];
            var updating = existing.isValid;
            var composite = updating ? existing : app.compositeFonts.add({name: name});
            // Preserve the composite's identity so documents keep referring to it.
            var original = [];
            function properties(entry, index) {
                var value = {appliedFont: entry.appliedFont, fontStyle: entry.fontStyle};
                // Adobe makes the base entry's size read-only.
                if (index > 0) {
                    value.relativeSize = entry.relativeSize; value.horizontalScale = entry.horizontalScale;
                    value.verticalScale = entry.verticalScale; value.baselineShift = entry.baselineShift;
                    value.scaleOption = entry.scaleOption;
                }
                if (index >= 6) { value.name = entry.name; value.customCharacters = entry.customCharacters; value.label = entry.label; }
                return value;
            }
            if (updating) {
                for (var p = 0; p < composite.compositeFontEntries.length; p++)
                    original.push(properties(composite.compositeFontEntries[p], p));
            }
            try {
                for (var n = 0; n < fonts.length; n++) {
                    var entry = n < composite.compositeFontEntries.length
                        ? composite.compositeFontEntries[n] : composite.compositeFontEntries.add({name: custom[n - 6].name});
                    if (n >= 6) { entry.name = custom[n - 6].name; entry.customCharacters = custom[n - 6].characters; }
                    entry.appliedFont = resolved[n];
                    if (n > 0) { entry.relativeSize = 100; entry.horizontalScale = 100; entry.verticalScale = 100; entry.baselineShift = 0; }
                }
                while (composite.compositeFontEntries.length > fonts.length)
                    composite.compositeFontEntries[composite.compositeFontEntries.length - 1].remove();
            } catch (entryError) {
                if (!updating) composite.remove();
                else {
                    while (composite.compositeFontEntries.length > original.length)
                        composite.compositeFontEntries[composite.compositeFontEntries.length - 1].remove();
                    for (var r = 0; r < original.length; r++) {
                        var restored = r < composite.compositeFontEntries.length ? composite.compositeFontEntries[r]
                            : composite.compositeFontEntries.add({name: original[r].name});
                        restored.properties = original[r];
                    }
                }
                throw entryError;
            }
            if (!automated) alert(\(Self.literal(String(localized: "The composite font is registered in InDesign. You can select it from the font menu in a new document."))));
            """
        }
        return """
        \(automated ? "" : "#target " + target.rawValue)
        /*
        \(Self.license)
        */
        (function () {
            var name = \(Self.literal(name));
            var replaceExisting = \(replaceExisting ? "true" : "false");
            var automated = \(automated ? "true" : "false");
            var fonts = \(fontArray);
            try {
                \(body)
                return "TYPECASE_OK";
            } catch (error) {
                if (automated) return error.message === "TYPECASE_EXISTS" ? "TYPECASE_EXISTS" : "TYPECASE_ERROR\\n" + error.message;
                alert(\(failed) + "\\n" + (error.message === "TYPECASE_EXISTS" ? \(exists) : error.message));
            }
        })();

        """
    }

    static let license = """
    TypeCase Adobe composite font export.
    Binary format adapted from CompositeFontMaker by Masahiro Takano (@swwwitch).
    https://github.com/swwwitch/illustrator-scripts/blob/master/jsx/fonts/CompositeFontMaker.jsx

    MIT License
    Copyright (c) 2026 Masahiro Takano

    Permission is hereby granted, free of charge, to any person obtaining a copy
    of this software and associated documentation files (the "Software"), to deal
    in the Software without restriction, including without limitation the rights
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
    copies of the Software, and to permit persons to whom the Software is
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in
    all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
    THE SOFTWARE.
    """
}

nonisolated private extension Data {
    mutating func words(_ values: [Int]) {
        for value in values { append(UInt8((value >> 8) & 255)); append(UInt8(value & 255)) }
    }
    mutating func dword(_ value: Int) {
        words([(value >> 16) & 65535, value & 65535])
    }
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

nonisolated private extension AdobeCompositeFont {
    static let standardRanges: [[ClosedRange<UInt16>]] = [
        "",
        "3041-3093,309d-309e,30a1-30f6,30fc-30fe",
        "2014-2016,2018-2019,201c-201d,2025-2026,2032-2033,2225,3001-3002,3008-3011,3014-3015,301c,30fb,ff01,ff08-ff09,ff0c,ff0e-ff0f,ff1a-ff1b,ff1f,ff3b,ff3d,ff5b,ff5d-ff5e",
        "00a2-00a3,00a7-00a8,00ac,00b0-00b1,00b4,00b6,00d7,00f7,0391-03a1,03a3-03a9,03b1-03c1,03c3-03c9,0401,0410-044f,0451,2010,2020-2021,2030,203b,2103,212b,2190-2193,21d2,21d4,2200,2202-2203,2207-2208,220b,2212,221a,221d-221e,2220,2227-222c,2234-2235,223d,2252,2260-2261,2266-2267,226a-226b,2282-2283,2286-2287,22a5,2312,25a0-25a1,25b2-25b3,25bc-25bd,25c6-25c7,25cb,25ce-25cf,25ef,2605-2606,2640,2642,266a,266d,266f,3003,3006-3007,3012-3013,309b-309c,ff03-ff06,ff0a-ff0b,ff0d,ff10-ff19,ff1c-ff1e,ff20-ff3a,ff3c,ff3e-ff5a,ff5c,ffe3,ffe5",
        "0020-002f,003a-007f,00a0-00a1,00a4-00a6,00a9-00ab,00ad-00af,00b2-00b3,00b5,00b7-00d6,00d8-00f6,00f8-00ff,0131,0152-0153,0160-0161,0178,017d-017e,0192,02c6-02c7,02d8-02dd,2013,201a,201e,2022,2039-203a,2044,20ac,2122,2206,220f,2211,2248,2264-2265,25ca,fb00-fb06",
        "0030-0039",
    ].enumerated().map { index, value in
        guard index != 0 else { return [] }
        return value.split(separator: ",").map { text in
            let ends = text.split(separator: "-").map { UInt16($0, radix: 16)! }
            return ends[0]...(ends.last!)
        }
    }
    static let standardLabels: Data = {
        let hex = "0001000000000000000603900003000000010000000500000003000400050000ffff000000030000000400000004000900030004000d304130933041309d309e309d30a130f630a130fc30fe30fc0003000000150000000b001100030008001c201420162014201820192018201c201d201c202520262025203220332032222522252225300130023001300830113008301430153014301c301c301c30fb30fb30fbff01ff01ff01ff08ff09ff08ff0cff0cff0cff0eff0fff0eff1aff1bff1aff1fff1fff1fff3bff3bff3bff3dff3dff3dff5bff5bff5bff5dff5eff5d00030000004700000007002400030008002b00a200a300a200a700a800a700ac00ac00ac00b000b100b000b400b400b400b600b600b600d700d700d700f700f700f7039103a1039103a303a903a303b103c103b103c303c903c30401040104010410044f0410045104510451201020102010202020212020203020302030203b203b203b210321032103212b212b212b21902193219021d221d221d221d421d421d4220022002200220222032202220722082207220b220b220b221222122212221a221a221a221d221e221d2220222022202227222c2227223422352234223d223d223d225222522252226022612260226622672266226a226b226a22822283228222862287228622a522a522a523122312231225a025a125a025b225b325b225bc25bd25bc25c625c725c625cb25cb25cb25ce25cf25ce25ef25ef25ef260526062605264026402640264226422642266a266a266a266d266d266d266f266f266f300330033003300630073006301230133012309b309c309bff03ff06ff03ff0aff0bff0aff0dff0dff0dff10ff19ff10ff1cff1eff1cff20ff3aff20ff3cff3cff3cff3eff5aff3eff5cff5cff5cffe3ffe3ffe3ffe5ffe5ffe50001000000220000000a003300030008003d0020002f0020003a007f003a00a000a100a000a400a600a400a900ab00a900ad00af00ad00b200b300b200b500b500b500b700d600b700d800f600d800f800ff00f8013101310131015201530152016001610160017801780178017d017e017d01920192019202c602c702c602d802dd02d8201320132013201a201a201a201e201e201e2022202220222039203a203920442044204420ac20ac20ac212221222122220622062206220f220f220f22112211221122482248224822642265226425ca25ca25cafb00fb06fb0000010000000100000007004500030008004c0030003900304b616e6a698abf8e9a4b616e6182a982c850756e6374756174696f6e91538a7096f195a853796d626f6c7391538a708b4c8d86416c706861626574696394bc8a7089a295b64e756d6265727394bc8a7090948e9a00"
        return Data(stride(from: 0, to: hex.count, by: 2).map { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
        })
    }()
}
