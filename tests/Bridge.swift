import Foundation
import AppKit

@main struct BridgeChecks {
    @MainActor static func checkInspection(_ single:Presentation) {
        let studio=Studio()
        studio.originalSize=CGSize(width:11656,height:8742)
        studio.setCrop([0.25, 0, 0.5, 1])
        precondition(studio.nativeSize == CGSize(width: 5828, height: 8742))
        studio.undo()
        precondition(studio.edit.crop == nil)
        studio.undo(true)
        precondition(studio.edit.crop != nil)
        studio.undo()
        studio.presentation=single
        let edit=studio.edit
        for backing in [1.0,2.0] {
            studio.resizeInspection(CGSize(width:900*backing,height:600*backing))
            for mode in ["current","proof","unassisted"] {
                studio.setMode(mode)
                studio.pick(0.4,0.3)
                precondition(studio.mode=="detail" && studio.zoom==1)
                let actual=studio.inspection
                precondition(actual.pixels==[Int(900*backing),Int(600*backing)])
                let origin=actual.origin(studio.point)
                let first=actual.pixel(at:.zero,origin:origin)!
                let second=actual.pixel(at:CGPoint(x:1,y:0),origin:origin)!
                precondition(second.x-first.x==1 && first.y==second.y)
                studio.stepZoom(inward:true)
                precondition(studio.zoom==1.25)
                studio.pan(CGSize(width:-125,height:250))
                let c=studio.inspection.center(studio.point)
                precondition(abs(c.x-4762.4)<0.001 && abs(c.y-2422.6)<0.001)
                studio.stepZoom(inward:false)
                precondition(studio.zoom==1 && studio.inspection.center(studio.point)==c)
                studio.magnify(99)
                precondition(studio.zoom==32)
                studio.pan(CGSize(width:-1e6,height:1e6))
                let edge=studio.inspection
                let corner=CGPoint(x:edge.bounds.width-1,y:0)
                precondition(edge.pixel(at:corner,origin:edge.origin(studio.point))==CGPoint(x:11655,y:0))
                precondition(edge.tilePixels==edge.pixels.map{$0+2})
                studio.fitPhoto()
                precondition(studio.mode==mode && studio.edit==edit)
            }
        }
        let odd=Inspection(source:studio.nativeSize,viewport:CGSize(width:1001,height:713),zoom:1)
        precondition(odd.origin([0.5,0.5])==CGPoint(x:-5328,y:-4014))
        let large=Inspection(source:studio.nativeSize,viewport:CGSize(width:6016,height:3384),zoom:1)
        precondition(large.pixels==[4096,3384] && large.levels.first==1)
        precondition(large.center([1,1])==CGPoint(x:9608,y:7050))
        studio.setMode("current")
        studio.stepZoom(inward:true)
        precondition(studio.zoom==0.5)
        studio.stepZoom(inward:false)
        precondition(studio.mode=="current")
        studio.originalSize=CGSize(width:360,height:240)
        studio.magnify(1)
        studio.stepZoom(inward:true)
        studio.stepZoom(inward:false)
        precondition(studio.mode=="detail" && studio.zoom==1)
    }

