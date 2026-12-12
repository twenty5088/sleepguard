/// 只給呼吸器配對（SRP-6a、2048 位元）用的最小無號大數：32 位元 limb、小端序、不含前導 0。
public struct BigUInt: Equatable, Comparable, Sendable {
    private(set) var limbs: [UInt32]

    init(limbs: [UInt32]) {
        self.limbs = limbs
        while let last = self.limbs.last, last == 0 { self.limbs.removeLast() }
    }

    public init(_ v: UInt64) {
        self.init(limbs: [UInt32(truncatingIfNeeded: v), UInt32(truncatingIfNeeded: v >> 32)])
    }

    public init(bigEndian bytes: [UInt8]) {
        var l: [UInt32] = []
        l.reserveCapacity(bytes.count / 4 + 1)
        var end = bytes.count
        while end > 0 {
            let start = max(0, end - 4)
            var w: UInt32 = 0
            for b in bytes[start..<end] { w = w << 8 | UInt32(b) }
            l.append(w)
            end = start
        }
        self.init(limbs: l)
    }

    /// 大端序位元組；padTo 指定時前面補 0 到該長度（數值本身較長時不截斷）。
    public func bigEndian(padTo: Int? = nil) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(limbs.count * 4)
        for w in limbs.reversed() {
            out += [UInt8(w >> 24 & 0xFF), UInt8(w >> 16 & 0xFF), UInt8(w >> 8 & 0xFF), UInt8(w & 0xFF)]
        }
        let firstNonZero = out.firstIndex { $0 != 0 } ?? out.count
        out.removeFirst(firstNonZero)
        if let padTo, out.count < padTo { out = [UInt8](repeating: 0, count: padTo - out.count) + out }
        return out
    }

    public var isZero: Bool { limbs.isEmpty }

    var bitWidth: Int {
        guard let top = limbs.last else { return 0 }
        return (limbs.count - 1) * 32 + (32 - top.leadingZeroBitCount)
    }

    func bit(_ i: Int) -> Bool {
        let idx = i / 32
        return idx < limbs.count && (limbs[idx] >> UInt32(i % 32)) & 1 == 1
    }

    public static func < (a: BigUInt, b: BigUInt) -> Bool {
        if a.limbs.count != b.limbs.count { return a.limbs.count < b.limbs.count }
        for i in stride(from: a.limbs.count - 1, through: 0, by: -1) where a.limbs[i] != b.limbs[i] {
            return a.limbs[i] < b.limbs[i]
        }
        return false
    }

    public static func + (a: BigUInt, b: BigUInt) -> BigUInt {
        let n = max(a.limbs.count, b.limbs.count)
        var out = [UInt32](repeating: 0, count: n + 1)
        var carry: UInt64 = 0
        for i in 0..<n {
            let x = UInt64(i < a.limbs.count ? a.limbs[i] : 0) + UInt64(i < b.limbs.count ? b.limbs[i] : 0) + carry
            out[i] = UInt32(truncatingIfNeeded: x)
            carry = x >> 32
        }
        out[n] = UInt32(carry)
        return BigUInt(limbs: out)
    }

    /// 需 a ≥ b。
    public static func - (a: BigUInt, b: BigUInt) -> BigUInt {
        precondition(!(a < b), "BigUInt 減法結果為負")
        var out = a.limbs
        var borrow: Int64 = 0
        for i in 0..<out.count {
            var x = Int64(out[i]) - Int64(i < b.limbs.count ? b.limbs[i] : 0) - borrow
            if x < 0 { x += 1 << 32; borrow = 1 } else { borrow = 0 }
            out[i] = UInt32(x)
        }
        return BigUInt(limbs: out)
    }

    public static func * (a: BigUInt, b: BigUInt) -> BigUInt {
        guard !a.isZero, !b.isZero else { return BigUInt(0) }
        var out = [UInt32](repeating: 0, count: a.limbs.count + b.limbs.count)
        for i in 0..<a.limbs.count {
            var carry: UInt64 = 0
            let ai = UInt64(a.limbs[i])
            for j in 0..<b.limbs.count {
                let x = UInt64(out[i + j]) + ai * UInt64(b.limbs[j]) + carry
                out[i + j] = UInt32(truncatingIfNeeded: x)
                carry = x >> 32
            }
            out[i + b.limbs.count] = UInt32(carry)
        }
        return BigUInt(limbs: out)
    }
}

