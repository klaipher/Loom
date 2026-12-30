import Foundation


typealias FW = SIMD4<Float>
typealias IW = SIMD4<Int32>
let p2Lanes = 4
let p2ColorCount = 24
let p2DynamicColorCount = 20
let p2OverflowColor = p2ColorCount
let p2Uncolored: UInt8 = 0xFF

struct P2PointW {
    var ax = FW(), ay = FW(), bx = FW(), by = FW()
    var base = FW(), relV = FW(), nImp = FW(), tImp = FW(), maxN = FW(), nMass = FW(), tMass = FW()
}

struct BundleFlags {
    static let rolling: UInt32 = 1
    static let restitution: UInt32 = 2
    static let twoPoints: UInt32 = 4
}

struct P2Bundle {
    var a = IW(), b = IW()
    var contact = IW(repeating: -1)
    var writeA: UInt32 = 0
    var writeB: UInt32 = 0
    var flags: UInt32 = 0
    var point: Int32 = 0
    var nx = FW(), ny = FW()
    var friction = FW(), restitution = FW()
    var rollRes = FW(), rollMass = FW(), rollImp = FW()
    var mA = FW(), iA = FW(), mB = FW(), iB = FW()
    var biasRate = FW(), massScale = FW(), impulseScale = FW()
}

@inline(__always) func laneValue(_ v: FW, _ i: Int) -> Float { v[i] }
@inline(__always) func laneValue(_ v: IW, _ i: Int) -> Int32 { v[i] }
@inline(__always) func setLane(_ v: inout FW, _ i: Int, _ x: Float) { v[i] = x }
@inline(__always) func setLane(_ v: inout IW, _ i: Int, _ x: Int32) { v[i] = x }

@inline(__always) func bodyRow(_ st: UnsafeMutablePointer<P2BodyState>, _ i: Int32, _ half: Int) -> FW {
    unsafe UnsafeRawPointer(st + Int(i)).loadUnaligned(fromByteOffset: half &* 16, as: FW.self)
}

@inline(__always) func transpose(_ r0: FW, _ r1: FW, _ r2: FW, _ r3: FW) -> (FW, FW, FW, FW) {
    let t0 = FW(lowHalf: r0.lowHalf, highHalf: r1.lowHalf)
    let t1 = FW(lowHalf: r2.lowHalf, highHalf: r3.lowHalf)
    let t2 = FW(lowHalf: r0.highHalf, highHalf: r1.highHalf)
    let t3 = FW(lowHalf: r2.highHalf, highHalf: r3.highHalf)
    return (FW(lowHalf: t0.evenHalf, highHalf: t1.evenHalf), FW(lowHalf: t0.oddHalf, highHalf: t1.oddHalf),
            FW(lowHalf: t2.evenHalf, highHalf: t3.evenHalf), FW(lowHalf: t2.oddHalf, highHalf: t3.oddHalf))
}

struct P2VelW {
    var vx: FW
    var vy: FW
    var w: FW
    var flags: FW
}

struct P2DeltaW {
    var dpx: FW, dpy: FW, dqc: FW, dqs: FW
}

@inline(__always) func gatherVelocities(_ st: UnsafeMutablePointer<P2BodyState>, _ i: IW) -> P2VelW {
    let (vx, vy, w, flags) = unsafe transpose(bodyRow(st, i[0], 0), bodyRow(st, i[1], 0), bodyRow(st, i[2], 0), bodyRow(st, i[3], 0))
    return P2VelW(vx: vx, vy: vy, w: w, flags: flags)
}

@inline(__always) func gatherDeltas(_ st: UnsafeMutablePointer<P2BodyState>, _ i: IW) -> P2DeltaW {
    let (dpx, dpy, dqc, dqs) = unsafe transpose(bodyRow(st, i[0], 1), bodyRow(st, i[1], 1), bodyRow(st, i[2], 1), bodyRow(st, i[3], 1))
    return P2DeltaW(dpx: dpx, dpy: dpy, dqc: dqc, dqs: dqs)
}

