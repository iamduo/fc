import SwiftUI
import AppKit

let signal=Color(red:1,green:0.63,blue:0.32)
let muted=Color(white:0.68)

struct AutoExposureControl: View {
    @ObservedObject var m: Studio
    var didReset: () -> Void = {}
    @ViewState private var compensation: Double?
    var body: some View {
        if m.isRaw {
            VStack(alignment: .leading, spacing: 6) {
                Picker("RAW exposure", selection: Binding(get: { m.edit.rawExposure }, set: m.setRAWExposure)) {
                    ForEach(RAWExposure.allCases, id: \.self) { exposure in
                        Text(exposure.title).tag(exposure)
                    }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small).disabled(m.edit.autoExposure)
                Toggle("Auto exposure", isOn: Binding(get: { m.edit.autoExposure }, set: m.setAutoExposure))
                    .toggleStyle(.switch).controlSize(.small)
                Text(m.edit.rawExposure.caption(auto: m.edit.autoExposure, cameraEV: m.cameraEV, toneCurve: m.cameraToneCurve))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("RAW details") {
                    Text(m.edit.rawExposure.details(auto: m.edit.autoExposure, cameraEV: m.cameraEV,
                                                    compensation: compensation, toneCurve: m.cameraToneCurve))
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                        .task(id: m.source) {
                            compensation = nil
                            if let url = m.source {
                                let value = await RAWExposure.compensation(at: url)
                                if !Task.isCancelled { compensation = value }
                            }
                        }
                }
                Button("Reset exposure") {
                    m.resetRAWExposure()
                    didReset()
                }.buttonStyle(.bordered).controlSize(.small).disabled(m.exporting)
                    .help("Restore Camera Exposure, 0 EV and Auto off. Keep other edits.")
            }
        }
    }
}

struct SmallCap:View {
    let text:String
    init(_ t:String){text=t}
    var body: some View {Text(text.uppercased()).font(.system(size:10,weight:.semibold,design:.monospaced)).tracking(1.2).foregroundColor(muted)}
}

struct MeterSlider:View {
    let label:String
    @Binding var value:Double
    let range:ClosedRange<Double>
    var unit:String=""
    var editing: (Bool) -> Void = { _ in }
    var body: some View {
        VStack(spacing:1){
            HStack {
                Text(label).font(.system(size:13))
                Spacer()
                Text(String(format: range.lowerBound<0 ? "%+.2f%@":"%.2f%@",value,unit))
                    .font(.system(size:11,design:.monospaced)).foregroundColor(muted)
            }
            Slider(value:$value,in:range,step:0.01,onEditingChanged: editing).controlSize(.small).tint(Color(white:0.8))
                .accessibilityLabel(label)
        }
    }
}

// All five frames and the brackets in the viewfinder use the same normalized region.
func linkedRegion(at point: CGPoint, image: CGSize, aspect: CGFloat) -> CGRect {
    let ratio = image.width / max(1, image.height)
    let width = min(1, 0.105 * max(1, 1 / ratio), aspect / max(0.001, ratio))
    let height = min(1, width * ratio / aspect)
    return CGRect(x: min(1 - width, max(0, point.x - width / 2)),
                  y: min(1 - height, max(0, point.y - height / 2)), width: width, height: height)
}

struct LinkedTarget: View {
    let point: CGPoint
    let image: CGSize
    let aspect: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let crop = linkedRegion(at: point, image: image, aspect: aspect)
            let rect = CGRect(x: crop.minX * size.width, y: crop.minY * size.height,
                              width: crop.width * size.width, height: crop.height * size.height).insetBy(dx: 1, dy: 1)
            let arm = max(2, min(10, min(rect.width, rect.height) * 0.26))
            var marks = Path()
            for x in [rect.minX, rect.maxX] {
                for y in [rect.minY, rect.maxY] {
                    marks.move(to: CGPoint(x: x + (x == rect.minX ? arm : -arm), y: y))
                    marks.addLine(to: CGPoint(x: x, y: y))
                    marks.addLine(to: CGPoint(x: x, y: y + (y == rect.minY ? arm : -arm)))
                }
            }
            ctx.stroke(marks, with: .color(.black.opacity(0.32)), lineWidth: 3)
            ctx.stroke(marks, with: .color(.white), lineWidth: 1.5)
        }.accessibilityHidden(true)
    }
}

