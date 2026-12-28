import SwiftUI

extension View {
    // Keep a full-height tap target around the smaller visible key.
    func padKey(_ selected: Bool, height: CGFloat = 34) -> some View {
        filmKey(selected, height: height)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }

    func padTrack() -> some View {
        self
            .padding(.horizontal, 5)
            .background(FilmIdentity.panel, in: Capsule())
    }
}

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
        .presentationBackground(FilmIdentity.panel)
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
            Text(title).font(.system(size: 22, weight: .medium)).tracking(-0.7)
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
                    Text(detail).font(.system(size: 12, design: .monospaced))
                }
            }
            .lineLimit(1).minimumScaleFactor(0.78)
            .frame(maxWidth: .infinity)
            .padKey(selected, height: detail == nil ? 34 : 52)
            .padding(.horizontal, 1)
            .background(navigation ? Color.white.opacity(0.045) : .clear, in: Capsule())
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
