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
                    if m.mode=="detail" {m.setMode("current")}
                    else { m.pick(event.location.x/w,event.location.y/h) }
                })
                .frame(width:geo.size.width,height:geo.size.height)
        }
    }
}
struct DetailView:View {
    @ObservedObject var m:Studio
    @Environment(\.displayScale) private var scale
    @GestureState private var drag = CGSize.zero
    @GestureState private var magnification = 1.0
    var body:some View {
        GeometryReader { geo in
            let s=m.inspection
            let center=s.center(m.point,drag:CGSize(width:drag.width*scale,height:drag.height*scale))
            let factor=min(8,max(1,m.zoom*magnification))/scale
            let dx=(geo.size.width*scale/2-center.x*factor*scale).rounded()/scale
            let dy=(geo.size.height*scale/2-center.y*factor*scale).rounded()/scale
            ZStack(alignment:.topLeading) {
                if let overview=m.overview {
                    Image(nsImage:overview).resizable().interpolation(.high)
                        .frame(width:s.source.width*factor,height:s.source.height*factor)
                        .offset(x:dx,y:dy)
                }
                if let crop=m.presentation.region,let tile=m.presentation.items.first {
                    Image(nsImage:tile.image).resizable().interpolation(.none)
                        .frame(width:crop.width*factor,height:crop.height*factor)
                        .offset(x:dx+crop.minX*factor,y:dy+crop.minY*factor)
                }
            }
            .frame(width:geo.size.width,height:geo.size.height,alignment:.topLeading)
            .clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:2).updating($drag){v,state,_ in state=v.translation}
                .onEnded{v in m.pan(CGSize(width:v.translation.width*scale,height:v.translation.height*scale))})
            .simultaneousGesture(MagnifyGesture().updating($magnification){v,state,_ in state=v.magnification}
                .onEnded{v in m.magnify(m.zoom*v.magnification)})
            .onTapGesture(count:2){m.setMode("current")}
        }
    }
}

struct ZoomBar:View {
    @ObservedObject var m:Studio
    var body:some View {
        HStack(spacing:8){
            Button("Fit"){m.setMode("current")}.keyboardShortcut("0")
                .foregroundStyle(m.mode=="detail" ? muted:signal)
            Button {m.magnify(m.zoom/2)} label:{Image(systemName:"minus").frame(width:18,height:20)}
                .keyboardShortcut("-").disabled(m.mode != "detail").help("Zoom out")
            ForEach([1,2,4,8],id:\.self){level in
                Button("\(level*100)%"){m.magnify(Double(level))}
                    .foregroundStyle(m.mode=="detail" && m.zoom==Double(level) ? signal:Color.white)
                    .help(level==1 ? "One photo pixel per display pixel" : "Inspect at \(level)×")
            }
            Button {m.magnify(m.mode=="detail" ? m.zoom*2 : 1)} label:{Image(systemName:"plus").frame(width:18,height:20)}
                .keyboardShortcut("=").disabled(m.mode=="detail" && m.zoom>=8).help("Zoom in")
        }.buttonStyle(.plain).font(.system(size:11,weight:.medium,design:.monospaced)).fixedSize()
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
                if m.mode=="detail" && m.hasImage {DetailView(m:m)}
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
                else {Text(m.proofLabel).foregroundStyle(muted)}
                Spacer()
                if m.hasImage && ["current","proof","detail"].contains(m.mode) && !m.picking {
                    ZoomBar(m:m)
                    if m.mode=="detail" && ![1.0,2.0,4.0,8.0].contains(m.zoom) {
                        Text(String(format:"%.0f%%",100*m.zoom)).foregroundStyle(signal)
                    }
                }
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

@main struct FilmComputerApp:App {
    var body:some Scene {
        Window("Film Computer",id:"studio"){Desktop()}
            .defaultSize(width:1310,height:880).windowStyle(.hiddenTitleBar)
    }
}