struct Picture:View {
    @ObservedObject var m:Studio
    let image:NSImage
    var linkAspect: CGFloat? = nil
    var body:some View{
        GeometryReader { geo in
            let fit=min(geo.size.width/image.size.width,geo.size.height/image.size.height)
            let w=fit*image.size.width,h=fit*image.size.height
            LensReveal(image: image, edit: m.edit, source: m.source?.path ?? "") { frame in
                Image(nsImage: frame).resizable().interpolation(.high).frame(width: w, height: h)
            }
                .overlay {
                    if let aspect = linkAspect, let point = m.scalePoint, !m.picking {
                        LinkedTarget(point: point, image: image.size, aspect: aspect)
                            .allowsHitTesting(false)
                    }
                    if let r=Framing(m.edit.crop).visible(m.edit.subject), m.edit.assist, m.mode=="current" {
                        Rectangle().stroke(signal.opacity(0.9),lineWidth:1.5)
                            .frame(width:r.width*w,height:r.height*h).position(x:r.midX*w,y:r.midY*h)
                    }
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    if linkAspect != nil && !m.picking {
                        m.placeScale(CGPoint(x: tap.location.x/w, y: tap.location.y/h))
                    } else { m.pick(tap.location.x/w, tap.location.y/h) }
                })
                .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                    guard linkAspect != nil, !m.picking else { return }
                    m.pick(tap.location.x/w, tap.location.y/h)
                })
                .simultaneousGesture(DragGesture(minimumDistance: 2).onChanged { event in
                    if linkAspect != nil && !m.picking {
                        m.placeScale(CGPoint(x: event.location.x/w, y: event.location.y/h))
                    }
                })
                .simultaneousGesture(MagnifyGesture().onEnded{ event in
                    guard m.canInspect,event.magnification>1 else{return}
                    m.point=[event.startAnchor.x,event.startAnchor.y]
                    m.magnify(min(Inspection.maximum,max(m.inspection.minimum,m.inspection.fit*event.magnification)))
                })
                .frame(width:geo.size.width,height:geo.size.height)
        }
    }
}
// Keep pointer events on a fixed surface, independent of the moving native tile.
struct InspectionSurface:NSViewRepresentable {
    @ObservedObject var studio:Studio
    let scale:CGFloat

