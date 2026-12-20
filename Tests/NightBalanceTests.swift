import Foundation

@main struct NightBalanceTests {
    static func main() {
        func sample(_ luma:UInt8)->NightBalance { NightBalance(rgba:[luma,luma,luma,255]) }
        precondition(sample(12).shadow > sample(80).shadow)
        precondition(sample(155).ev == 0 && sample(250).ev < 0)
        precondition(NightBalance(rgba:[]).ev == 0)
        let mixed = NightBalance(rgba:[4,4,4,255, 246,246,246,255])
        precondition(mixed.ev < 0 && mixed.shadow == 0)
        for v in 0...255 {
            let result = sample(UInt8(v))
            precondition((-0.38...0.12).contains(result.ev))
        }
        print("PASS adaptive night EV, mixed light, highlight protection and bounds")
    }
}
