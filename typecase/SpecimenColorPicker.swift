import AppKit
import SwiftUI

/// The toolbar's specimen color controls. Presentation stays attached to its button.
struct SpecimenColorPicker<Label: View>: View {
    @Binding var color: Color?
    let fallback: Color
    let title: String
    /// The other specimen color, which this one is measured against.
    let counterpart: Color
    @ViewBuilder var label: () -> Label
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: { label() }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .help(title)
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                SpecimenColorPopover(
                    color: $color, fallback: fallback, title: title,
                    counterpart: counterpart
                )
            }
    }
}

private struct SpecimenColorPopover: View {
    @Environment(AppSettings.self) private var settings
    @Binding var color: Color?
    let fallback: Color
    let title: String
    let counterpart: Color
    @State private var hue = 0.0
    @State private var saturation = 0.0
    @State private var brightness = 1.0
    @State private var lastWrittenColor: Color?
    @State private var publishScheduled = false
    @State private var activeRegion: Region?
    @FocusState private var pickerFocused: Bool

    /// The hue ring and the saturation/brightness field inside it.
    private enum Region { case ring, field }

    private let outer: CGFloat = 248
    private let ringWidth: CGFloat = 16
    private let gap: CGFloat = 8
    /// Sits on the ring, a little wider than it so it stays easy to grab.
    private var ringHandle: CGFloat { ringWidth + 8 }
    private let fieldHandle: CGFloat = 20
    /// Body text needs 4.5:1 against its background (WCAG AA).
    private let minimumContrast = 4.5
    private let fieldCornerRadius: CGFloat = 12

    /// The field is a rounded square as large as the ring's inner circle
    /// allows: its rounded corners stay clear of the ring at every angle.
    private var fieldSide: CGFloat {
        let limit = outer / 2 - ringWidth - gap
        return 2 * ((limit - fieldCornerRadius) / 2.0.squareRoot() + fieldCornerRadius)
    }

    private var fieldOrigin: CGFloat { (outer - fieldSide) / 2 }

    var body: some View {
        VStack(spacing: 16) {
            header
            picker
            presets
        }
        .padding(20)
        .frame(width: outer + 40)
        .onAppear(perform: synchronize)
        .onChange(of: color) { _, newColor in
            // Preserve hue/saturation at black, and hue at the white center.
            if newColor != lastWrittenColor { synchronize() }
        }
        .onChange(of: fallback) { _, _ in
            if color == nil { synchronize() }
        }
    }

    // MARK: - Header and presets