@inline(__always) func scatterVelocities(_ st: UnsafeMutablePointer<P2BodyState>, _ i: IW, _ mask: UInt32, _ v: P2VelW) {
    let (r0, r1, r2, r3) = transpose(v.vx, v.vy, v.w, v.flags)
    if mask & 1 != 0 { unsafe UnsafeMutableRawPointer(st + Int(i[0])).storeBytes(of: r0, as: FW.self) }
    if mask & 2 != 0 { unsafe UnsafeMutableRawPointer(st + Int(i[1])).storeBytes(of: r1, as: FW.self) }
    if mask & 4 != 0 { unsafe UnsafeMutableRawPointer(st + Int(i[2])).storeBytes(of: r2, as: FW.self) }
    if mask & 8 != 0 { unsafe UnsafeMutableRawPointer(st + Int(i[3])).storeBytes(of: r3, as: FW.self) }
}

@inline(__always) func clampW(_ x: FW, _ lo: FW, _ hi: FW) -> FW { vmin(vmax(x, lo), hi) }

struct P2Masses {
    var mA: FW, iA: FW, mB: FW, iB: FW
}

@inline(__always) func applyImpulse(_ A: inout P2VelW, _ B: inout P2VelW, _ p: P2PointW, _ px: FW, _ py: FW, _ m: P2Masses) {
    A.vx = nmad(m.mA, px, A.vx)
    A.vy = nmad(m.mA, py, A.vy)
    A.w = nmad(m.iA, nmad(p.ay, px, p.ax * py), A.w)
    B.vx = mad(m.mB, px, B.vx)
    B.vy = mad(m.mB, py, B.vy)
    B.w = mad(m.iB, nmad(p.by, px, p.bx * py), B.w)
}

@inline(__always) func relativeVelocity(_ A: P2VelW, _ B: P2VelW, _ p: P2PointW) -> (FW, FW) {
    (nmad(B.w, p.by, B.vx) - nmad(A.w, p.ay, A.vx), mad(B.w, p.bx, B.vy) - mad(A.w, p.ax, A.vy))
}

@inline(__always) func solveNormal(_ p: inout P2PointW, _ A: inout P2VelW, _ B: inout P2VelW, _ dA: P2DeltaW, _ dB: P2DeltaW, _ dpx: FW, _ dpy: FW, _ nx: FW, _ ny: FW, _ biasRate: FW, _ massScale: FW, _ impulseScale: FW, _ negMaxBias: FW, _ invH: FW, _ m: P2Masses, _ total: inout FW) {
    let prAx = nmad(dA.dqs, p.ay, dA.dqc * p.ax), prAy = mad(dA.dqs, p.ax, dA.dqc * p.ay)
    let prBx = nmad(dB.dqs, p.by, dB.dqc * p.bx), prBy = mad(dB.dqs, p.bx, dB.dqc * p.by)
    let s = mad(dpx + prBx - prAx, nx, mad(dpy + prBy - prAy, ny, p.base))
    let zero = FW()
    let one = FW(repeating: 1)
    let soft = vstep(s, zero)
    let hard = one - soft
    let bias = soft * vmax(biasRate * s, negMaxBias) + hard * (s * invH)
    let ms = mad(soft, massScale, hard)
    let isc = soft * impulseScale
    let (dvx, dvy) = relativeVelocity(A, B, p)
    let vn = mad(dvx, nx, dvy * ny)
    let impulse = nmad(p.nMass * ms, vn + bias, -(isc * p.nImp))
    let newImpulse = vmax(p.nImp + impulse, zero)
    let applied = newImpulse - p.nImp
    p.nImp = newImpulse
    p.maxN = vmax(p.maxN, applied)
    total += newImpulse
    applyImpulse(&A, &B, p, applied * nx, applied * ny, m)
}

@inline(__always) func solveTangent(_ p: inout P2PointW, _ A: inout P2VelW, _ B: inout P2VelW, _ tx: FW, _ ty: FW, _ friction: FW, _ m: P2Masses) {
    let (dvx, dvy) = relativeVelocity(A, B, p)
    let vt = mad(dvx, tx, dvy * ty)
    let maxF = friction * p.nImp
    let newImpulse = clampW(nmad(p.tMass, vt, p.tImp), -maxF, maxF)
    let applied = newImpulse - p.tImp
    p.tImp = newImpulse
    applyImpulse(&A, &B, p, applied * tx, applied * ty, m)
}

