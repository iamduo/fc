import SwiftUI
import AppKit
import UniformTypeIdentifiers

let signal=Color(red:1,green:0.63,blue:0.32)
let panel=Color(white:0.124)
let floorColor=Color(white:0.075)
let muted=Color(white:0.68)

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
    var locked:Bool?=nil
    var onLock:(()->Void)?=nil
    var frozen:Bool=false
    var body: some View {
        VStack(spacing:1){
            HStack {
                Text(label).font(.system(size:13))
                Spacer()
                Text(String(format: range.lowerBound<0 ? "%+.2f%@":"%.2f%@",value,unit))
                    .font(.system(size:11,design:.monospaced)).foregroundColor(muted)
                if let state=locked {
                    Button { onLock?() } label:{ Image(systemName:state ? "lock.fill":"lock.open")
                        .frame(width:16,height:18).foregroundColor(state ? signal:muted)}
                        .buttonStyle(.plain).disabled(frozen)
                        .help(state ? "Allow automatic adjustments":"Pin the current value across films")
                }
            }
            Slider(value:$value,in:range,step:0.01).controlSize(.small).tint(Color(white:0.8))
                .accessibilityLabel(label)
        }
    }
}

struct Inspector: View {
    @ObservedObject var m:Studio
    var materialLabel:String {
        switch m.edit.material {
        case "negative":return "Portra 400  /  Portra Endura"
        case "reversal":return "Slide film  /  D50 lightbox"
        case "original":return "Original 01  /  Positive"
        default:return "Neutral  /  sRGB"
        }
    }
    var heading:String {
        ["apply":"Adjusted","abstain":"No recommendation","hold":"Held","manual":"Manual"][m.status] ?? "Measuring"
    }
    func manual(_ key:String) -> Binding<Double> {
        Binding(get:{m.edit.manual[key] ?? 0},set:{m.edit.manual[key]=$0;m.changed(slow:true)})
    }
    func effect(_ k: WritableKeyPath<Edit.Finish,Double>) -> Binding<Double> {
        Binding(get:{m.edit.finish[keyPath:k]},set:{m.edit.finish[keyPath:k]=$0;m.changed(slow:true)})
    }
    func adjustment(_ label:String,_ key:String,_ lo:Double,_ hi:Double,_ unit:String="") -> some View {
        MeterSlider(label:label,value:manual(key),range:lo...hi,unit:unit,locked:m.edit.locks.contains(key),
            onLock:{m.lock(key)},frozen:m.waiting)
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15){
                HStack {
                    SmallCap("Development")
                    Spacer()
                    Button("Reset"){m.edit=Edit(material:m.edit.material);m.picking=false;m.changed()}.buttonStyle(.plain).foregroundStyle(muted)
                }
                Text(materialLabel).font(.system(size:17,weight:.medium)).lineLimit(1).minimumScaleFactor(0.8)
                if m.edit.material=="reversal" {
                    Picker("Stock",selection:Binding(get:{m.edit.slide_stock},set:{m.edit.slide_stock=$0;m.changed()})) {
                        ForEach(slideStocks,id:\.0){stock in Text(stock.1).tag(stock.0)}
                    }
                    Toggle("81C warming filter",isOn:Binding(get:{m.edit.filter_81c},set:{m.edit.filter_81c=$0;m.changed()}))
                        .toggleStyle(.switch).controlSize(.small)
                        .help("Simulates a lens filter before exposure. Lab Tech keeps its existing recommendation.")
                    if m.edit.filter_81c {
                        Text("Spectral simulation · +⅓ stop compensation")
                            .font(.caption).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                    }
                }
                Divider()
                HStack {
                    Text("Lab Tech").font(.system(size:16,weight:.semibold))
                    Spacer()
                    Toggle("Lab Tech",isOn:Binding(get:{m.edit.assist},set:{m.edit.assist=$0;m.changed()}))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                if m.edit.assist {
                    Picker("Intent",selection:Binding(get:{m.edit.intent},set:{m.edit.intent=$0;m.changed()})){
                        ForEach(intents,id:\.0){ i in Text(i.1).tag(i.0) }
                    }.pickerStyle(.menu)
                    HStack(spacing:5) {
                        Button(m.picking ? "Cancel" : (m.edit.subject == nil ? "Mark subject" : "Move subject")){
                            if m.mode != "current"{m.setMode("current")}
                            m.picking.toggle()
                        }.controlSize(.small)
                        if m.edit.subject != nil {
                            Button("Clear"){m.edit.subject=nil;m.picking=false;m.changed()}.controlSize(.small)
                        }
                        Spacer()
                        Text(m.subjectText).font(.caption).lineLimit(1).foregroundStyle(muted)
                    }
                    VStack(alignment:.leading,spacing:7){
                        Text(heading).foregroundStyle(m.status=="apply" ? signal:Color.white).font(.system(size:13,weight:.medium))
                        Text(m.decision).font(.system(size:12)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                        if m.status=="apply" {
                            let d=m.values
                            let e=(d["film_ev"] ?? 0)-(m.edit.manual["film_ev"] ?? 0)
                            let p=(d["print_ev"] ?? 0)-(m.edit.manual["print_ev"] ?? 0)
                            let w=(d["warmth"] ?? 0)-(m.edit.manual["warmth"] ?? 0)
                            let t=(d["tint"] ?? 0)-(m.edit.manual["tint"] ?? 0)
                            Text(String(format:m.edit.material=="negative" ? "Film %+.2f     Paper %+.2f":"Film %+.2f",e,p)).font(.system(size:11,design:.monospaced))
                            if abs(w) + abs(t) > 0.005 {
                                Text(String(format:"Warm %+.2f     Tint  %+.2f",w,t)).font(.system(size:11,design:.monospaced))
                            }
                        }
                        if m.shadowTradeoff {
                            Text("The subject is still in deep shadow. More exposure may lose bright detail.")
                                .font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
                            Button("Compare test strips"){m.setMode("strips")}.buttonStyle(.plain).foregroundStyle(signal)
                        }
                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:7))
                }
                Divider()
                HStack {
                    SmallCap("Manual offsets")
                    Spacer()
                    Button("Zero"){m.edit.manual=Edit().manual;m.changed()}.buttonStyle(.plain).foregroundStyle(muted)
                }
                adjustment("Film exposure","film_ev",-3,3," EV")
                if m.edit.material=="negative"{ adjustment("Paper exposure","print_ev",-2,2," EV").help("More exposure on the paper makes a darker print.") }
                adjustment("Warmth","warmth",-0.6,0.6)
                adjustment("Tint","tint",-0.45,0.45)
                if m.edit.material != "neutral" {
                    Divider()
                    HStack {
                        SmallCap("Film format")
                        Spacer()
                        Picker("Gate",selection:effect(\.gate_mm)){
                            Text("16 mm").tag(16.0);Text("36 mm").tag(36.0);Text("56 mm").tag(56.0);Text("90 mm").tag(90.0)
                        }.labelsHidden().frame(width:102)
                    }
                    Text("The long edge of the virtual film frame. Larger formats show finer grain and narrower halos.")
                        .font(.caption).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                    MeterSlider(label:"Grain",value:effect(\.grain),range:0...2)
                    MeterSlider(label:"Halation",value:effect(\.halation),range:0...2)
                    MeterSlider(label:"Diffusion",value:effect(\.diffusion),range:0...2)
                }
                Divider()
                Button("Load recipe…"){m.loadRecipe()}.buttonStyle(.plain).foregroundStyle(muted).disabled(m.waiting)
                Text("A recipe accompanies every export. Switch films to keep your offsets, or lock a value to protect it from automatic changes.")
                    .font(.caption).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            }.padding(20)
        }.frame(width:306).background(panel)
    }
}

