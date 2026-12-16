import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

typealias Object = [String:Any]
struct Edit: Codable, Equatable {
    struct Finish: Codable, Equatable {
        var grain = 0.7, halation = 0.7, diffusion = 1.0, gate_mm = 36.0
        var seed = 137
    }
    var material = "negative", assist = true, intent = "auto"
    var slide_stock = "ektachrome100"
    var filter_81c = false
    var stock_grain: Bool?
    var area_grain: Bool? = true
    var subject: [Double]?
    var manual = ["film_ev":0.0,"print_ev":0.0,"warmth":0.0,"tint":0.0]
    var locks: [String] = []
    var finish = Finish()
    var json: Object {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) as? Object) ?? [:]
    }
}

func surface(_ data:Data,_ dimensions:[Int],interpolate:Bool=true) -> CGImage? {
    guard dimensions.count==2,dimensions[0]>0, dimensions[1]>0,
          dimensions[0]<=4096,dimensions[1]<=4096,data.count==dimensions[0]*dimensions[1]*8,
          let provider=CGDataProvider(data:data as CFData),
          let space=CGColorSpace(name:CGColorSpace.linearSRGB) else {return nil}
    let format=CGBitmapInfo.byteOrder16Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue))
    return CGImage(width:dimensions[0],height:dimensions[1],bitsPerComponent:16,bitsPerPixel:64,
                   bytesPerRow:8*dimensions[0],space:space,bitmapInfo:format,provider:provider,decode:nil,
                   shouldInterpolate:interpolate,intent:.relativeColorimetric)
}

struct Problem: LocalizedError {
    var message: String
    init(_ s:String) { message=s }
    var errorDescription: String? { message }
}

let root = Bundle.main.bundleURL.deletingLastPathComponent()
let labDirectory: URL = {
    if let lab = ProcessInfo.processInfo.environment["FC_LAB"], !lab.isEmpty {
        return URL(fileURLWithPath: lab)
    }
    if let file = Bundle.main.url(forResource: "Lab", withExtension: "txt"),
       let lab = try? String(contentsOf: file, encoding: .utf8), !lab.isEmpty {
        return URL(fileURLWithPath: lab)
    }
    return root.deletingLastPathComponent().appendingPathComponent("pocketlab/.pocketlab-local")
}()
let films = [("neutral","Neutral"),("negative","Color negative"),("reversal","Reversal"),("original","Original")]
let slideStocks = [("ektachrome100","Kodak Ektachrome 100"),("provia100f","Fujifilm Provia 100F"),
                   ("velvia100","Fujifilm Velvia 100"),("kodachrome64","Kodak Kodachrome 64")]
let intents = [("auto","Read the scene"),("portrait","Portrait"),("low-key","Low key"),("high-key","High key"),("silhouette","Silhouette"),("preserve","Preserve as metered")]

/// Offer a comparison when the final metering samples still have deep subject
/// shadows and bright highlights. Manual edits invalidate those measurements.
func offerTestStrips(_ edit:Edit, _ reply:Object) -> Bool {
    guard edit.assist, ["auto","portrait"].contains(edit.intent),
          !edit.locks.contains("film_ev"), edit.manual.values.allSatisfy({$0==0}),
          let scene=reply["scene"] as? Object,
          ["face","user"].contains(scene["subject_source"] as? String ?? ""),
          let d=reply["decision"] as? Object,d["status"] as? String=="apply",
          let after=d["after"] as? Object,
          let highlights=after["highlight"] as? Object,
          let white=highlights["L"] as? Double,white>88,
          let subjects=after["subjects"] as? [Object] else{return false}
    return subjects.contains { ($0["L"] as? Double ?? 100)<16 }
}