@inline(__always) func solveRestitution(_ p: inout P2PointW, _ A: inout P2VelW, _ B: inout P2VelW, _ nx: FW, _ ny: FW, _ e: FW, _ hasE: FW, _ negThreshold: FW, _ m: P2Masses) {
    let zero = FW()
    let one = FW(repeating: 1)
    let active = hasE * vstep(p.relV, negThreshold) * (one - vstep(p.maxN, zero))
    let (dvx, dvy) = relativeVelocity(A, B, p)
    let vn = mad(dvx, nx, dvy * ny)
    let impulse = -p.nMass * mad(e, p.relV, vn)
    let candidate = vmax(p.nImp + impulse, zero)
    let newImpulse = active * candidate + (one - active) * p.nImp
    let applied = newImpulse - p.nImp
    p.nImp = newImpulse
    p.maxN = vmax(p.maxN, applied)
    applyImpulse(&A, &B, p, applied * nx, applied * ny, m)
}

@safe struct P2ContactKernels {
    let st: UnsafeMutablePointer<P2BodyState>
    let bundles: UnsafeMutablePointer<P2Bundle>
    let points: UnsafeMutablePointer<P2PointW>

    @inline(__always) func masses(_ c: UnsafeMutablePointer<P2Bundle>) -> P2Masses {
        unsafe P2Masses(mA: c.pointee.mA, iA: c.pointee.iA, mB: c.pointee.mB, iB: c.pointee.iB)
    }

    @inline(__always) func warmStart(_ k: Int) {
        let c = unsafe bundles + k
        if unsafe c.pointee.flags & BundleFlags.twoPoints != 0 { unsafe warmStart(c, two: true) } else { unsafe warmStart(c, two: false) }
    }

    @inline(__always) func warmStart(_ c: UnsafeMutablePointer<P2Bundle>, two: Bool) {
        var A = unsafe gatherVelocities(st, c.pointee.a)
        var B = unsafe gatherVelocities(st, c.pointee.b)
        let nx = unsafe c.pointee.nx, ny = unsafe c.pointee.ny
        let m = unsafe masses(c)
        let pts = unsafe points + Int(c.pointee.point)
        let p1 = unsafe pts[0]
        applyImpulse(&A, &B, p1, mad(p1.nImp, nx, p1.tImp * ny), nmad(p1.tImp, nx, p1.nImp * ny), m)
        if two {
            let p2 = unsafe pts[1]
            applyImpulse(&A, &B, p2, mad(p2.nImp, nx, p2.tImp * ny), nmad(p2.tImp, nx, p2.nImp * ny), m)
        }
        if unsafe c.pointee.flags & BundleFlags.rolling != 0 {
            A.w = unsafe nmad(m.iA, c.pointee.rollImp, A.w)
            B.w = unsafe mad(m.iB, c.pointee.rollImp, B.w)
        }
        unsafe scatterVelocities(st, c.pointee.a, c.pointee.writeA, A)
        unsafe scatterVelocities(st, c.pointee.b, c.pointee.writeB, B)
    }

    @inline(__always) func solve(_ k: Int, invH: Float, maxBias: Float, useBias: Bool) {
        let c = unsafe bundles + k
        if unsafe c.pointee.flags & BundleFlags.twoPoints != 0 {
            unsafe solve(c, invH: invH, maxBias: maxBias, useBias: useBias, two: true)
        } else {
            unsafe solve(c, invH: invH, maxBias: maxBias, useBias: useBias, two: false)
        }
    }

