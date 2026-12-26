import SwiftUI

// Common surface for the editing tools. Keep the content at its intrinsic
// height until the keyboard or a small window makes scrolling necessary.
struct ToolPanel<Content: View>: View {
    var width: CGFloat = 376
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .frame(idealWidth: width)
        .presentationBackground(Color(white: 0.09))
        .presentationCompactAdaptation(.popover)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .tint(.marker)
    }
}

struct PanelHeading: View {
    let title: String
    var caption: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 21, weight: .semibold)).tracking(-0.4)
            if let caption {
                Text(caption).font(.system(size: 14)).foregroundStyle(Color.silver).lineLimit(1)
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

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(title).font(.system(size: 15, weight: selected ? .semibold : .regular))
                if let detail {
                    Text(detail).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.silver)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.78)
            .foregroundStyle(selected ? Color.white : .silver)
            .frame(maxWidth: .infinity).frame(height: detail == nil ? 44 : 56)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if navigation && selected {
                    NavigationRule()
                } else {
                    Rectangle().fill(selected ? Color.marker : .rule).frame(height: selected ? 2 : 0.5)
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

    var body: some View {
        Text(title.uppercased()).tracking(0.8)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(Color.silver)
    }
}