/// Serial requests keep the renderer, spectral tables and scene evidence alive.
final class PipeEngine: @unchecked Sendable {
    private var child:Process?
    private var writer: FileHandle?
    private var reader: FileHandle?
    private var pending=Data()
    func call(_ payload:Object) throws -> (Object,[Data]) {
        if child?.isRunning != true {
            // Let macOS address the initial file access request to the editor.
            // An interpreter waiting on Documents cannot report a startup error.
            if let path = payload["source"] as? String {
                try FileHandle(forReadingFrom: URL(fileURLWithPath: path)).close()
            }
            pending.removeAll()
            let task=Process(), input=Pipe(), output=Pipe()
            task.executableURL=URL(fileURLWithPath:"/bin/bash")
            task.arguments=[root.appendingPathComponent("native/worker.sh").path]
            task.currentDirectoryURL=root
            task.standardOutput=output;task.standardInput=input
            var env=ProcessInfo.processInfo.environment
            env["FC_LAB"]=labDirectory.path
            env["PATH"]="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
            task.environment=env
            try task.run()
            writer=input.fileHandleForWriting;reader=output.fileHandleForReading;child=task
        }
        var line=try JSONSerialization.data(withJSONObject:payload)
        line.append(10)
        try writer?.write(contentsOf:line)
        while pending.firstIndex(of:10)==nil {
            guard let chunk=reader?.availableData,!chunk.isEmpty else {
                throw Problem("The renderer stopped. Check access to the local Python environment and film profiles. Choose Sample or reopen the photo to retry.")
            }
            pending.append(chunk)
        }
        guard let boundary=pending.firstIndex(of:10) else {throw Problem("Empty response.")}
        let bytes=pending.prefix(upTo:boundary)
        pending.removeSubrange(...boundary)
        guard let response=try JSONSerialization.jsonObject(with:bytes) as? Object else {
            throw Problem("The renderer returned unreadable settings.")
        }
        guard response["ok"] as? Bool == true else {throw Problem(response["error"] as? String ?? "Rendering failed.")}
        let images=try (response["paths"] as? [String] ?? []).map {try Data(contentsOf:URL(fileURLWithPath:$0))}
        return (response,images)
    }
}

/// SwiftUI can evaluate a lazy cell after its parent switched modes. Each
/// item owns its image and metering result for the lifetime of that cell.
struct ProofItem: Identifiable {
    let id: Int
    let image: NSImage
    let metadata: [String:Double]
}

func proofImages(_ frames: [Data], reply: Object, interpolate: Bool = true) throws -> [NSImage] {
    let sizes = reply["surface_sizes"] as? [[Int]] ?? []
    return try frames.enumerated().map { i, data in
        if i < sizes.count, let pixels = surface(data, sizes[i], interpolate: interpolate) {
            return NSImage(cgImage: pixels, size: NSSize(width: pixels.width, height: pixels.height))
        }
        guard let image = NSImage(data: data) else { throw Problem("Could not display the developed photo.") }
        return image
    }
}
struct Presentation {
    let items: [ProofItem]
    let region: CGRect?
    init() { items=[]; region=nil }
    init(_ frames:[NSImage], _ reply:Object, mode:String) throws {
        let expected = mode=="compare" ? 4 : (mode=="strips" ? 3:1)
        let rows=reply["strips"] as? [[String:Double]] ?? []
        guard frames.count==expected, mode != "strips" || rows.count==expected else {
            throw Problem("Incomplete preview. Try the view again.")
        }
        items=frames.enumerated().map { i,image in
            ProofItem(id:i,image:image,metadata:mode=="strips" ? rows[i] : [:])
        }
        if mode=="detail" {
            guard let r=reply["region"] as? [Int], r.count==4, r[2]>0, r[3]>0 else {
                throw Problem("Missing detail coordinates.")
            }
            region=CGRect(x:r[0],y:r[1],width:r[2],height:r[3])
        } else {region=nil}
    }
}