    @inline(__always) func solve(_ c: UnsafeMutablePointer<P2Bundle>, invH: Float, maxBias: Float, useBias: Bool, two: Bool) {
        var A = unsafe gatherVelocities(st, c.pointee.a)
        var B = unsafe gatherVelocities(st, c.pointee.b)
        let dA = unsafe gatherDeltas(st, c.pointee.a)
        let dB = unsafe gatherDeltas(st, c.pointee.b)
        let dpx = dB.dpx - dA.dpx, dpy = dB.dpy - dA.dpy
        let nx = unsafe c.pointee.nx, ny = unsafe c.pointee.ny
        let m = unsafe masses(c)
        let biasRate = unsafe useBias ? c.pointee.biasRate : FW()
        let massScale = unsafe useBias ? c.pointee.massScale : FW(repeating: 1)
        let impulseScale = unsafe useBias ? c.pointee.impulseScale : FW()
        let negMaxBias = FW(repeating: -maxBias)
        let invHW = FW(repeating: invH)
        let pts = unsafe points + Int(c.pointee.point)
        var total = FW()
        unsafe solveNormal(&pts[0], &A, &B, dA, dB, dpx, dpy, nx, ny, biasRate, massScale, impulseScale, negMaxBias, invHW, m, &total)
        if two { unsafe solveNormal(&pts[1], &A, &B, dA, dB, dpx, dpy, nx, ny, biasRate, massScale, impulseScale, negMaxBias, invHW, m, &total) }
        let friction = unsafe c.pointee.friction
        unsafe solveTangent(&pts[0], &A, &B, ny, -nx, friction, m)
        if two { unsafe solveTangent(&pts[1], &A, &B, ny, -nx, friction, m) }
        if unsafe c.pointee.flags & BundleFlags.rolling != 0 {
            let delta = unsafe -c.pointee.rollMass * (B.w - A.w)
            let lambda = unsafe c.pointee.rollImp
            let maxLambda = unsafe c.pointee.rollRes * total
            let next = clampW(lambda + delta, -maxLambda, maxLambda)
            unsafe c.pointee.rollImp = next
            let applied = next - lambda
            A.w = nmad(m.iA, applied, A.w)
            B.w = mad(m.iB, applied, B.w)
        }
        unsafe scatterVelocities(st, c.pointee.a, c.pointee.writeA, A)
        unsafe scatterVelocities(st, c.pointee.b, c.pointee.writeB, B)
    }

    @inline(__always) func restitution(_ k: Int, threshold: Float) {
        let c = unsafe bundles + k
        guard unsafe c.pointee.flags & BundleFlags.restitution != 0 else { return }
        var A = unsafe gatherVelocities(st, c.pointee.a)
        var B = unsafe gatherVelocities(st, c.pointee.b)
        let nx = unsafe c.pointee.nx, ny = unsafe c.pointee.ny
        let m = unsafe masses(c)
        let e = unsafe c.pointee.restitution
        let hasE = FW(repeating: 1) - vstep(e, FW())
        let negThreshold = FW(repeating: -threshold)
        let pts = unsafe points + Int(c.pointee.point)
        unsafe solveRestitution(&pts[0], &A, &B, nx, ny, e, hasE, negThreshold, m)
        if unsafe c.pointee.flags & BundleFlags.twoPoints != 0 { unsafe solveRestitution(&pts[1], &A, &B, nx, ny, e, hasE, negThreshold, m) }
        unsafe scatterVelocities(st, c.pointee.a, c.pointee.writeA, A)
        unsafe scatterVelocities(st, c.pointee.b, c.pointee.writeB, B)
    }
}

