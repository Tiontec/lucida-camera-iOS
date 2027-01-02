import Foundation

@main
enum ZoomMotionTests {
    static func measure(_ from:CGFloat,_ to:CGFloat,rate:Int) -> Double {
        var s = ZoomMotion(lower:0.5,upper:100,initial:from)
        s.tap(to)
        precondition(s.selection == to && s.camera == from)
        let dt = 1.0 / Double(rate)
        var first = 0.0, last = 0.0
        for i in 1...rate*3 {
            let previous = s.camera
            s.advance(dt)
            precondition((s.camera-previous)*(to-from) >= 0)
            precondition((min(from,to)...max(from,to)).contains(s.camera))
            precondition(abs(log(s.camera/previous)) <= 10.5*dt + 0.00001)
            let progress = (s.camera-from)/(to-from)
            if progress >= 0.1 && first == 0 { first = Double(i)*dt }
            if progress >= 0.9 && last == 0 { last = Double(i)*dt }
        }
        precondition(s.camera == to && s.dial == to && !s.isMoving)
        return last-first
    }

    static func checkFraming() {
        for threshold:CGFloat in [10,20,25,30,50,80,100] {
            for unit:CGFloat in [1,2,1/3,1/5] {
                for hi:CGFloat in [6,16,128] {
                    var last:CGFloat = 0
                    for i in 50...10000 {
                        let zoom = CGFloat(i) / 100
                        let plan = ZoomFraming(zoom:zoom,hardwarePerUnit:unit,threshold:threshold,minimum:1,maximum:hi)
                        precondition(plan.hardware >= last && plan.hardware <= hi && plan.crop >= 1)
                        precondition(last == 0 || plan.hardware-last <= unit * 0.010001)
                        precondition(abs(plan.crop * plan.hardware - max(1,zoom * unit)) < 0.000001)
                        precondition(plan.overview == (zoom >= threshold))
                        last = plan.hardware
                    }
                }
            }
        }
        print("835,884 framing samples: continuous hardware zoom, crop and overview OK")
    }

    static func checkWideCrossover() {
        for fps in [24,30,60,120] {
            for (start,end) in [(1.0,0.5),(0.5,1.0)] {
                var x = CGFloat(start)
                for _ in 0..<fps {
                    let next = WideZoom.next(current:x,target:CGFloat(end),fps:fps)
                    precondition((next-x)*CGFloat(end-start) >= 0)
                    precondition(abs(log(next/x)) <= 3.2 / CGFloat(fps) + 0.00001)
                    x = next
                }
                precondition(x == CGFloat(end))
            }
        }
        var drag = ZoomMotion(lower:0.5,upper:100,initial:1)
        drag.follow(0.5)
        for _ in 0..<8 { drag.advance(1/120) }
        let before = drag.camera
        drag.advance(0.217)
        precondition(drag.camera < before && log(before / drag.camera) <= 3.2/24 + 0.00001)
        let box = ZoomMailbox(), q = DispatchQueue(label:"test.zoom.frame")
        var calls = [CGFloat]()
        q.suspend()
        for i in 1...60 {
            box.follow(1 - CGFloat(i)/120)
            box.frame(on:q) { calls.append($0); return true }
        }
        q.resume()
        q.sync {}
        precondition(calls == [0.5])
        box.frame(on:q) { calls.append($0); box.follow(1); return false }
        q.sync {}
        box.frame(on:q) { calls.append($0); return false }
        q.sync {}
        precondition(calls == [0.5,0.5,1])
        precondition(!box.frame(on:q) { _ in fatalError("idle") })
        box.follow(0.5)
        q.suspend()
        box.frame(on:q) { _ in fatalError("stale session") }
        box.value = 1
        q.resume()
        q.sync {}
        print("PASS wide lens, delayed frame, coalescing, reversal and session reset")
    }

    static func main() {
        checkFraming()
        checkWideCrossover()
        for hz in [24,30,60,90,120] {
            for (a,b) in [(0.5,1.0),(1.0,0.5),(1.0,3.0),(0.5,3.0),(3.0,0.5)] {
                let ms = 1000*measure(CGFloat(a),CGFloat(b),rate:hz)
                precondition(abs(ms-(b>a ? 336:280)) < 1000/Double(hz)+5)
                if hz == 60 { print("Tap \(a) → \(b) 10–90% \(Int(ms.rounded())) ms") }
            }
            _ = measure(0.5,10,rate:hz)
            _ = measure(0.5,15,rate:hz)
            _ = measure(0.5,100,rate:hz)
            _ = measure(100,0.5,rate:hz)
        }
        var s = ZoomMotion(lower:0.5,upper:30,initial:1)
        s.tap(9)
        for _ in 0..<8 { s.advance(1/60) }
        let mid = s.camera
        s.tap(0.5)
        precondition(s.camera == mid)
        s.advance(1/60)
        precondition(s.camera < mid)
        for _ in 0..<120 { s.advance(1/60) }
        precondition(s.camera == 0.5)
        s.follow(9)
        s.advance(1/60)
        precondition(s.camera > 0.5 && s.camera < s.dial && s.dial < 9)
        for _ in 0..<150 { s.advance(1/60) }
        precondition(s.camera == 9 && !s.isMoving)
        var a = ZoomMotion(lower:0.5,upper:30,initial:1)
        var b = a
        for target:CGFloat in [2,4,9,0.5,3,1,0.55,30,5] {
            a.follow(target); b.follow(target)
            a.advance(1/30)
            for _ in 0..<4 { b.advance(1/120) }
            precondition(abs(a.camera-b.camera)<0.001 && abs(a.dial-b.dial)<0.001)
        }
        for i in 1...500 {
            a.follow(i%3 == 1 ? 999:0)
            a.advance([0.011,0.028,0.004,0.031,0.150][i%5])
            precondition((0.5...30).contains(a.camera) && (0.5...30).contains(a.dial))
        }
        let marks = [0.5,1,2,3,5,10,15,20,25,30].map { log(CGFloat($0)) }
        var g = ZoomGesture(zoom:1,lower:0.5,upper:30,logStops:marks,width:390,sweep:30,time:0)
        let x = g.move(points:2,time:0.06)
        precondition(x < 1.02 && g.released(at:0.15,cancelled:false) == 1)
        _ = g.move(points:400,time:0.2)
        precondition(g.edgeOffset>0)
        precondition(g.move(points:-24,time:0.23)<30)
        let idle = g.released(at:0.4,cancelled:false)
        precondition(abs(idle/g.released(at:0.23,cancelled:false)-1)<0.1)
        let box = ZoomMailbox(), q = DispatchQueue(label:"test.zoom")
        var calls = [CGFloat]()
        q.suspend()
        for i in 1...500 { box.send(CGFloat(i),on:q) { calls.append($0) } }
        q.resume()
        q.sync {}
        precondition(calls == [500] && box.value == 500)
        print("PASS zoom timing, range, reversal, irregular frames, drag, detents and coalescing")
    }
}