/// Coordinates are in native photo pixels. At 100% one source pixel
/// occupies one display pixel, including on a Retina display.
struct Inspection {
    static let levels:[Double] = [0.25,0.5,0.75,1,1.25,1.5,2,3,4,6,8,12,16,24,32]
    static let maximum = 32.0
    let source: CGSize
    let viewport: CGSize
    let zoom: Double
    var fit: Double { min(viewport.width/source.width,viewport.height/source.height) }
    // Below 1:1 offer only scales that can be covered by one native worker tile.
    var minimum: Double {
        let x = source.width>4096 ? viewport.width/4096 : 0
        let y = source.height>4096 ? viewport.height/4096 : 0
        return min(1,max(0.25,x,y))
    }
    var levels: [Double] {
        Self.levels.filter { $0>=1 || ($0>=minimum && $0>fit) }
    }
    func step(inward:Bool, fromFit:Bool) -> Double? {
        if inward {return levels.first { $0 > (fromFit ? fit : zoom)+0.0001 }}
        return levels.last { $0 < zoom-0.0001 && ($0>fit || fit>=1) }
    }
    // On displays larger than the worker's tile limit keep the inspection
    // area bounded. Never fill the edges of a settled 1:1 view with a proxy.
    var bounds: CGSize {
        CGSize(width:min(viewport.width,4096*zoom),height:min(viewport.height,4096*zoom))
    }
    var pixels: [Int] {
        [bounds.width,bounds.height].map {min(4096,max(1,Int(ceil($0/zoom))))}
    }
    // A fractional centre can leave both edge pixels partially visible.
    var tilePixels:[Int] { pixels.map {min(4096,$0+2)} }
    func center(_ normalized:[Double], drag:CGSize = .zero) -> CGPoint {
        func axis(_ t:Double,_ n:Double,_ length:Double,_ motion:Double) -> Double {
            let half=min(n,length/zoom)/2
            return min(n-half,max(half,min(n-half,max(half,t*n))-motion/zoom))
        }
        return CGPoint(x:axis(normalized[0],source.width,bounds.width,drag.width),
                       y:axis(normalized[1],source.height,bounds.height,drag.height))
    }
    /// Align the photo origin to the display pixel grid, including odd-sized tiles.
    func origin(_ normalized:[Double], drag:CGSize = .zero) -> CGPoint {
        let c=center(normalized,drag:drag)
        return CGPoint(x:-(c.x*zoom-bounds.width/2).rounded(.toNearestOrEven),
                       y:-(c.y*zoom-bounds.height/2).rounded(.toNearestOrEven))
    }
    func pixel(at position:CGPoint, origin:CGPoint) -> CGPoint? {
        let x=floor((position.x-origin.x)/zoom), y=floor((position.y-origin.y)/zoom)
        guard x>=0,y>=0,x<source.width,y<source.height else{return nil}
        return CGPoint(x:x,y:y)
    }
}

@MainActor final class Studio: ObservableObject {
    // History belongs to one original. A restored recipe includes a frozen Lab decision
    // that cannot be recovered from the four displayed offsets alone.
    private struct Snapshot {
        let edit: Edit
        var frozen: Object?
    }
    private var active = Snapshot(edit: Edit())
    private var past: [Snapshot] = []
    private var future: [Snapshot] = []
    private var grouping = false
    private var recordedDrag = false
    var canUndo: Bool { !past.isEmpty && !exporting }
    var canRedo: Bool { !future.isEmpty && !exporting }
    @Published private(set) var session = 0
    @Published private(set) var scalePoint: CGPoint?

    func placeScale(_ point: CGPoint) {
        scalePoint = CGPoint(x: min(1, max(0, point.x)), y: min(1, max(0, point.y)))
    }
    func groupDrag(_ dragging: Bool) {
        grouping = dragging
        recordedDrag = false
    }
    private func remember(frozen: Object? = nil) {
        guard edit != active.edit || frozen != nil else { return }
        if !grouping || !recordedDrag {
            past.append(active)
            if past.count > 100 { past.removeFirst() }
            future.removeAll()
            recordedDrag = grouping
        }
        active = Snapshot(edit: edit, frozen: frozen)
    }
    func undo(_ redo: Bool = false) {
        guard !exporting, let target = redo ? future.popLast() : past.popLast() else { return }
        if redo { past.append(active) } else { future.append(active) }
        active = target
        groupDrag(false)
        edit = target.edit
        session += 1
        fileSaved = nil
        picking = false
        mode = "current"
        update(extra: ["resolve": true])
    }