extension P2World {
    func colorContacts() {
        let bodyWords = !contacts.isEmpty ? (sims.count + 63) >> 6 : 0
        colorBits.removeAll()
        colorBits.resize(bodyWords * p2ColorCount, 0)
        let countSlots = 2 * (p2ColorCount + 1)
        colorCounts.removeAll()
        colorCounts.resize(countSlots, 0)
        let cs = unsafe contacts.base
        let contactCount = contacts.count
        let st = unsafe states.base
        let bits = unsafe colorBits.base
        let counts = unsafe colorCounts.base
        @inline(__always) func free(_ color: Int, _ body: Int) -> Bool {
            unsafe bits[color * bodyWords + body >> 6] & (1 << UInt64(truncatingIfNeeded: body & 63)) == 0
        }
        @inline(__always) func take(_ color: Int, _ body: Int) {
            unsafe bits[color * bodyWords + body >> 6] |= 1 << UInt64(truncatingIfNeeded: body & 63)
        }
        for i in 0..<contactCount {
            let c = unsafe cs + i
            unsafe c.pointee.color = p2Uncolored
            guard unsafe c.pointee.flags & (ContactFlags.touching | ContactFlags.sensor) == ContactFlags.touching else { continue }
            let a = unsafe Int(c.pointee.bodyA), b = unsafe Int(c.pointee.bodyB)
            let fa = unsafe st[a].flags, fb = unsafe st[b].flags
            guard (fa | fb) & BodyFlags.awake != 0 else { continue }
            let dynA = fa & BodyFlags.dynamic != 0, dynB = fb & BodyFlags.dynamic != 0
            var color = p2OverflowColor
            if dynA && dynB {
                for k in 0..<p2DynamicColorCount where free(k, a) && free(k, b) {
                    take(k, a); take(k, b); color = k
                    break
                }
            } else if dynA || dynB {
                let d = dynA ? a : b
                for k in 1..<p2ColorCount where free(k, d) {
                    take(k, d); color = k
                    break
                }
            }
            let one = unsafe color != p2OverflowColor && c.pointee.manifold.count < 2 ? 1 : 0
            unsafe counts[2 * color + one] += 1
            unsafe c.pointee.color = UInt8(clamping: color << 1 | one)
        }
        colorStart.removeAll()
        colorStart.resize(2 * (p2ColorCount + 1) + 1, 0)
        let starts = unsafe colorStart.base
        var total = 0
        var pointTotal = 0
        bundleMeta.removeAll()
        for k in 0...p2ColorCount {
            for one in 0...1 {
                unsafe starts[2 * k + one] = Int32(clamping: total)
                let n = unsafe Int(counts[2 * k + one])
                let b = k == p2OverflowColor ? n : (n + p2Lanes - 1) / p2Lanes
                let perBundle = one == 1 ? 1 : 2
                for _ in 0..<b {
                    bundleMeta.append(Int32(clamping: pointTotal << 1 | (one == 1 ? 0 : 1)))
                    pointTotal += perBundle
                }
                total += b
            }
        }
        unsafe starts[2 * (p2ColorCount + 1)] = Int32(clamping: total)
        slots.removeAll()
        slots.resize(total * p2Lanes, -1)
        let fill = unsafe counts
        for k in 0..<countSlots { unsafe fill[k] = 0 }
        let sl = unsafe slots.base
        for i in 0..<contactCount {
            let key = unsafe Int(cs[i].color)
            guard key != Int(p2Uncolored) else { continue }
            let n = unsafe Int(fill[key])
            unsafe fill[key] += 1
            let index = unsafe key >> 1 == p2OverflowColor ? (Int(starts[key]) + n) * p2Lanes : Int(starts[key]) * p2Lanes + n
            unsafe sl[index] = Int32(clamping: i)
        }
        bundles.resizeUninitialized(total)
        bundlePoints.resizeUninitialized(pointTotal)
    }