    @MainActor
    static func main() throws {
        let engine=PipeEngine()
        let file=CommandLine.arguments[1]
        var edit=Edit()
        edit.subject=[0.39,0.18,0.19,0.24]
        edit.manual["warmth"]=0.11
        edit.locks=["warmth"]
        let (r,frames)=try engine.call(["source":file,"settings":edit.json,"mode":"current","edge":320,"linear_surface":true])
        let theValues=r["resolved"] as! [String:Double]
        precondition(theValues["warmth"]==0.11 && frames.count==1 && frames[0].count>1000)
        let dimensions=r["surface_sizes"] as! [[Int]]
        let picture=surface(frames[0],dimensions[0])
        precondition(picture?.width==320 && picture?.bitsPerComponent==16)
        let json=try JSONSerialization.data(withJSONObject:r["settings"]!)
        var state=try JSONDecoder().decode(Edit.self,from:json)
        state.finish_scale=edit.finish_scale
        precondition(edit==state)
        let (refined,final)=try engine.call(["source":file,"settings":edit.json,"mode":"current","edge":320,"linear_surface":true,"settled":true])
        precondition(refined["settled"] as? Bool == true && final.first?.count==frames.first?.count)
        precondition(refined["resolved"] as? [String:Double]==theValues)
        let (brackets,visible)=try engine.call(["source":file,"settings":edit.json,"mode":"strips","linear_surface":true])
        let candidates=brackets["strips"] as! [[String:Double]]
        precondition(candidates.count==3 && visible.count==3 && candidates.contains{$0["delta"]==0})
        edit.material="reversal"
        let (s,roll)=try engine.call(["source":file,"settings":edit.json,"mode":"compare"])
        let sol=s["resolved"] as! [String:Double]
        precondition(roll.count==4 && sol["print_ev"]==0 && sol["warmth"]==0.11)
        // Retain lazy rows from retired sheets while replacing the presentation.
        // This used to subscript the latest (often single-image) array.
        let tiles=[NSImage(size:NSSize(width:64,height:32)),NSImage(size:NSSize(width:32,height:64))]
        let former=try Presentation([tiles[0],tiles[1],tiles[0]],brackets,mode:"strips")
        let four=try Presentation(tiles+tiles,s,mode:"compare")
        let single=try Presentation([tiles[1]],r,mode:"current")
        checkInspection(single)
        for _ in 0..<1000 {
            var live=former
            let oldRows=live.items
            live=four
            let oldGrid=live.items
            live=single
            precondition(oldRows.last?.metadata["value"]==candidates.last?["value"])
            precondition(oldGrid.last?.id==3 && live.items.count==1)
        }
        let invalid=try? Presentation([tiles[0]],brackets,mode:"strips")
        precondition(invalid==nil)
        let geometry=Inspection(source:CGSize(width:6000,height:4000),viewport:CGSize(width:1680,height:1080),zoom:2)
        precondition(geometry.pixels==[840,540])
        precondition(geometry.center([0.5,0.5],drag:CGSize(width:100,height:-10))==CGPoint(x:2950,y:2005))
        precondition(geometry.center([0,1])==CGPoint(x:420,y:3730))
        edit.filter_81c=true
        edit.finish.gate_mm=90
        for stock in slideStocks {
            edit.slide_stock=stock.0
            for mode in ["strips","compare","detail","current"] {
                let (reply,panels)=try engine.call(["source":file,"settings":edit.json,"mode":mode,
                      "point":[0.99,0.1],"viewport":[190,110],"linear_surface":true])
                var settings=try JSONDecoder().decode(Edit.self,from:JSONSerialization.data(withJSONObject:reply["settings"]!))
                settings.finish_scale=edit.finish_scale
                precondition(settings==edit)
                let sizes=reply["surface_sizes"] as! [[Int]]
                precondition(panels.count==sizes.count)
                let pictures=zip(panels,sizes).map { pair -> NSImage in
                    let cg=surface(pair.0,pair.1)!
                    return NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
                }
                let sheet=try Presentation(pictures,reply,mode:mode)
                if mode=="detail" { precondition(sheet.region?.size==CGSize(width:190,height:110)) }
            }
        }
        edit.material="original"
        let (_,other)=try engine.call(["source":file,"settings":edit.json,"mode":"unassisted","edge":420])
        precondition(other.count==1 && other[0].count>1000)
        // Exercise the 5 additional emulsions, Instant family, Under Review stocks, and Kodak 2383 output.
        for id in ["pro400h", "ektar100", "vision3_250d", "aerocolor125", "fp100c",
                   "gold200", "superia400", "vision3_500t", "velvia50", "eastman_5247"] {
            var e = Edit()
            e.setStock(id)
            precondition(e.stockID == id && e.paper == nil)
            precondition(e.isUnderReview == underReviewStocks.contains(id))
            let (rep, imgs) = try engine.call(["source":file,"settings":e.json,"mode":"current","edge":260,"linear_surface":true])
            precondition(imgs.count == 1 && imgs[0].count > 1000)
            let decoded = try JSONDecoder().decode(Edit.self, from: JSONSerialization.data(withJSONObject: rep["settings"]!))
            precondition(decoded.stockID == id && decoded.paper == nil)
        }
        var cine = Edit()
        cine.paper = "kodak_2383"
        let (cineRep, cineImgs) = try engine.call(["source":file,"settings":cine.json,"mode":"current","edge":260,"linear_surface":true])
        precondition(cineImgs.count == 1 && (cineRep["settings"] as? [String: Any])?["paper"] as? String == "kodak_2383")
        for path in CommandLine.arguments.dropFirst(2) {
            var base=Edit()
            let (shadows,_)=try engine.call(["source":path,"mode":"current","settings":base.json,"edge":360])
            precondition(offerTestStrips(base,shadows))
            base.locks=["film_ev"]
            precondition(!offerTestStrips(base,shadows))
            base=Edit(intent:"silhouette")
            precondition(!offerTestStrips(base,shadows))
            base=Edit()
            base.manual["film_ev"]=1
            precondition(!offerTestStrips(base,shadows))
        }
        print("Desktop transport passed · editable locked subject, negative, reversal, four views, original film.")
    }
}