    /// The title with a reset button that returns this color to the system's.
    private var header: some View {
        HStack {
            Text(title)
                .font(.headline)
            Spacer()
            Button {
                color = nil
                synchronize()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .background(.quaternary, in: .circle)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(color == nil ? 0.35 : 1)
            .disabled(color == nil)
            .accessibilityLabel(String(localized: "Use System Color"))
            .help(String(localized: "Use System Color"))
        }
    }

    /// Presets set both specimen colors at once; each tile previews its pair.
    private var presets: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 8) {
                ForEach(PreviewColorPreset.allCases) { preset in
                    PresetTile(preset: preset, isSelected: settings.activePreviewColorPreset == preset) {
                        withAnimation(.snappy(duration: 0.2)) { settings.apply(preset) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Contrast

    private var counterpartLuminance: Double { counterpart.relativeLuminance }

    /// Hatches the part of the field whose contrast with the other color falls
    /// below 4.5:1, edged by a fine line where it crosses that level. The
    /// hatch alternates light and dark strokes so it reads on any color.
    private var contrastBoundary: some View {
        let hue = hue
        let other = counterpartLuminance
        let limit = minimumContrast
        return Canvas { context, size in
            // Too close in lightness: between these two luminances.
            let lower = (other + 0.05) / limit - 0.05
            let upper = limit * (other + 0.05) - 0.05
            let steps = 64
            func point(_ saturation: Double, _ brightness: Double) -> CGPoint {
                CGPoint(x: saturation * size.width, y: (1 - brightness) * size.height)
            }

            // Each column's insufficient span of brightness, or nil if none.
            let spans: [(saturation: Double, low: Double, high: Double)?] = (0...steps).map { step in
                let saturation = Double(step) / Double(steps)
                let low: Double
                if lower <= 0 {
                    low = 0
                } else if let reached = HueScale.brightness(reaching: lower, hue: hue, saturation: saturation) {
                    low = reached
                } else {
                    return nil
                }
                let high = upper >= 1
                    ? 1
                    : HueScale.brightness(reaching: upper, hue: hue, saturation: saturation) ?? 1
                return high > low ? (saturation, low, high) : nil
            }

            // Contiguous columns form one region; its edges are the boundaries.
            var region = Path()
            var edges = Path()
            var run: [(saturation: Double, low: Double, high: Double)] = []
            func closeRun() {
                guard run.count > 1 else { run = []; return }
                region.move(to: point(run[0].saturation, run[0].high))
                for column in run.dropFirst() { region.addLine(to: point(column.saturation, column.high)) }
                for column in run.reversed() { region.addLine(to: point(column.saturation, column.low)) }
                region.closeSubpath()
                if upper < 1 {
                    edges.move(to: point(run[0].saturation, run[0].high))
                    for column in run.dropFirst() { edges.addLine(to: point(column.saturation, column.high)) }
                }
                if lower > 0 {
                    edges.move(to: point(run[0].saturation, run[0].low))
                    for column in run.dropFirst() { edges.addLine(to: point(column.saturation, column.low)) }
                }
                run = []
            }
            for span in spans {
                if let span { run.append(span) } else { closeRun() }
            }
            closeRun()
            guard !region.isEmpty else { return }

            context.drawLayer { layer in
                layer.clip(to: region)
                layer.fill(region, with: .color(.black.opacity(0.08)))
                var hatch = Path()
                let spacing: CGFloat = 6
                var x = -size.height
                while x < size.width {
                    hatch.move(to: CGPoint(x: x, y: size.height))
                    hatch.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += spacing
                }
                layer.stroke(hatch, with: .color(.black.opacity(0.18)), lineWidth: 1)
                layer.stroke(hatch.offsetBy(dx: 1, dy: 0), with: .color(.white.opacity(0.4)), lineWidth: 1)
            }
            context.stroke(edges, with: .color(.black.opacity(0.25)), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            context.stroke(edges, with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        }
        .allowsHitTesting(false)
    }

    // MARK: - Picker

    private var picker: some View {
        ZStack {
            hueRing
            saturationBrightnessField
        }
        .frame(width: outer, height: outer)
        .contentShape(.circle)
        .gesture(selectionGesture)
        .focusable()
        // The system focus ring outlines the whole wheel; the handles already
        // show where the arrow keys act.
        .focusEffectDisabled()
        .focused($pickerFocused)
        // ← → turn the hue ring; with Shift they move across the field's
        // saturation axis. ↑ ↓ move along its brightness axis.
        .onKeyPress(.leftArrow, phases: [.down, .repeat]) { press in
            press.modifiers.contains(.shift) ? adjustSaturation(-0.02) : adjustHue(-0.01)
            return .handled
        }
        .onKeyPress(.rightArrow, phases: [.down, .repeat]) { press in
            press.modifiers.contains(.shift) ? adjustSaturation(0.02) : adjustHue(0.01)
            return .handled
        }
        .onKeyPress(.upArrow) { brightness = min(1, brightness + 0.02); publish(); return .handled }
        .onKeyPress(.downArrow) { brightness = max(0, brightness - 0.02); publish(); return .handled }
        .accessibilityRepresentation {
            VStack {
                Slider(value: componentBinding($hue), in: 0...1) { Text(String(localized: "Hue")) }
                Slider(value: componentBinding($saturation), in: 0...1) { Text(String(localized: "Saturation")) }
                Slider(value: componentBinding($brightness), in: 0...1) { Text(String(localized: "Brightness")) }
            }
        }
        .help(String(localized: "Choose a color. Arrow keys adjust hue and brightness; Shift-arrow keys adjust saturation."))
    }

    /// The hue wheel as a ring: the angular gradient starts at 3 o'clock and
    /// runs clockwise, matching the angle-to-hue conversion of the drag.
    private var hueRing: some View {
        let radius = (outer - ringWidth) / 2
        let angle = HueScale.angle(forHue: hue) * 2 * .pi
        return Circle()
            .strokeBorder(
                AngularGradient(stops: HueScale.gradientStops, center: .center),
                lineWidth: ringWidth
            )
            .frame(width: outer, height: outer)
            .overlay {
                PickerHandle(fill: Color(hue: hue, saturation: 1, brightness: 1), diameter: ringHandle)
                    .offset(x: cos(angle) * radius, y: -sin(angle) * radius)
                    .allowsHitTesting(false)
            }
    }

    /// The saturation/brightness field: white at the leading edge, the full hue
    /// at the trailing edge, black at the bottom.
    private var saturationBrightnessField: some View {
        let offset = handleOffset
        return ZStack {
            Color(hue: hue, saturation: 1, brightness: 1)
            LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
        }
        .frame(width: fieldSide, height: fieldSide)
        .overlay { contrastBoundary }
        .clipShape(RoundedRectangle(cornerRadius: fieldCornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
        .overlay {
            PickerHandle(
                fill: Color(hue: hue, saturation: saturation, brightness: brightness),
                diameter: fieldHandle
            )
            .offset(x: offset.width, y: offset.height)
            .allowsHitTesting(false)
        }
    }

    /// The region is decided where the drag starts, so a drag that crosses the
    /// ring keeps adjusting the control it began on.
    private var selectionGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let region = activeRegion ?? region(at: value.startLocation)
                activeRegion = region
                switch region {
                case .ring: updateHue(at: value.location)
                case .field: updateSaturationBrightness(at: value.location)
                }
            }
            .onEnded { _ in activeRegion = nil }
    }

    private func region(at point: CGPoint) -> Region {
        isInsideField(point) ? .field : .ring
    }

    /// The rounded-rectangle containment test for the field.
    private func isInsideField(_ point: CGPoint) -> Bool {
        let x = point.x - fieldOrigin
        let y = point.y - fieldOrigin
        guard x >= 0, y >= 0, x <= fieldSide, y <= fieldSide else { return false }
        let radius = fieldCornerRadius
        let inset = fieldSide - radius
        let clampedX = min(max(x, radius), inset)
        let clampedY = min(max(y, radius), inset)
        return hypot(x - clampedX, y - clampedY) <= radius
    }

    private func updateHue(at point: CGPoint) {
        let center = CGPoint(x: outer / 2, y: outer / 2)
        let x = point.x - center.x
        let y = center.y - point.y
        guard hypot(x, y) > 0.5 else { return }
        hue = HueScale.hue(forAngle: (atan2(y, x) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1))
        publish()
    }

    private func updateSaturationBrightness(at point: CGPoint) {
        saturation = min(max((point.x - fieldOrigin) / fieldSide, 0), 1)
        brightness = min(max(1 - (point.y - fieldOrigin) / fieldSide, 0), 1)
        publish()
    }

    /// The handle's offset from the field's center. Values can sit in the
    /// field's square corners, which the rounded shape cuts away, so the drawn
    /// position is pulled back onto the visible edge.
    private var handleOffset: CGSize {
        let point = clampedFieldPoint(
            CGPoint(x: saturation * fieldSide, y: (1 - brightness) * fieldSide)
        )
        return CGSize(width: point.x - fieldSide / 2, height: point.y - fieldSide / 2)
    }

    private func clampedFieldPoint(_ point: CGPoint) -> CGPoint {
        let radius = fieldCornerRadius
        let inset = fieldSide - radius
        let outsideX = point.x < radius || point.x > inset
        let outsideY = point.y < radius || point.y > inset
        guard outsideX, outsideY else {
            return CGPoint(x: min(max(point.x, radius), inset), y: min(max(point.y, radius), inset))
        }
        let corner = CGPoint(x: point.x < radius ? radius : inset, y: point.y < radius ? radius : inset)
        let dx = point.x - corner.x
        let dy = point.y - corner.y
        let length = hypot(dx, dy)
        guard length > radius else { return point }
        return CGPoint(x: corner.x + dx / length * radius, y: corner.y + dy / length * radius)
    }

    private func componentBinding(_ state: Binding<Double>) -> Binding<Double> {
        Binding(get: { state.wrappedValue }, set: { state.wrappedValue = $0; publish() })
    }

    private func adjustHue(_ delta: Double) {
        hue = (hue + delta + 1).truncatingRemainder(dividingBy: 1)
        publish()
    }

    private func adjustSaturation(_ delta: Double) {
        saturation = min(max(saturation + delta, 0), 1)
        publish()
    }

    /// The handles follow the pointer at once, but the color reaches the rest
    /// of the app at most about 30 times a second: every change re-renders
    /// the specimens, sidebar, and inspector. The last change always lands.
    private func publish() {
        guard !publishScheduled else { return }
        publishScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) {
            publishScheduled = false
            let next = Color(hue: hue, saturation: saturation, brightness: brightness)
            lastWrittenColor = next
            color = next
        }
    }

    private func synchronize() {
        let rgb = NSColor(color ?? fallback).usingColorSpace(.sRGB) ?? .black
        hue = rgb.hueComponent
        saturation = rgb.saturationComponent
        brightness = rgb.brightnessComponent
        lastWrittenColor = color
    }
}

/// A preset as a small specimen: "Aa" in the preset's text color on its
/// background. The system preset is split into its light and dark forms.
private struct PresetTile: View {
    let preset: PreviewColorPreset
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    private let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

    var body: some View {
        Button(action: action) {
            swatch
                    .frame(height: 34)
                    .frame(maxWidth: .infinity)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(.primary.opacity(0.12), lineWidth: 1))
                    .padding(3)
                    .overlay {
                        // The ring takes the label color (the specimen text
                        // color when one is chosen), not the system accent,
                        // so it belongs to the palette it marks.
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(.primary.opacity(0.85), lineWidth: 1.5)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .scaleEffect(isHovered && !isSelected ? 1.03 : 1)
                    .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
        // The name shows on hover; the swatch itself is the label.
        .help(preset.title)
        .accessibilityLabel(preset.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var swatch: some View {
        switch preset {
        case .system:
            HStack(spacing: 0) {
                sample("A", background: PreviewColorPreset.light.background, text: PreviewColorPreset.light.text,
                       alignment: .trailing)
                sample("a", background: PreviewColorPreset.dark.background, text: PreviewColorPreset.dark.text,
                       alignment: .leading)
            }
        default:
            sample("Aa", background: preset.background, text: preset.text, alignment: .center)
        }
    }

    private func sample(_ string: String, background: Color?, text: Color?, alignment: Alignment) -> some View {
        Text(string)
            .font(.system(size: 15, weight: .medium, design: .serif))
            .foregroundStyle(text ?? .primary)
            .padding(.horizontal, alignment == .center ? 0 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .background(background ?? .clear)
    }
}

/// A draggable handle: filled with the color it picks, ringed in white with a
/// thin dark outline so it reads on light and dark colors alike.
private struct PickerHandle: View {
    let fill: Color
    let diameter: CGFloat

    var body: some View {
        Circle()
            .fill(fill)
            .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
            .overlay(Circle().strokeBorder(.black.opacity(0.3), lineWidth: 0.5))
            .frame(width: diameter, height: diameter)
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
    }
}

/// Places hues around the ring by their perceived hue (OKLCH) rather than
/// evenly by HSB hue, which leaves green and cyan wide and yellow thin. The
/// perceived hue doubles back slightly around blue, so it is blended with
/// the even spacing to keep the mapping one-to-one.
enum HueScale {
    private static let samples = 360
    /// The ring angle (0...1, counterclockwise from 3 o'clock) of each HSB
    /// hue sample, increasing from 0 to 1.
    private static let angles: [Double] = {
        let red = perceivedHue(rgb(hue: 0, saturation: 1, brightness: 1))
        return (0...samples).map { index in
            let hue = Double(index) / Double(samples)
            guard index < samples else { return 1 }
            let perceived = (perceivedHue(rgb(hue: hue, saturation: 1, brightness: 1)) - red + 1)
                .truncatingRemainder(dividingBy: 1)
            return 0.6 * perceived + 0.4 * hue
        }
    }()

    static func angle(forHue hue: Double) -> Double {
        interpolate(hue, from: (0...samples).map { Double($0) / Double(samples) }, to: angles)
    }

    static func hue(forAngle angle: Double) -> Double {
        interpolate(angle, from: angles, to: (0...samples).map { Double($0) / Double(samples) })
    }

    /// SwiftUI's angular gradient runs clockwise, the ring counterclockwise.
    static let gradientStops: [Gradient.Stop] = stride(from: 0, through: samples, by: 6).map { index in
        let hue = Double(index) / Double(samples)
        return Gradient.Stop(color: Color(hue: hue, saturation: 1, brightness: 1), location: 1 - angles[index])
    }.reversed()

    private static func interpolate(_ value: Double, from xs: [Double], to ys: [Double]) -> Double {
        let value = min(max(value, 0), 1)
        var low = 0, high = xs.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if xs[mid] <= value { low = mid } else { high = mid }
        }
        let span = xs[high] - xs[low]
        let t = span > 0 ? (value - xs[low]) / span : 0
        return ys[low] + (ys[high] - ys[low]) * t
    }

    static func rgb(hue: Double, saturation: Double, brightness: Double) -> SIMD3<Double> {
        let h = (hue - hue.rounded(.down)) * 6
        let f = h - h.rounded(.down)
        let p = brightness * (1 - saturation)
        let q = brightness * (1 - saturation * f)
        let t = brightness * (1 - saturation * (1 - f))
        switch Int(h) % 6 {
        case 0: return [brightness, t, p]
        case 1: return [q, brightness, p]
        case 2: return [p, brightness, t]
        case 3: return [p, q, brightness]
        case 4: return [t, p, brightness]
        default: return [brightness, p, q]
        }
    }

    private static func linear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// WCAG relative luminance of an sRGB color.
    static func luminance(_ rgb: SIMD3<Double>) -> Double {
        0.2126 * linear(rgb.x) + 0.7152 * linear(rgb.y) + 0.0722 * linear(rgb.z)
    }

    /// The brightness at which a hue and saturation reach a luminance, or
    /// `nil` when even full brightness stays darker.
    static func brightness(reaching target: Double, hue: Double, saturation: Double) -> Double? {
        guard luminance(rgb(hue: hue, saturation: saturation, brightness: 1)) >= target else { return nil }
        var low = 0.0, high = 1.0
        for _ in 0..<20 {
            let mid = (low + high) / 2
            if luminance(rgb(hue: hue, saturation: saturation, brightness: mid)) < target {
                low = mid
            } else {
                high = mid
            }
        }
        return (low + high) / 2
    }

    /// The OKLCH hue, as a fraction of a turn.
    private static func perceivedHue(_ rgb: SIMD3<Double>) -> Double {
        let r = linear(rgb.x), g = linear(rgb.y), b = linear(rgb.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return (atan2(bb, a) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
    }
}