    final class Surface:NSView {
        var controls:InspectionSurface
        private var previous:CGPoint?
        private var pointer:CGPoint? {didSet {needsDisplay=true}}
        override var isFlipped:Bool {true}
        init(_ controls:InspectionSurface){
            self.controls=controls
            super.init(frame:.zero)
            addTrackingArea(NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeInKeyWindow,.mouseMoved,.mouseEnteredAndExited],owner:self,userInfo:nil))
        }
        required init?(coder:NSCoder){nil}
        override func draw(_ dirtyRect:NSRect){
            guard let context=NSGraphicsContext.current?.cgContext else{return}
            let m=controls.studio, s=m.inspection, scale=controls.scale
            let origin=s.origin(m.point)
            func rect(_ source:CGRect)->CGRect {
                CGRect(x:(origin.x+source.minX*s.zoom)/scale,y:(origin.y+source.minY*s.zoom)/scale,
                       width:source.width*s.zoom/scale,height:source.height*s.zoom/scale)
            }
            func drawImage(_ image:NSImage, in area:CGRect, quality:CGInterpolationQuality) {
                guard let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil) else{return}
                context.saveGState()
                context.translateBy(x:area.minX,y:area.maxY)
                context.scaleBy(x:1,y:-1)
                context.interpolationQuality=quality
                context.draw(cg,in:CGRect(origin:.zero,size:area.size))
                context.restoreGState()
            }
            // A fitted preview covers the newly revealed area only while the
            // reference crop loads. Draw the tile directly to avoid image caching
            // at intermediate SwiftUI scales when inspecting individual pixels.
            if let overview=m.overview, m.waiting || m.presentation.region==nil {
                drawImage(overview,in:rect(CGRect(origin:.zero,size:s.source)),quality:.high)
            }
            guard let crop=m.presentation.region,let tile=m.presentation.items.first else{return}
            drawImage(tile.image,in:rect(crop),quality:s.zoom>=1 ? .none:.high)
            guard s.zoom>=8,let p=pointer,
                  let pixel=s.pixel(at:CGPoint(x:p.x*scale,y:p.y*scale),origin:origin),
                  crop.contains(pixel) else{return}
            let line=1/scale
            let outline=rect(CGRect(origin:pixel,size:CGSize(width:1,height:1)))
            context.setStrokeColor(NSColor.systemOrange.cgColor)
            context.stroke(outline.insetBy(dx:line/2,dy:line/2),width:line)
            let label=NSAttributedString(string:"X \(Int(pixel.x))   Y \(Int(pixel.y))",
                attributes:[.font:NSFont.monospacedSystemFont(ofSize:11,weight:.medium),.foregroundColor:NSColor.white])
            let size=label.size()
            let tag=NSRect(x:8,y:p.x<size.width+28 && p.y<48 ? bounds.height-size.height-18:8,
                           width:size.width+12,height:size.height+10)
            NSColor.black.withAlphaComponent(0.8).setFill()
            NSBezierPath(roundedRect:tag,xRadius:4,yRadius:4).fill()
            label.draw(at:CGPoint(x:tag.minX+6,y:tag.minY+5))
        }
        override func resetCursorRects(){addCursorRect(bounds,cursor:.openHand)}
        override func mouseDown(with event:NSEvent){
            if event.clickCount==2 {controls.studio.fitPhoto();return}
            previous=convert(event.locationInWindow,from:nil)
            pointer=nil
            NSCursor.closedHand.set()
        }
        override func mouseDragged(with event:NSEvent){
            guard let last=previous else{return}
            let p=convert(event.locationInWindow,from:nil)
            previous=p
            controls.studio.pan(CGSize(width:(p.x-last.x)*controls.scale,height:(p.y-last.y)*controls.scale))
        }
        override func mouseUp(with event:NSEvent){
            previous=nil
            NSCursor.openHand.set()
        }
        override func scrollWheel(with event:NSEvent){
            let unit=controls.scale*(event.hasPreciseScrollingDeltas ? 1 : 16)
            controls.studio.pan(CGSize(width:event.scrollingDeltaX*unit,height:event.scrollingDeltaY*unit))
        }
        override func magnify(with event:NSEvent){
            guard event.magnification != 0 else{return}
            controls.studio.magnify(controls.studio.zoom*(1+event.magnification))
        }
        override func mouseMoved(with event:NSEvent){
            if controls.studio.zoom>=8 {pointer=convert(event.locationInWindow,from:nil)}
        }
        override func mouseExited(with event:NSEvent){pointer=nil}
    }
    func makeNSView(context:Context)->Surface {Surface(self)}
    func updateNSView(_ view:Surface,context:Context){
        view.controls=self
        view.needsDisplay=true
    }
}