    // Use the same serial transport and decoded source as Develop. A scale response
    // never changes the primary presentation, recipe, or export eligibility.
    func scaleFrames(axis: String) async throws -> [ProofItem] {
        guard let url = source else { throw Problem("Open a photograph first.") }
        var request: Object = ["source": url.path, "linear_surface": true, "settings": edit.json,
                               "mode": "scale", "axis": axis]
        if let frozen = active.frozen { request["frozen"] = frozen }
        let payload = request, transport = engine
        let (reply, frames): (Object, [Data]) = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try transport.call(payload) })
            }
        }
        try Task.checkCancellation()
        guard let rows = reply["scale"] as? [[String: Double]], rows.count == 5, frames.count == 5,
              rows.allSatisfy({ $0["value"] != nil && $0["delta"] != nil }),
              rows.filter({ $0["delta"] == 0 }).count == 1 else { throw Problem("Incomplete visual scale.") }
        return try proofImages(frames, reply: reply).enumerated().map { index, image in
            ProofItem(id: index, image: image, metadata: rows[index])
        }
    }
    @Published var edit=Edit()
    @Published var presentation=Presentation()
    @Published var zoom=1.0
    @Published var viewport=CGSize(width:1024,height:768)
    private(set) var detailOrigin="current"
    var nativeSize=CGSize(width:1,height:1)
    var overview:NSImage?
    var inspection:Inspection { Inspection(source:nativeSize,viewport:viewport,zoom:zoom) }
    var hasImage:Bool { !presentation.items.isEmpty }
    @Published var name="No photograph"
    @Published var waiting=false
    @Published var settled=false
    @Published var refining=false
    @Published var shadowTradeoff=false
    @Published var exporting=false
    @Published var over=false
    @Published var error=""
    @Published var info=""
    @Published var decision="Choose a photograph to begin."
    @Published var status="ready"
    @Published var subjectText=""
    @Published var meta=""
    @Published var values:[String:Double]=[:]
    @Published var mode="current"
    @Published var picking=false
    @Published var point=[0.5,0.5]
    @Published var source: URL?
    @Published var credit=""
    @Published var fileSaved: URL?
    var next:DispatchWorkItem?
    var queue=DispatchQueue(label:"studio.engine",qos:.userInitiated)
    private let engine=PipeEngine()
    private var number=0
    private var inFlight=false
    private var deferred:(Object,Int)?
    var proofLabel: String {
        switch mode {
        case "strips": return "Click to keep a version. White and black show the fraction near each display limit."
        case "proof": return "Native render · fit to window"
        case "detail": return detailOrigin=="unassisted" ? "Without assist · Drag to pan" : "Drag to pan · Double-click to fit"
        case "compare": return "Four working previews · same starting exposure"
        case "unassisted": return settled ? "Full-size render · manual settings" : "Working preview · manual settings"
        default: return settled ? "Full-size render · fit to window" : "Working preview"
        }
    }
    func load(_ url:URL,credit text:String=""){
        guard !exporting else{return}
        groupDrag(false); past.removeAll(); future.removeAll(); active = Snapshot(edit: Edit())
        session += 1; scalePoint = nil
        presentation=Presentation();overview=nil;zoom=1;detailOrigin="current"
        source=url;name=url.lastPathComponent;credit=text
        point=[0.5,0.5];picking=false;edit=Edit();mode="current"
        meta="";info="";decision="Reading the scene…";status="";subjectText="";values=[:];fileSaved=nil
        update(extra: ["resolve": true])
    }
    func sample(){
        let url=labDirectory.appendingPathComponent("FilmComputerPublicRAWs/p02.raf")
        load(url,credit:"Lamplit portrait · DanielLikesDT · PIXLS.US · CC BY-SA 4.0")
    }
    func open(){
        let panel=NSOpenPanel()
        panel.title="Open a photograph"
        panel.allowsMultipleSelection=false;panel.canChooseDirectories=false
        panel.allowedContentTypes=[.image,.rawImage,.data]
        if panel.runModal() == .OK,let url=panel.url {load(url)}
    }
    func loadRecipe(){
        let panel=NSOpenPanel()
        panel.title="Load the settings for this photograph";panel.allowedContentTypes=[.json]
        if panel.runModal() == .OK,let url=panel.url {mode="current";update(extra:["recipe":url.path],command:"load")}
    }
    func save(tiff:Bool=false,accelerated:Bool=false){
        guard let url=source,!waiting else{return}
        let panel=NSSavePanel()
        panel.title="Export at original size"
        panel.allowedContentTypes=tiff ? [.tiff] : [.png]
        panel.nameFieldStringValue=url.deletingPathExtension().lastPathComponent+"-"+edit.material+(tiff ? ".tif":".png")
        panel.message="Choose a new filename. A replayable .film.json recipe is saved alongside the photo."
        if panel.runModal() == .OK,let out=panel.url {
            guard !FileManager.default.fileExists(atPath:out.path) else {error="Use a new file name to keep your original and previous exports.";return}
            exporting=true;fileSaved=nil;update(extra:["target":out.path,"accelerated":accelerated],command:"export")
        }
    }
    func resizeInspection(_ pixels:CGSize) {
        guard pixels.width>0,pixels.height>0,pixels != viewport else {return}
        viewport=pixels
        if mode=="detail" && !exporting {
            zoom=max(zoom,inspection.minimum)
            update(delay:0.14)
        }
    }
    var canInspect:Bool {
        hasImage && ["current","proof","unassisted","detail"].contains(mode) && !picking && !exporting
    }
    func fitPhoto(){
        if mode=="detail" {setMode(detailOrigin)}
    }
    func stepZoom(inward:Bool){
        guard canInspect else{return}
        if let level=inspection.step(inward:inward,fromFit:mode != "detail") {
            magnify(level)
        } else if !inward && zoom>inspection.fit {fitPhoto()}
    }
    func magnify(_ value:Double){
        guard canInspect,value.isFinite else{return}
        if value<1 && inspection.fit<1 && (value<inspection.minimum || value<=inspection.fit) {
            fitPhoto();return
        }
        let target=min(Inspection.maximum,max(inspection.fit>=1 ? 1:inspection.minimum,value))
        if mode=="detail" && zoom==target && error.isEmpty {return}
        if mode != "detail" {detailOrigin=mode}
        zoom=target
        mode="detail"
        update(delay:0.04)
    }
    func pan(_ pixels:CGSize){
        guard mode=="detail", !exporting else{return}
        let c=inspection.center(point,drag:pixels)
        guard c != inspection.center(point) else{return}
        point=[c.x/nativeSize.width,c.y/nativeSize.height]
        if let r=presentation.region, !waiting, error.isEmpty {
            let origin=inspection.origin(point)
            let visible=CGRect(x:-origin.x/zoom,y:-origin.y/zoom,
                               width:inspection.bounds.width/zoom,height:inspection.bounds.height/zoom)
            if r.contains(visible.intersection(CGRect(origin:.zero,size:nativeSize))) {return}
        }
        update(delay:0.06)
    }
    func setMode(_ value:String){
        if value=="detail" && mode != "detail" {
            detailOrigin=["proof","unassisted"].contains(mode) ? mode : "current"
            zoom=max(zoom,inspection.minimum)
        }
        if value=="compare" && edit.material=="neutral" {error="Select a film before comparing it with Neutral.";return}
        if value=="strips" && edit.locks.contains("film_ev") {error="Unlock film exposure to compare test strips.";return}
        picking=false;mode=value;update()
    }
    func changed(slow:Bool=false){
        remember()
        fileSaved=nil
        if mode=="proof" || mode=="strips" || (mode=="compare" && edit.material=="neutral") {mode="current"}
        if mode=="unassisted" && edit.assist {mode="current"}
        update(delay:slow ? 0.035:0.01)
    }
    func select(_ key:String) { edit.material=key;changed() }
    func lock(_ key:String){
        if edit.locks.contains(key){edit.locks.removeAll{$0==key}}
        else {
            if edit.assist,let current=values[key] {edit.manual[key]=current}
            edit.locks.append(key)
        }
        changed()
    }
    func pick(_ x:CGFloat,_ y:CGFloat){
        guard (!waiting || refining),["current","proof","unassisted"].contains(mode) else{return}
        point=[x,y]
        if picking {
            let w=0.16,h=0.16
            edit.subject=[min(max(x-w/2,0),1-w),min(max(y-h/2,0),1-h),w,h]
            picking=false;edit.assist=true;changed()
        }else{magnify(1)}
    }
    func update(delay:Double=0,extra:Object=[:],command:String?=nil){
        guard let url=source else{return}
        number+=1;next?.cancel();waiting=true;error=""
        refining=extra["settled"] as? Bool == true
        if command != "export" {settled=false;shadowTradeoff=false}
        let index=number
        var req:Object=["source":url.path,"linear_surface":true,"settings":edit.json,"mode":command ?? mode,"point":point]
        if let frozen = active.frozen, edit == active.edit, command != "load" { req["frozen"] = frozen }
        if mode=="detail" && command==nil {
            req["viewport"]=inspection.tilePixels
            req["unassisted"]=detailOrigin=="unassisted"
        }
        for (key,value) in extra{req[key]=value}
        let work=DispatchWorkItem { [weak self] in self?.enqueue(req,index) }
        next=work;DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }
    func enqueue(_ request:Object,_ index:Int){
        guard index==number else{return}
        if inFlight {deferred=(request,index);return}
        inFlight=true
        let transport=engine
        queue.async {
            let result=Result {try transport.call(request)}
            DispatchQueue.main.async {
                self.inFlight=false
                if index==self.number {
                    self.waiting=false;self.exporting=false;self.refining=false
                    do {
                        let (reply,frames)=try result.get()
                        if let path=request["target"] as? String {
                            self.fileSaved=URL(fileURLWithPath:path)
                        }else {
                            let proofs=try proofImages(frames, reply: reply, interpolate: self.mode != "detail")
                            let shown=try Presentation(proofs,reply,mode:self.mode)
                            if request["mode"] as? String=="load",let s=reply["settings"] {
                                self.edit=try JSONDecoder().decode(Edit.self,from:JSONSerialization.data(withJSONObject:s))
                                self.remember(frozen: reply["frozen"] as? Object)
                                self.session += 1; self.fileSaved = nil; self.picking = false
                            }
                            if let p=reply["photo"] as? Object,let w=p["native_width"] as? Int,let h=p["native_height"] as? Int,w>0,h>0 {
                                self.nativeSize=CGSize(width:w,height:h)
                            }
                            if proofs.count==1 && shown.region==nil { self.overview=proofs.first }
                            self.presentation=shown
                            self.settled=reply["settled"] as? Bool == true
                            if !self.settled && ["current","unassisted"].contains(self.mode) {
                                // Never let an older full-size pass replace a newer edit.
                                DispatchQueue.main.asyncAfter(deadline:.now()+0.45) {
                                    guard self.number==index, !self.exporting else{return}
                                    self.update(extra:["settled":true])
                                }
                            }
                            let scene=reply["scene"] as? Object ?? [:]
                            let d=reply["decision"] as? Object ?? [:]
                            let p=reply["photo"] as? Object ?? [:]
                            self.values=reply["resolved"] as? [String:Double] ?? [:]
                            self.status=d["status"] as? String ?? "manual"
                            self.decision=d["reason"] as? String ?? ""
                            self.shadowTradeoff=self.mode=="current" && offerTestStrips(self.edit,reply)
                            let kind=scene["subject_source"] as? String ?? ""
                            if self.scalePoint == nil {
                                let face = (scene["faces"] as? [[Double]])?.first
                                if let box = self.edit.subject ?? face, box.count >= 4 {
                                    self.placeScale(CGPoint(x: box[0]+box[2]/2, y: box[1]+box[3]/2))
                                } else { self.placeScale(CGPoint(x: 0.5, y: 0.5)) }
                            }
                            self.subjectText=["user":"Your selection","face":"Face evidence","scene":"Whole scene"][kind] ?? ""
                            let latitude=p["latitude"] as? String=="raw" ? "RAW":"SDR · limited latitude"
                            self.meta="\(p["native_width"] as? Int ?? 0) × \(p["native_height"] as? Int ?? 0)    \(latitude)"
                            self.info=String(format:"%.2f s",reply["seconds"] as? Double ?? 0)
                        }
                    }catch {self.error=error.localizedDescription}
                }
                if let (r,i)=self.deferred {self.deferred=nil;self.enqueue(r,i)}
            }
        }
    }
}
