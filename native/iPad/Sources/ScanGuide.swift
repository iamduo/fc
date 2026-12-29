import SwiftUI

struct ScanGuide: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.opticalLightTable) private var lightTable

    private let steps: [(title: String, text: String)] = [
        ("Start in Develop",
         "Film Exposure sets the light reaching the film. For slides, open Advanced Film Calibration to adjust Warmth or Tint. Tap Film Exposure to return. A dot marks a saved calibration."),
        ("Choose an output",
         "For slides, tap Lightbox or Lab Scan. For negatives, tap the output name to choose a print, a scan or Compare 4. Higher Print Exposure, Printer Exposure or Scan Balance darkens the result. Export here or continue to Finish."),
        ("Set the tone",
         "In Finish, Digital Exposure brightens the output without changing the film or print. Sweep over the crops and lift to keep a value. Drag the ruler for fine steps or tap the number to type it."),
        ("Balance the color",
         "In Color, tap Sample Neutral and touch a gray area in the photo. Compare Current, Half and Full. Try Half to keep some warmth in a sunset."),
        ("Check fine detail",
         "In Detail, tap 1:1. Compare a sharp edge with a smooth area as you adjust sharpening and grain smoothing. Tap Fit to see the whole photo."),
        ("Inspect the result",
         "In Inspect, enable the loupe and drag it across the photo. Hold Clipping to locate lost shadow or highlight detail. The loupe and overlays stay out of your export."),
        ("Save a proof and apply",
         "Drag the Wipe divider to compare your draft with the original output. To keep a version, open Proofs, name it and tap Save Proof. Tap Apply to keep your changes as one undoable edit.")
    ]

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        NavigationStack {
            VStack(spacing: 0) {
                OpticalSheetHeader(
                    code: "FIELD MANUAL · DARKROOM TO FINISH",
                    title: "Finish Guide",
                    subtitle: "Seven-step optical workflow from negative exposure through calibrated print and scan finish."
                ) {
                    OpticalPrimaryButton(title: "Done", height: 34) { dismiss() }
                        .accessibilityIdentifier("scan-guide-done")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .background(p.rail)

                OpticalHairline()

                GeometryReader { size in
                    let wide = size.size.width >= 510 && !typeSize.isAccessibilitySize
                    let row = wide
                        ? AnyLayout(HStackLayout(alignment: .center, spacing: 18))
                        : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(steps.indices, id: \.self) { index in
                                OpticalCard(padding: 14) {
                                    row {
                                        diagram(index, palette: p)
                                            .frame(width: 116, height: 76)
                                            .padding(10)
                                            .background(p.reticleWell, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .strokeBorder(p.line, lineWidth: 0.75)
                                            )
                                            .accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                                Text("0\(index + 1)")
                                                    .font(.system(size: 13, weight: .semibold, design: .monospaced).monospacedDigit())
                                                    .foregroundStyle(p.signal)
                                                Text(steps[index].title)
                                                    .font(.system(size: 15.5, weight: .semibold))
                                                    .foregroundStyle(p.ink)
                                            }
                                            .accessibilityAddTraits(.isHeader)
                                            Text(steps[index].text)
                                                .font(.system(size: 13.5))
                                                .foregroundStyle(p.inkSecondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        }
                        .padding(20)
                    }
                }
            }
            .background(p.bg)
            .foregroundStyle(p.ink)
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
    }

    private func photo(_ sky: Color) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(LinearGradient(colors: [sky, .orange.opacity(0.9)], startPoint: .top, endPoint: .bottom))
            .overlay {
                Image(systemName: "mountain.2.fill")
                    .resizable().scaledToFit().padding(3).foregroundStyle(Color(red: 0.039, green: 0.039, blue: 0.047).opacity(0.85))
            }
    }

    @ViewBuilder private func diagram(_ index: Int, palette p: OpticalPalette) -> some View {
        let gold = FilmIdentity.signal
        let dim = Color.white.opacity(0.58)
        switch index {
        case 0:
            HStack(spacing: 6) {
                photo(.cyan)
                Image(systemName: "slider.horizontal.3").foregroundStyle(gold)
            }
            .padding(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(dim.opacity(0.55)))
        case 1:
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    photo(.blue).overlay(RoundedRectangle(cornerRadius: 4).stroke(gold, lineWidth: 2))
                    photo(.teal)
                }
                HStack(spacing: 5) { photo(.indigo); photo(.gray) }
            }
        case 2:
            VStack(spacing: 9) {
                HStack(spacing: 3) {
                    ForEach(0..<5, id: \.self) { i in
                        photo(.cyan).brightness(Double(i - 2) * 0.15)
                    }
                }
                Image(systemName: "arrow.left.and.right").foregroundStyle(gold)
            }
        case 3:
            VStack(spacing: 9) {
                Image(systemName: "eyedropper").foregroundStyle(dim)
                Capsule().fill(LinearGradient(colors: [.blue, .orange], startPoint: .leading, endPoint: .trailing))
                Capsule().fill(LinearGradient(colors: [.green, .purple], startPoint: .leading, endPoint: .trailing))
            }
            .frame(height: 56)
        case 4:
            photo(.blue).overlay {
                Text("1:1").font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(9).background(.black.opacity(0.8), in: Circle())
                    .overlay(Circle().stroke(gold, lineWidth: 2))
            }
        case 5:
            HStack(alignment: .bottom, spacing: 3) {
                let levels: [CGFloat] = [8, 15, 35, 49, 41, 26, 30, 53, 61, 32, 25, 14, 10]
                ForEach(levels.indices, id: \.self) { i in
                    Rectangle().fill(i == 0 || i == levels.count - 1 ? gold : dim)
                        .frame(height: levels[i])
                }
            }
        default:
            photo(.cyan).overlay(alignment: .leading) {
                Rectangle().fill(.black.opacity(0.38)).frame(width: 58)
            }
            .overlay { Rectangle().fill(.white).frame(width: 2) }
            .overlay { Image(systemName: "arrow.left.and.right.circle.fill").foregroundStyle(.black, gold) }
        }
    }
}