struct Picture:View {
    @ObservedObject var m:Studio
    let image:NSImage
    var body:some View{
        GeometryReader { geo in
            let fit=min(geo.size.width/image.size.width,geo.size.height/image.size.height)
            let w=fit*image.size.width,h=fit*image.size.height
            Image(nsImage:image).resizable().interpolation(.high).frame(width:w,height:h)
                .overlay {
                    if let r=m.edit.subject, m.edit.assist, m.mode=="current" {
                        Rectangle().stroke(signal.opacity(0.9),lineWidth:1.5)
                            .frame(width:r[2]*w,height:r[3]*h).position(x:(r[0]+r[2]/2)*w,y:(r[1]+r[3]/2)*h)
                    }
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded{ event in
                    m.pick(event.location.x/w,event.location.y/h)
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

struct ZoomBar:View {
    @ObservedObject var m:Studio
    func preset(_ label:String,selected:Bool,action:@escaping ()->Void) -> some View {
        Button(action:action){
            Text(label).frame(width:37,height:24)
                .foregroundStyle(selected ? signal:Color.white)
                .background(selected ? signal.opacity(0.13):Color.clear,in:RoundedRectangle(cornerRadius:4))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var body:some View {
        let detail=m.mode=="detail"
        let s=m.inspection
        HStack(spacing:3){
            preset("Fit",selected:!detail){m.fitPhoto()}
                .keyboardShortcut("0").help("Fit photograph to window (⌘0)")
            preset("1:1",selected:detail && m.zoom==1){m.magnify(1)}
                .keyboardShortcut("1").accessibilityLabel("Actual pixels")
                .help("One photo pixel per display pixel (⌘1)")
            Divider().frame(height:15).padding(.horizontal,3)
            Button {m.stepZoom(inward:false)} label:{
                Image(systemName:"minus").frame(width:26,height:24).contentShape(Rectangle())
            }.keyboardShortcut("-").disabled(!detail || (s.fit>=1 && m.zoom<=1))
                .accessibilityLabel("Zoom out").help("Zoom out (⌘−)")
            Menu {
                ForEach(s.levels,id:\.self){level in
                    Button("\(Int(level*100))%"){m.magnify(level)}
                }
            } label:{
                Text(String(format:"%.0f%%",100*(detail ? m.zoom:s.fit))).frame(minWidth:46)
            }.menuStyle(.borderlessButton).frame(width:70).help("Zoom level")
            Button {m.stepZoom(inward:true)} label:{
                Image(systemName:"plus").frame(width:26,height:24).contentShape(Rectangle())
            }.keyboardShortcut("=").disabled(s.step(inward:true,fromFit:!detail)==nil)
                .accessibilityLabel("Zoom in").help("Zoom in (⌘=)")
        }.buttonStyle(.plain).font(.system(size:12,weight:.medium,design:.monospaced))
            .padding(3).background(Color.white.opacity(0.075),in:RoundedRectangle(cornerRadius:6)).fixedSize()
    }
}

struct ContactSheet:View {
    let items:[ProofItem]
    let labels=[0:"A   Neutral",1:"B   Film",2:"C   Assisted neutral",3:"D   Assisted film"]
    var body:some View {
        VStack(spacing:14) {
            ForEach(0..<2,id:\.self){ row in
                HStack(spacing:16){
                    ForEach(items.filter{$0.id/2==row}){ tile in
                        VStack(alignment:.leading,spacing:6) {
                            Image(nsImage:tile.image).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
                            SmallCap(labels[tile.id] ?? "")
                        }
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
        VStack(alignment:.leading,spacing:14){
            Text("Choose the light").font(.system(size:22,design:.serif))
            Text("These are manual film exposure trials. Inspect the bright areas as well as the subject.")
                .font(.system(size:13)).foregroundStyle(muted)
            HStack(spacing:10){
                ForEach(items){ tile in
                    let item=tile.metadata
                    let delta=item["delta"] ?? 0.0
                    Button {
                        if !m.waiting, m.mode=="strips", let value=item["value"] {
                            m.edit.manual["film_ev"]=value;m.fileSaved=nil;m.setMode("current")
                        }
                    } label:{
                        VStack(alignment:.leading,spacing:8){
                            Image(nsImage:tile.image).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
                            Text(delta==0 ? "Keep current":String(format:"%+.2f EV",delta))
                                .font(.system(size:14,weight:.medium)).foregroundStyle(delta==0 ? Color.white:signal)
                            Text(String(format:"White %.1f%%  ·  Black %.1f%%",100*(item["near_white"] ?? 0),100*(item["near_black"] ?? 0)))
                                .font(.system(size:11,design:.monospaced)).minimumScaleFactor(0.7).lineLimit(1).foregroundStyle(muted)
                        }.padding(.bottom,10).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(m.waiting)
                }
            }
        }
    }
}

struct Desktop:View {
    @StateObject private var m=Studio()
    @Environment(\.displayScale) private var scale
    var toolbar:some View {
        HStack(spacing:18){
            HStack(spacing:9){
                Image(systemName:"film").font(.system(size:20)).foregroundStyle(signal)
                Text("Film Computer").font(.custom("Avenir Next",size:21))
            }
            Divider().frame(height:19)
            Button {m.open()} label:{Label("Open",systemImage:"folder")}.keyboardShortcut("o")
            Button("Sample"){m.sample()}.buttonStyle(.plain).foregroundStyle(muted)
            Spacer()
            if m.waiting {
                ProgressView().controlSize(.small)
                Text(m.exporting ? "Exporting…" : (m.refining ? "Refining…" : "Developing…")).foregroundStyle(muted)
            }else if let saved=m.fileSaved{
                Button("Show export"){NSWorkspace.shared.activateFileViewerSelecting([saved])}.buttonStyle(.plain).foregroundColor(signal)
            }
            Menu("Export edit"){
                Button("Fast TIFF and recipe…"){m.save(tiff:true,accelerated:true)}
                Divider()
                Button("Reference PNG and recipe…"){m.save()}.keyboardShortcut("e")
                Button("Reference TIFF and recipe…"){m.save(tiff:true)}
            }.menuStyle(.borderedButton).fixedSize().disabled(!m.hasImage || m.waiting || !m.error.isEmpty)
        }.padding(.horizontal,20).frame(height:58).background(panel)
    }
    var canvas:some View {
        VStack(spacing:14) {
            HStack(spacing:10){
                Text(m.name).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(m.meta).font(.system(size:11,design:.monospaced)).foregroundColor(muted)
            }
            ZStack {
                let sheet=m.presentation
                if m.mode=="detail" && m.hasImage {
                    GeometryReader { geo in
                        let area=m.inspection.bounds
                        InspectionSurface(studio:m,scale:scale)
                            .frame(width:area.width/scale,height:area.height/scale)
                            .frame(width:geo.size.width,height:geo.size.height)
                    }
                }
                else if sheet.items.count==4 {ContactSheet(items:sheet.items)}
                else if sheet.items.count==3 {TestStrips(items:sheet.items,m:m)}
                else if let photo=sheet.items.first {
                    Picture(m:m,image:sheet.region==nil ? photo.image : m.overview ?? photo.image)
                }
                else if m.waiting {VStack(spacing:14){ProgressView();Text("Preparing the first proof…").foregroundStyle(muted)}}
                else {
                    VStack(spacing:16){
                        Image(systemName:"photo.on.rectangle.angled").font(.system(size:38,weight:.thin))
                        Text("Open a photograph").font(.system(size:30,weight:.regular,design:.serif))
                        Button("Choose file…"){m.open()}.controlSize(.large)
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(GeometryReader {geo in
                let size=CGSize(width:geo.size.width*scale,height:geo.size.height*scale)
                Color.clear.onChange(of:size,initial:true){_,pixels in m.resizeInspection(pixels)}
            })
            HStack {
                if m.picking {Text("Click the area to protect").foregroundStyle(signal)}
                else {Text(m.proofLabel).lineLimit(1).foregroundStyle(muted)}
                Spacer()
                if m.canInspect { ZoomBar(m:m) }
                Text(m.info).foregroundStyle(muted).monospacedDigit()
            }.font(.caption)
            if !m.credit.isEmpty {
                Link(m.credit,destination:URL(string:"https://discuss.pixls.us/t/playing-with-different-light-colors/48178")!)
                    .font(.system(size:10)).foregroundStyle(muted)
            }
            if m.hasImage {
                Picker("View",selection:Binding(get:{m.mode},set:{m.setMode($0)})){
                    ForEach(modes,id:\.0){ mode in Text(mode.1).tag(mode.0)}
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:795)
                HStack(spacing:10){
                    ForEach(films,id:\.0){ film in
                        Button {m.select(film.0)} label:{
                            HStack(spacing:6) {
                                if m.edit.material==film.0 {Circle().fill(signal).frame(width:5,height:5)}
                                Text(film.1).font(.system(size:13,weight:.medium))
                            }.frame(maxWidth:.infinity).padding(.vertical,11)
                                .background(Color.white.opacity(m.edit.material==film.0 ? 0.13:0.04),in:RoundedRectangle(cornerRadius:5))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    var body: some View {
        VStack(spacing:0) {
            toolbar
            Divider()
            if !m.error.isEmpty {
                HStack {Text(m.error).lineLimit(3);Spacer();Button("Dismiss"){m.error=""}}
                    .padding(12).background(signal.opacity(0.14))
            }
            HStack(spacing:0){
                canvas
                if m.hasImage {Divider();Inspector(m:m)}
            }
        }.frame(minWidth:1000,minHeight:710).background(floorColor)
            .overlay {if m.over {Rectangle().stroke(signal,lineWidth:4)}}
            .disabled(m.exporting)
            .tint(signal).preferredColorScheme(.dark)
            .onDrop(of:[UTType.fileURL],isTargeted:$m.over){items in
                guard !m.exporting,let item=items.first else{return false}
                _=item.loadObject(ofClass:URL.self){url,_ in if let u=url{ DispatchQueue.main.async {m.load(u)} } }
                return true
            }
            .onAppear {if m.source == nil {m.sample()}}
    }
}

#if !FIELD
@main struct FilmComputerApp:App {
    var body:some Scene {
        Window("Film Computer",id:"studio"){Desktop()}
            .defaultSize(width:1310,height:880).windowStyle(.hiddenTitleBar)
    }
}
#endif
