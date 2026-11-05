// 比較用に、サイドバーで隣に並ぶ SF Symbols を PNG に書き出すスクリプト。
//
//   swift design/mixed-font-icon/tools/render_sf_reference.swift
//
// SidebarIcon と同じく 16 pt・regular の記号を中央に置き、@2x で描く。記号は 20 pt の枠からはみ出すことがあるので、
// 画像は 32 × 32 pt（64 × 64 px）にして、HTML 側で 20 × 20 pt の枠の中央に重ねる。
// 空状態の比較用に 44 pt を 80 × 80 pt の画像に置いた @2x 版も書き出す。
// 色は黒のアルファだけ。プレビュー HTML では CSS の mask として使い、前景色を後から塗る。
// 書き出し先: design/mixed-font-icon/reference/<symbol>-<size>.png

import AppKit

let symbols = [
    "textformat", "star", "macbook", "folder", "square.on.square",
    "rectangle.on.rectangle", "character.ja", "textformat.alt",
]

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.first!)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("reference")
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

func render(_ name: String, pointSize: CGFloat, frame: CGFloat, scale: CGFloat = 2) throws {
    let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular, scale: .medium)
    guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) else {
        print("missing: \(name)")
        return
    }
    let pixels = Int(frame * scale)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: frame, height: frame)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let size = symbol.size
    let origin = NSPoint(x: (frame - size.width) / 2, y: (frame - size.height) / 2)
    symbol.draw(in: NSRect(origin: origin, size: size))
    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    let file = outputDirectory.appendingPathComponent("\(name)-\(Int(pointSize)).png")
    try data.write(to: file)
    print("\(file.lastPathComponent)  \(size.width) × \(size.height) pt")
}

for name in symbols {
    try render(name, pointSize: 16, frame: 32)
    try render(name, pointSize: 44, frame: 80)
}