    func prepareBundles(_ range: Range<Int>, soft: P2Softness, staticSoft: P2Softness) {
        let st = unsafe states.base
        let sm = unsafe sims.base
        let sl = unsafe slots.base
        let cs = unsafe contacts.base
        let out = unsafe bundles.base
        let meta = unsafe bundleMeta.base
        let pointBase = unsafe bundlePoints.base
        for k in range {
            let base = k * p2Lanes
            let m = unsafe Int(meta[k])
            let two = m & 1 != 0
            let point = m >> 1
            let h = unsafe out + k
            unsafe h.initialize(to: P2Bundle())
            unsafe h.pointee.point = Int32(clamping: point)
            let pts = unsafe pointBase + point
            unsafe pts.initialize(to: P2PointW())
            if two { unsafe (pts + 1).initialize(to: P2PointW()) }
            var flags: UInt32 = two ? BundleFlags.twoPoints : 0
            var writeA: UInt32 = 0, writeB: UInt32 = 0
            let first = unsafe cs + Int(sl[base])
            for j in 0..<p2Lanes {
                let ci = unsafe sl[base + j]
                guard ci >= 0 else {
                    unsafe setLane(&h.pointee.a, j, first.pointee.bodyA)
                    unsafe setLane(&h.pointee.b, j, first.pointee.bodyB)
                    continue
                }
                let c = unsafe cs + Int(ci)
                let ia = unsafe c.pointee.bodyA, ib = unsafe c.pointee.bodyB
                let a = Int(ia), b = Int(ib)
                unsafe setLane(&h.pointee.a, j, ia)
                unsafe setLane(&h.pointee.b, j, ib)
                unsafe setLane(&h.pointee.contact, j, ci)
                if unsafe st[a].flags & BodyFlags.dynamic != 0 { writeA |= 1 << UInt32(clamping: j) }
                if unsafe st[b].flags & BodyFlags.dynamic != 0 { writeB |= 1 << UInt32(clamping: j) }
                let mA = unsafe sm[a].invMass, iA = unsafe sm[a].invI, mB = unsafe sm[b].invMass, iB = unsafe sm[b].invI
                unsafe setLane(&h.pointee.mA, j, mA)
                unsafe setLane(&h.pointee.iA, j, iA)
                unsafe setLane(&h.pointee.mB, j, mB)
                unsafe setLane(&h.pointee.iB, j, iB)
                let s = (mA == 0 || mB == 0) ? staticSoft : soft
                unsafe setLane(&h.pointee.biasRate, j, s.biasRate)
                unsafe setLane(&h.pointee.massScale, j, s.massScale)
                unsafe setLane(&h.pointee.impulseScale, j, s.impulseScale)
                let n = unsafe c.pointee.manifold.normal, t = rightPerp(n)
                unsafe setLane(&h.pointee.nx, j, n.x)
                unsafe setLane(&h.pointee.ny, j, n.y)
                unsafe setLane(&h.pointee.friction, j, c.pointee.friction)
                let e = unsafe c.pointee.restitution
                if e > 0 {
                    unsafe setLane(&h.pointee.restitution, j, e)
                    flags |= BundleFlags.restitution
                }
                let rr = unsafe c.pointee.rollingResistance
                if rr > 0 {
                    unsafe setLane(&h.pointee.rollRes, j, rr)
                    let kr = iA + iB
                    unsafe setLane(&h.pointee.rollMass, j, kr > 0 ? 1 / kr : 0)
                    flags |= BundleFlags.rolling
                }
                let vA = unsafe st[a].v, wA = unsafe st[a].w, vB = unsafe st[b].v, wB = unsafe st[b].w
                @inline(__always) func prep(_ mp: P2ManifoldPoint, _ p: UnsafeMutablePointer<P2PointW>) {
                    let rA = mp.anchorA, rB = mp.anchorB
                    unsafe setLane(&p.pointee.ax, j, rA.x)
                    unsafe setLane(&p.pointee.ay, j, rA.y)
                    unsafe setLane(&p.pointee.bx, j, rB.x)
                    unsafe setLane(&p.pointee.by, j, rB.y)
                    unsafe setLane(&p.pointee.nImp, j, mp.normalImpulse)
                    unsafe setLane(&p.pointee.tImp, j, mp.tangentImpulse)
                    unsafe setLane(&p.pointee.base, j, mp.separation - dot(rB - rA, n))
                    let rnA = cross(rA, n), rnB = cross(rB, n)
                    let kN = mA + mB + iA * rnA * rnA + iB * rnB * rnB
                    unsafe setLane(&p.pointee.nMass, j, kN > 0 ? 1 / kN : 0)
                    let rtA = cross(rA, t), rtB = cross(rB, t)
                    let kT = mA + mB + iA * rtA * rtA + iB * rtB * rtB
                    unsafe setLane(&p.pointee.tMass, j, kT > 0 ? 1 / kT : 0)
                    unsafe setLane(&p.pointee.relV, j, dot(n, vB + cross(wB, rB) - vA - cross(wA, rA)))
                }
                unsafe prep(c.pointee.manifold.p0, pts)
                if unsafe two && c.pointee.manifold.count > 1 { unsafe prep(c.pointee.manifold.p1, pts + 1) }
            }
            unsafe h.pointee.writeA = writeA
            unsafe h.pointee.writeB = writeB
            unsafe h.pointee.flags = flags
        }
    }

    func storeBundles(_ range: Range<Int>) {
        let cs = unsafe contacts.base
        let bs = unsafe bundles.base
        let ps = unsafe bundlePoints.base
        for k in range {
            let b = unsafe bs + k
            let pts = unsafe ps + Int(b.pointee.point)
            let two = unsafe b.pointee.flags & BundleFlags.twoPoints != 0
            for lane in 0..<p2Lanes {
                let ci = unsafe Int(laneValue(b.pointee.contact, lane))
                if ci < 0 { continue }
                let c = unsafe cs + ci
                unsafe c.pointee.manifold.p0.normalImpulse = unsafe laneValue(pts[0].nImp, lane)
                unsafe c.pointee.manifold.p0.tangentImpulse = unsafe laneValue(pts[0].tImp, lane)
                unsafe c.pointee.manifold.p0.maxNormalImpulse = unsafe laneValue(pts[0].maxN, lane)
                if unsafe two && c.pointee.manifold.count > 1 {
                    unsafe c.pointee.manifold.p1.normalImpulse = unsafe laneValue(pts[1].nImp, lane)
                    unsafe c.pointee.manifold.p1.tangentImpulse = unsafe laneValue(pts[1].tImp, lane)
                    unsafe c.pointee.manifold.p1.maxNormalImpulse = unsafe laneValue(pts[1].maxN, lane)
                }
            }
        }
    }
}
