import SwiftUI

@main struct FilmComputerPad: App {
    private let sessions = (try? Frame.load().map(Session.init)) ?? []
    var body: some Scene {
        WindowGroup {
            if sessions.isEmpty {
                ContentUnavailableView("No proofs", systemImage: "photo.on.rectangle",
                                       description: Text("Prepare the local roll and rebuild the iPad study."))
            } else {
                Studio(sessions: sessions)
            }
        }
    }
}

struct Studio: View {
    let sessions: [Session]
    @State var index = 0
    @State var mode = Mode.develop
    @State private var zoom = Zoom()
    @State private var immersive = false
    @State private var roll = false
    @State private var share = false
    @State private var viewport: CGSize = .zero
    private var session: Session { sessions[index] }

    var body: some View {
        GeometryReader { geo in
            let layout = Layout(size: geo.size)
            VStack(spacing: 0) {
                if !immersive {
                    bar(layout)
                    Rectangle().fill(Color.rule).frame(height: 0.5)
                }
                switch mode {
                case .develop:
                    LightTable(session: session, layout: layout,
                               immersive: immersive, zoom: $zoom)
                        .id(session.id)
                        .background(GeometryReader { canvas in
                            Color.clear.onChange(of: canvas.size, initial: true) { _, size in
                                viewport = size
                                if zoom.showingPixels { zoom = Zoom() }
                            }
                        })
                        .padding(.horizontal, immersive ? 0 : layout.margin)
                        .padding(.vertical, immersive ? 0 : (layout.short ? 8 : 16))
                    if !immersive {
                        Rectangle().fill(Color.rule).frame(height: 0.5).padding(.horizontal, layout.margin)
                        Deck(session: session, layout: layout, zoom: $zoom, viewport: viewport)
                            .id(session.id)
                            .padding(.bottom, layout.short ? 10 : 20)
                    }
                case .compare:
                    Wipe(session: session, layout: layout)
                case .strips:
                    Strips(session: session, layout: layout, mode: $mode)
                }
            }
            .overlay(alignment: .topTrailing) {
                if immersive {
                    symbol("arrow.down.right.and.arrow.up.left", "Show tools") { immersive = false }
                        .background(.black.opacity(0.6), in: Circle()).padding(20)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(Color.surround)
        .preferredColorScheme(.dark).tint(.marker)
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .statusBarHidden(true)
        .persistentSystemOverlays(immersive ? .hidden : .automatic)
    }

    func bar(_ layout: Layout) -> some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 6) {
                    Mark()
                    if layout.width > 770 || layout.compact && layout.width > 475 {
                        Text("Film Computer").tracking(-0.65)
                            .font(.system(size: layout.width > 1140 ? 21 : 18, weight: .semibold))
                    }
                    symbol("photo.stack", "Photographs") { roll = true }
                        .popover(isPresented: $roll) {
                            Roll(sessions: sessions, selected: index) { i in
                                index = i
                                mode = .develop
                                zoom = Zoom()
                                roll = false
                            }.presentationCompactAdaptation(.popover)
                        }
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        symbol("arrow.uturn.backward", "Undo", enabled: session.canUndo) { session.undo() }
                            .keyboardShortcut("z")
                        symbol("arrow.uturn.forward", "Redo", enabled: session.canRedo) { session.redo() }
                            .keyboardShortcut("z", modifiers: [.command, .shift])
                        Rectangle().fill(Color.rule).frame(width: 1, height: 21).padding(.horizontal, 7)
                        if mode == .develop {
                            symbol("arrow.up.left.and.arrow.down.right", "Hide tools") { immersive = true }
                        }
                        symbol("square.and.arrow.up", "Share preview") { share = true }
                            .popover(isPresented: $share) {
                                ShareProof(session: session).presentationCompactAdaptation(.popover)
                            }
                    }
                }
                if !layout.compact { modes(layout) }
            }
            .padding(.leading, layout.margin).padding(.trailing, max(8, layout.margin - 10))
            .frame(maxHeight: .infinity)
            if layout.compact { modes(layout) }
        }
        .frame(height: layout.bar)
    }

    func modes(_ layout: Layout) -> some View {
        HStack(spacing: layout.width > 880 ? 22 : 4) {
            ForEach(Mode.allCases) { page in
                let selected = page == mode
                Button { mode = page } label: {
                    Text(page.rawValue)
                        .font(.system(size: layout.width > 940 ? 17 : 15, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.white : .silver)
                        .padding(.horizontal, 6)
                        .frame(height: 46).contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if selected { Rectangle().fill(Color.marker).frame(height: 3).padding(.horizontal, 6) }
                        }
                }.accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    func symbol(_ name: String, _ label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 19, weight: .regular))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(label).disabled(!enabled).opacity(enabled ? 1 : 0.48)
    }
}

private struct Mark: View {
    var body: some View {
        Canvas { context, size in
            for i in 0..<3 {
                let x = CGFloat(i) * 8
                var path = Path()
                path.addLines([CGPoint(x: x, y: 18), CGPoint(x: x + 8, y: 0),
                               CGPoint(x: x + 13.5, y: 0), CGPoint(x: x + 5.5, y: 18)])
                path.closeSubpath()
                context.fill(path, with: .color(i == 2 ? .marker : .white))
            }
        }.frame(width: 30, height: 18).accessibilityHidden(true)
    }
}

private struct Roll: View {
    let sessions: [Session]
    let selected: Int
    let pick: (Int) -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Photographs").font(.title3.weight(.semibold))
                ForEach(Array(sessions.enumerated()), id: \.element.id) { position, s in
                    Button { pick(position) } label: {
                        HStack(spacing: 16) {
                            s.printView().aspectRatio(s.printView().aspect, contentMode: .fill)
                                .frame(width: 100, height: 72).clipped()
                            VStack(alignment: .leading, spacing: 5) {
                                Text(s.frame.name).fontWeight(.medium)
                                Text(s.stock.name).font(.subheadline).foregroundStyle(Color.silver)
                            }
                            Spacer()
                            if position == selected { Image(systemName: "checkmark").foregroundStyle(Color.marker) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("frame-\(position)")
                    if let credit = s.frame.credit {
                        Link(credit, destination: URL(string: "https://discuss.pixls.us/t/playing-with-different-light-colors/48178")!)
                            .font(.caption)
                    }
                }
                Divider()
                Text("Tap or drag on the photo to move the crops. Sweep across the crops and lift to apply, or slide off to cancel. Tap the selected setting for precise adjustments.")
                Text("iPad study · Local proofs with simulated manual adjustments. Edits last for this session.")
                    .foregroundStyle(Color.silver)
            }.font(.subheadline).padding(22)
        }.frame(idealWidth: 360, idealHeight: 445)
    }
}

private struct ShareProof: View {
    let session: Session
    @State private var preview: Image?
    var body: some View {
        VStack(spacing: 18) {
            if let preview {
                preview.resizable().scaledToFit().frame(maxHeight: 245)
                Text("Working preview · \(session.stock.name)").foregroundStyle(Color.silver)
                ShareLink(item: preview, preview: SharePreview(session.frame.name, image: preview)) {
                    Label("Share preview", systemImage: "square.and.arrow.up")
                }.buttonStyle(.borderedProminent).tint(.marker)
            } else { ProgressView() }
        }.padding(22).frame(width: 305)
            .task {
                let print = session.printView(edit: session.edit)
                guard let size = print.image?.size else { return }
                let renderer = ImageRenderer(content: print.frame(width: size.width, height: size.height))
                if let image = renderer.uiImage { preview = Image(uiImage: image) }
            }
    }
}