struct ContactSheet:View {
    let items:[ProofItem]
    let assisted: Bool
    @ViewState private var comparison = 0
    @ViewState private var split = 0.5
    let labels=[0:"A   Neutral",1:"B   Film",2:"C   Assisted neutral",3:"D   Assisted film"]
    var body:some View {
        VStack(spacing:14) {
            if comparison == 0 { grid }
            else {
                let a = comparison == 2 ? 1 : 0
                let b = comparison == 2 || assisted ? 3 : 1
                GeometryReader { geo in
                    let size = items[b].image.size
                    let fit = min(geo.size.width / size.width, geo.size.height / size.height)
                    let w = fit * size.width
                    ZStack(alignment: .leading) {
                        Image(nsImage: items[b].image).resizable().scaledToFit()
                        Image(nsImage: items[a].image).resizable().scaledToFit()
                            .mask(alignment: .leading) { Rectangle().frame(width: w * split) }
                        Rectangle().fill(.white).frame(width: 1).offset(x: w * split)
                        Image(systemName: "arrow.left.and.right").padding(9).background(.black.opacity(0.7), in: Circle())
                            .offset(x: w * split - 16)
                    }.frame(width: w, height: fit * size.height).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { split = min(1, max(0, $0.location.x / w)) })
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                HStack { SmallCap(labels[a] ?? ""); Spacer(); SmallCap(labels[b] ?? "") }
            }
            Picker("Comparison", selection: $comparison) {
                Text("Four up").tag(0)
                Text("Film").tag(1)
                Text("Lab Tech").tag(2)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 280)
        }
    }
    var grid: some View {
        VStack(spacing: 14) {
            ForEach(0..<2,id:\.self){ row in
                HStack(spacing:16){
                    ForEach(items.filter{$0.id/2==row}){ tile in
                        VStack(spacing:6) {
                            Image(nsImage:tile.image).resizable().scaledToFit()
                            SmallCap(labels[tile.id] ?? "")
                        }.frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }
            }
        }
    }
}

struct TestStrips:View {
    let items:[ProofItem]
    @ObservedObject var m:Studio
    var body:some View {
        VStack(spacing:16){
            HStack {
                Text("Select a frame to apply its exposure.").font(.system(size:13)).foregroundStyle(muted)
                Picker("Interval", selection: $m.interval) {
                    Text("Auto").tag(0.0)
                    Text("⅓ EV").tag(FilmOptions.intervals[0])
                    Text("½ EV").tag(FilmOptions.intervals[1])
                    Text("1 EV").tag(FilmOptions.intervals[2])
                }.pickerStyle(.segmented).labelsHidden().frame(width: 260)
                    .onChange(of: m.interval) { _, _ in m.update() }
            }
            HStack(spacing:10){
                ForEach(items){ tile in
                    let item=tile.metadata
                    let delta=item["delta"] ?? 0.0
                    Button {
                        if !m.waiting, m.mode=="strips", let value=item["value"] {
                            m.edit.manual["film_ev"]=value;m.changed()
                        }
                    } label:{
                        VStack(spacing:10){
                            Image(nsImage:tile.image).resizable().scaledToFit()
                            Text(delta==0 ? "Current":String(format:"%+.2f EV",delta))
                                .font(.system(size:15,weight:.medium).monospacedDigit())
                                .foregroundStyle(delta==0 ? AnyShapeStyle(.tint):AnyShapeStyle(.white))
                            Text(String(format:"White %.1f%%  ·  Black %.1f%%",100*(item["near_white"] ?? 0),100*(item["near_black"] ?? 0)))
                                .font(.system(size:11,design:.monospaced)).minimumScaleFactor(0.7).lineLimit(1).foregroundStyle(muted)
                        }.frame(maxWidth:.infinity).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(m.waiting)
                }
            }
        }
    }
}

struct SplitDetail: View {
    @ObservedObject var m: Studio
    let image: NSImage
    let audition: Bool
    @ViewState private var zoom = 3.0
    @ViewState private var start: CGPoint?
    @ViewState private var tile: NSImage?
    @ViewState private var issue = false

    struct Request: Equatable {
        let session: Int, edit: Edit, center: CGPoint, size: CGSize, preview: Bool
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width), h = max(1, geo.size.height)
            let size = m.nativeSize
            let scale = min(w / size.width, h / size.height) * zoom
            let width = max(1, min(size.width, (w / scale).rounded()))
            let height = max(1, min(size.height, (h / scale).rounded()))
            let x = m.scalePoint ?? CGPoint(x: 0.5, y: 0.5)
            let point = CGPoint(x: min(1-width/size.width/2,max(width/size.width/2,x.x)),
                                y: min(1-height/size.height/2,max(height/size.height/2,x.y)))
            let job = Request(session: m.session, edit: m.edit, center: point, size: CGSize(width: width,height: height),
                              preview: audition || max(width,height) > 4096)
            ZStack {
                Image(nsImage: image).resizable().frame(width: size.width*scale, height: size.height*scale)
                    .offset(x: (0.5-point.x)*size.width*scale, y: (0.5-point.y)*size.height*scale)
                if let tile {
                    Image(nsImage: tile).resizable().interpolation(.none).frame(width: width*scale, height: height*scale)
                }
            }.frame(width: w,height: h).clipped().contentShape(Rectangle())
                .gesture(DragGesture().onChanged { delta in
                    if start == nil { start = point }
                    guard let start else { return }
                    m.placeScale(CGPoint(x: start.x - delta.translation.width / scale / size.width,
                                         y: start.y - delta.translation.height / scale / size.height))
                }.onEnded { _ in start = nil })
                .overlay(alignment: .bottom) {
                    HStack {
                        Text(tile != nil ? "Detail" : issue ? "Preview only" : "Preview").font(.caption)
                        Slider(value: $zoom, in: 2...32, step: 1).frame(width: 140)
                        Text("\(Int(zoom))×").monospacedDigit()
                    }.padding(10).background(.black.opacity(0.74), in: Capsule()).padding(10)
                }
                .task(id: job) {
                    tile = nil
                    issue = false
                    guard !job.preview else { return }
                    do {
                        try await Task.sleep(for: .milliseconds(160))
                        let detail = try await m.detailFrame(at: job.center,size: job.size)
                        if !Task.isCancelled { tile = detail }
                    } catch { if !Task.isCancelled { issue = true } }
                }
        }
    }
}
