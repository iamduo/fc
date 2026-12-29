import SwiftUI

// Common surface for the editing tools. Keep the content at its intrinsic
// height until the keyboard or a small window makes scrolling necessary.
struct ToolPanel<Content: View>: View {
    var width: CGFloat = 376
    @ViewBuilder let content: Content
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .frame(idealWidth: width)
        .presentationBackground(p.rail)
        .presentationCompactAdaptation(.popover)
        .buttonStyle(.plain)
        .foregroundStyle(p.ink)
        .tint(p.coral)
        .preferredColorScheme(lightTable ? .light : .dark)
    }
}

struct PanelHeading: View {
    let title: String
    var caption: String? = nil
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 20, weight: .semibold)).tracking(-0.45).foregroundStyle(p.ink)
            if let caption {
                Text(caption).font(.system(size: 13, design: .monospaced)).foregroundStyle(p.inkSecondary).lineLimit(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PanelOption: View {
    let title: String
    let selected: Bool
    var detail: String? = nil
    var navigation = false
    var action: () -> Void
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Button(action: action) {
            VStack(spacing: 3) {
                Text(title).font(.system(size: 15, weight: selected ? .semibold : .regular))
                if let detail {
                    Text(detail).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(p.inkSecondary)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.78)
            .foregroundStyle(selected ? p.ink : p.inkSecondary)
            .frame(maxWidth: .infinity).frame(height: detail == nil ? 44 : 56)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if navigation && selected {
                    NavigationRule()
                } else {
                    Rectangle().fill(selected ? p.coral : p.line).frame(height: selected ? 2 : 0.5)
                }
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PanelSwitch: View {
    let label: String
    @Binding var enabled: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { on in
                PanelOption(title: on ? "On" : "Off", selected: enabled == on) { enabled = on }
                    .accessibilityLabel(label + (on ? " on" : " off"))
            }
        }.frame(width: 96)
    }
}

struct PrintThumbnail: View {
    let print: PrintView
    let width: CGFloat
    let height: CGFloat
    var selected = false

    var body: some View {
        print.aspectRatio(print.aspect, contentMode: .fill)
            .frame(width: width, height: height).clipped()
            .overlay { if selected { ProofOutline() } }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

struct SectionCaption: View {
    let title: String
    init(_ title: String) { self.title = title }
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Text(title.uppercased()).tracking(1.1)
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(p.inkSecondary)
    }
}
