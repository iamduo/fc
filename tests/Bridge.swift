import Foundation
import AppKit

@main struct BridgeChecks {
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
        let state=try JSONDecoder().decode(Edit.self,from:json)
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
                let settings=try JSONDecoder().decode(Edit.self,from:JSONSerialization.data(withJSONObject:reply["settings"]!))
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