/// 固定奇數模數的 Montgomery 乘法（CIOS）。輸入需小於 R = 2^(32·limb 數)。
public struct Montgomery: Sendable {
    public let modulus: BigUInt
    private let n: [UInt32]
    private let s: Int
    private let nPrime: UInt32
    private let r2: [UInt32]
    private let one: [UInt32]

    public init(modulus: BigUInt) {
        precondition(modulus.bit(0), "Montgomery 需要奇數模數")
        self.modulus = modulus
        n = modulus.limbs
        s = n.count
        // n0 的 2^32 反元素（牛頓法，每次精度加倍），取負。
        var x: UInt32 = 1
        for _ in 0..<5 { x = x &* (2 &- n[0] &* x) }
        nPrime = 0 &- x
        // R² mod N：從 1 連續加倍 2·32·s 次。
        var v = BigUInt(1)
        for _ in 0..<(64 * n.count) {
            v = v + v
            if !(v < modulus) { v = v - modulus }
        }
        let size = n.count
        func padded(_ b: BigUInt) -> [UInt32] { b.limbs + [UInt32](repeating: 0, count: size - b.limbs.count) }
        r2 = padded(v)
        one = padded(BigUInt(1))
    }

    private func pad(_ x: BigUInt) -> [UInt32] {
        precondition(x.limbs.count <= s, "數值超過 Montgomery 範圍")
        return x.limbs + [UInt32](repeating: 0, count: s - x.limbs.count)
    }

    /// a·b·R⁻¹ mod N。
    private func mul(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var t = [UInt32](repeating: 0, count: s + 2)
        for i in 0..<s {
            var c: UInt64 = 0
            let ai = UInt64(a[i])
            for j in 0..<s {
                let x = UInt64(t[j]) + ai * UInt64(b[j]) + c
                t[j] = UInt32(truncatingIfNeeded: x)
                c = x >> 32
            }
            var x = UInt64(t[s]) + c
            t[s] = UInt32(truncatingIfNeeded: x)
            t[s + 1] = UInt32(truncatingIfNeeded: x >> 32)
            let m = UInt64(t[0] &* nPrime)
            x = UInt64(t[0]) + m * UInt64(n[0])
            c = x >> 32
            for j in 1..<s {
                x = UInt64(t[j]) + m * UInt64(n[j]) + c
                t[j - 1] = UInt32(truncatingIfNeeded: x)
                c = x >> 32
            }
            x = UInt64(t[s]) + c
            t[s - 1] = UInt32(truncatingIfNeeded: x)
            x = UInt64(t[s + 1]) + (x >> 32)
            t[s] = UInt32(truncatingIfNeeded: x)
            t[s + 1] = 0
        }
        // 結果 < 2N：大於等於 N 時減一次。
        var geq = t[s] != 0
        if !geq {
            geq = true
            for i in stride(from: s - 1, through: 0, by: -1) where t[i] != n[i] {
                geq = t[i] > n[i]
                break
            }
        }
        if geq {
            var borrow: Int64 = 0
            for i in 0..<s {
                var d = Int64(t[i]) - Int64(n[i]) - borrow
                if d < 0 { d += 1 << 32; borrow = 1 } else { borrow = 0 }
                t[i] = UInt32(d)
            }
        }
        return Array(t[0..<s])
    }

    /// x mod N（x < R）。
    public func reduce(_ x: BigUInt) -> BigUInt { BigUInt(limbs: mul(mul(pad(x), r2), one)) }

    /// a·b mod N（a、b < R）。
    public func mulMod(_ a: BigUInt, _ b: BigUInt) -> BigUInt {
        let am = mul(pad(a), r2)
        let bm = mul(pad(b), r2)
        return BigUInt(limbs: mul(mul(am, bm), one))
    }

    /// base^exp mod N（base < R；exp 任意長度）。
    public func modPow(_ base: BigUInt, _ exp: BigUInt) -> BigUInt {
        let bm = mul(pad(base), r2)
        var r = mul(one, r2)
        for i in stride(from: exp.bitWidth - 1, through: 0, by: -1) {
            r = mul(r, r)
            if exp.bit(i) { r = mul(r, bm) }
        }
        return BigUInt(limbs: mul(r, one))
    }
}
