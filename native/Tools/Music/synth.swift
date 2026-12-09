// Noir Market: procedural in-game background music.
//
// Renders four seamlessly looping tracks from scratch (no samples) into
// NoirMarket/Resources/: music-street-a.m4a, music-street-b.m4a,
// music-heat.m4a and music-finale.m4a.
//
// Run from native/:
//   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
//     swiftc -O Tools/Music/synth.swift -o /tmp/noir-synth && /tmp/noir-synth [street-a street-b heat finale]
//
// Temporary WAVs go to $NOIR_MUSIC_TMP (default: $TMPDIR/noir-music), never into the repo.
//
// How the loop stays seamless: every note is mixed into a circular buffer
// (anything that runs past the end wraps onto the start), and every stateful
// effect (reverb, DC filter, limiter release) is run twice around the loop so
// its state at sample 0 is the state it had at the last sample.

import AVFoundation
import Foundation

let SR = 44100.0
let TAU = 2.0 * Double.pi

// MARK: - Basics

struct RNG {
    var s: UInt64
    init(_ seed: UInt64) { s = (seed &* 0x9E37_79B9_7F4A_7C15) | 1 }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
    mutating func uni() -> Double { Double(next() >> 11) / Double(UInt64(1) << 53) }
    mutating func bi() -> Double { uni() * 2 - 1 }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * uni() }
    mutating func int(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func chance(_ p: Double) -> Bool { uni() < p }
}

func mtof(_ m: Double) -> Double { 440.0 * exp2((m - 69.0) / 12.0) }
func dbToLin(_ d: Double) -> Double { pow(10, d / 20) }
func linToDb(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

/// ADSR with a smoothstep attack, exponential decay (time constant `d`) and a
/// quadratic release that reaches exactly zero after `r` seconds.
@inline(__always)
func env(_ t: Double, a: Double, d: Double, s: Double, r: Double, gate: Double) -> Double {
    @inline(__always) func lvl(_ t: Double) -> Double {
        if t < a { let x = t / a; return x * x * (3 - 2 * x) }
        return s + (1 - s) * exp(-(t - a) / d)
    }
    if t < 0 { return 0 }
    if t <= gate { return lvl(t) }
    let x = (t - gate) / r
    if x >= 1 { return 0 }
    let k = 1 - x
    return lvl(gate) * k * k
}

func fadeTail(_ x: inout [Double], _ seconds: Double) {
    let n = min(x.count, Int(seconds * SR))
    guard n > 1 else { return }
    for i in 0..<n {
        let k = Double(i) / Double(n - 1)
        x[x.count - n + i] *= (1 - k) * (1 - k)
    }
}

// MARK: - Filters

/// Zavalishin TPT state-variable filter. bp peak gain equals Q.
struct SVF {
    var ic1 = 0.0, ic2 = 0.0
    var k = 1.0, a1 = 0.0, a2 = 0.0, a3 = 0.0
    init() {}
    init(_ fc: Double, _ q: Double) { set(fc, q) }
    mutating func set(_ fc: Double, _ q: Double) {
        let g = tan(Double.pi * min(max(fc, 10), SR * 0.45) / SR)
        k = 1.0 / q
        a1 = 1 / (1 + g * (g + k)); a2 = g * a1; a3 = g * a2
    }
    @inline(__always) mutating func tick(_ x: Double) -> (lp: Double, bp: Double, hp: Double) {
        let v3 = x - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
        return (v2, v1, x - k * v1 - v2)
    }
}

struct OnePole {
    var z = 0.0
    let a: Double
    init(_ fc: Double) { a = exp(-TAU * fc / SR) }
    @inline(__always) mutating func lp(_ x: Double) -> Double { z = x * (1 - a) + z * a; return z }
    @inline(__always) mutating func hp(_ x: Double) -> Double { z = x * (1 - a) + z * a; return x - z }
}

// MARK: - Oscillators (PolyBLEP band-limited)

@inline(__always) func blep(_ t: Double, _ dt: Double) -> Double {
    if t < dt { let x = t / dt; return x + x - x * x - 1 }
    if t > 1 - dt { let x = (t - 1) / dt; return x * x + x + x + 1 }
    return 0
}

struct Saw {
    var ph: Double
    init(_ phase: Double = 0) { ph = phase }
    @inline(__always) mutating func tick(_ f: Double) -> Double {
        let dt = min(f / SR, 0.45)
        let v = 2 * ph - 1 - blep(ph, dt)
        ph += dt; if ph >= 1 { ph -= 1 }
        return v
    }
}

struct Pulse {
    var ph: Double
    var w: Double
    @inline(__always) mutating func tick(_ f: Double) -> Double {
        let dt = min(f / SR, 0.45)
        var v = ph < w ? 1.0 : -1.0
        v += blep(ph, dt)
        var t2 = ph - w; if t2 < 0 { t2 += 1 }
        v -= blep(t2, dt)
        ph += dt; if ph >= 1 { ph -= 1 }
        return v
    }
}

/// Recursive sine partial with a two-stage exponential decay.
struct Partial {
    var c: Double, s: Double
    let cw: Double, sw: Double
    var a1: Double, a2: Double
    let d1: Double, d2: Double
    init(freq: Double, amp: Double, tau: Double, amp2: Double = 0, tau2: Double = 1) {
        c = 1; s = 0
        let w = TAU * freq / SR
        cw = cos(w); sw = sin(w)
        a1 = amp; a2 = amp2
        d1 = exp(-1 / (tau * SR)); d2 = exp(-1 / (tau2 * SR))
    }
    @inline(__always) mutating func tick() -> Double {
        let v = s * (a1 + a2)
        let nc = c * cw - s * sw
        s = s * cw + c * sw; c = nc
        a1 *= d1; a2 *= d2
        return v
    }
}

// MARK: - Circular mix bus

final class Mix {
    let n: Int
    let L: UnsafeMutablePointer<Float>, R: UnsafeMutablePointer<Float>
    let sL: UnsafeMutablePointer<Float>, sR: UnsafeMutablePointer<Float>
    init(seconds: Double) {
        let count = Int((seconds * SR).rounded())
        n = count
        func z() -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: count)
            p.initialize(repeating: 0, count: count); return p
        }
        L = z(); R = z(); sL = z(); sR = z()
    }
    deinit { L.deallocate(); R.deallocate(); sL.deallocate(); sR.deallocate() }

    func index(_ time: Double) -> Int {
        let s = Int((time * SR).rounded())
        return ((s % n) + n) % n
    }

    /// Mono source, equal-power pan (-1...1), `send` = reverb send level.
    func add(_ x: [Double], at time: Double, gain: Double = 1, pan: Double = 0, send: Double = 0.2) {
        let p = (max(-1, min(1, pan)) + 1) * 0.25 * Double.pi
        let gl = cos(p) * gain, gr = sin(p) * gain
        var j = index(time)
        for i in 0..<x.count {
            let v = x[i]
            L[j] += Float(v * gl); R[j] += Float(v * gr)
            sL[j] += Float(v * gl * send); sR[j] += Float(v * gr * send)
            j += 1; if j == n { j = 0 }
        }
    }

    func addStereo(_ l: [Double], _ r: [Double], at time: Double, gain: Double = 1, send: Double = 0.2) {
        var j = index(time)
        for i in 0..<min(l.count, r.count) {
            L[j] += Float(l[i] * gain); R[j] += Float(r[i] * gain)
            sL[j] += Float(l[i] * gain * send); sR[j] += Float(r[i] * gain * send)
            j += 1; if j == n { j = 0 }
        }
    }
}

// MARK: - Reverb (Freeverb-style, circular)

struct Comb {
    var buf: [Double]; var i = 0; var store = 0.0
    let fb: Double, damp: Double
    init(_ len: Int, fb: Double, damp: Double) { buf = .init(repeating: 0, count: len); self.fb = fb; self.damp = damp }
    @inline(__always) mutating func tick(_ x: Double) -> Double {
        let y = buf[i]
        store = y * (1 - damp) + store * damp
        buf[i] = x + store * fb
        i += 1; if i == buf.count { i = 0 }
        return y
    }
}

struct AllPass {
    var buf: [Double]; var i = 0
    init(_ len: Int) { buf = .init(repeating: 0, count: len) }
    @inline(__always) mutating func tick(_ x: Double) -> Double {
        let b = buf[i]
        let y = b - x
        buf[i] = x + b * 0.5
        i += 1; if i == buf.count { i = 0 }
        return y
    }
}

func reverb(_ m: Mix, room: Double, damp: Double, wet: Double, width: Double = 1,
            predelay: Double = 0.02, lowCut: Double = 180, highCut: Double = 6500) {
    let combT = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617], apT = [556, 441, 341, 225], spread = 23
    let fb = room * 0.28 + 0.7, dmp = damp * 0.4
    var cl = combT.map { Comb($0, fb: fb, damp: dmp) }, cr = combT.map { Comb($0 + spread, fb: fb, damp: dmp) }
    var al = apT.map { AllPass($0) }, ar = apT.map { AllPass($0 + spread) }
    var hpL = OnePole(lowCut), hpR = OnePole(lowCut), lpL = OnePole(highCut), lpR = OnePole(highCut)
    let n = m.n, pd = Int(predelay * SR)
    let w1 = wet * (width / 2 + 0.5), w2 = wet * ((1 - width) / 2)
    var oL = [Float](repeating: 0, count: n), oR = [Float](repeating: 0, count: n)
    for pass in 0..<2 {
        for i in 0..<n {
            let k = (i - pd + n) % n
            let xl = lpL.lp(hpL.hp(Double(m.sL[k]))) * 0.03
            let xr = lpR.lp(hpR.hp(Double(m.sR[k]))) * 0.03
            var yl = 0.0, yr = 0.0
            for c in 0..<8 { yl += cl[c].tick(xl); yr += cr[c].tick(xr) }
            for a in 0..<4 { yl = al[a].tick(yl); yr = ar[a].tick(yr) }
            if pass == 1 { oL[i] = Float(yl * w1 + yr * w2); oR[i] = Float(yr * w1 + yl * w2) }
        }
    }
    for i in 0..<n { m.L[i] += oL[i]; m.R[i] += oR[i] }
}

// MARK: - Instruments

func epiano(_ f: Double, gate: Double, vel: Double) -> [Double] {
    let rel = 0.3
    let len = Int((gate + rel) * SR)
    var out = [Double](repeating: 0, count: len)
    let decayT = 2.8 * pow(220 / f, 0.4)
    let dc = f / SR, tine = f * 13 < 15000
    let ib = 0.5 + 1.5 * vel
    var pc = 0.0, pm = 0.0, pt = 0.0
    for i in 0..<len {
        let t = Double(i) / SR
        let e = env(t, a: 0.002, d: decayT, s: 0, r: rel, gate: gate)
        let idx = ib * exp(-t / 0.35) + 0.2
        var v = sin(TAU * pc + sin(TAU * pm) * idx)
        if tine { v += 0.1 * vel * sin(TAU * pt) * exp(-t / 0.05) }
        out[i] = v * e * (0.5 + 0.5 * vel)
        pc += dc; if pc >= 1 { pc -= 1 }
        pm += dc; if pm >= 1 { pm -= 1 }
        pt += 13 * dc; if pt >= 1 { pt -= 1 }
    }
    return out
}

/// Plucked upright: additive string partials + finger noise + two body resonances.
func upright(_ f: Double, gate: Double, vel: Double, rng: inout RNG) -> [Double] {
    let rel = 0.08
    let len = Int((gate + rel) * SR)
    var ps: [Partial] = []
    for k in 1...18 {
        let kd = Double(k)
        let fk = f * kd * sqrt(1 + 0.00015 * kd * kd)
        if fk > 5000 { break }
        let a = abs(sin(kd * Double.pi * 0.21)) / pow(kd, 1.25 - 0.3 * vel)
        ps.append(Partial(freq: fk, amp: a, tau: 1.6 / (1 + 0.6 * (kd - 1))))
    }
    var b1 = SVF(98, 5), b2 = SVF(230, 4), fn = SVF(900, 0.8)
    var out = [Double](repeating: 0, count: len)
    for i in 0..<len {
        let t = Double(i) / SR
        var v = 0.0
        for j in 0..<ps.count { v += ps[j].tick() }
        let finger = t < 0.04 ? fn.tick(rng.bi()).bp * exp(-t / 0.006) * 0.3 : 0
        let body = v + 0.05 * b1.tick(v).bp + 0.04 * b2.tick(v).bp + finger
        let e = env(t, a: 0.003, d: 1, s: 1, r: rel, gate: gate)
        out[i] = tanh(1.8 * body * vel * e) / 1.8
    }
    return out
}

func piano(_ f: Double, gate: Double, vel: Double, rng: inout RNG, maxF: Double = 9000, decay: Double = 1) -> [Double] {
    let rel = 0.28
    let len = Int((gate + rel) * SR)
    let slow = 6.0 * pow(220 / f, 0.5) * decay
    var ps: [Partial] = []
    for k in 1...30 {
        let kd = Double(k)
        let fk = f * kd * sqrt(1 + 0.0004 * kd * kd)
        if fk > maxF { break }
        let a = (0.3 + abs(sin(kd * Double.pi / 7.3))) / pow(kd, 1.7 - 0.7 * vel)
        let t1 = 0.35 / (1 + 0.15 * kd), t2 = slow / (1 + 0.25 * kd)
        let detunes: [Double] = k <= 4 ? [-0.7, 0.7] : [0]
        for dt in detunes {
            let g = k <= 4 ? 0.5 : 1.0
            ps.append(Partial(freq: fk * exp2(dt / 1200), amp: a * 0.55 * g, tau: t1, amp2: a * 0.45 * g, tau2: t2))
        }
    }
    var hn = SVF(1200 + 2500 * vel, 0.7)
    var out = [Double](repeating: 0, count: len)
    for i in 0..<len {
        let t = Double(i) / SR
        var v = 0.0
        for j in 0..<ps.count { v += ps[j].tick() }
        if t < 0.03 { v += hn.tick(rng.bi()).lp * exp(-t / 0.004) * 0.25 * vel }
        let e = env(t, a: 0.0015, d: 1, s: 1, r: rel, gate: gate)
        out[i] = tanh(v * e * vel * 0.9)
    }
    return out
}

/// Church-bell style inharmonic partials with slow beating.
func bell(_ f: Double, vel: Double, dur: Double, rng: inout RNG) -> [Double] {
    let spec: [(Double, Double, Double)] = [
        (0.5, 0.6, 9), (1.0, 0.8, 6.5), (1.19, 0.45, 4.5), (1.5, 0.28, 3.5), (2.0, 0.5, 3.2),
        (2.51, 0.2, 2.2), (2.66, 0.16, 2.0), (3.01, 0.18, 1.6), (4.16, 0.1, 1.0), (5.43, 0.06, 0.7), (6.8, 0.04, 0.5),
    ]
    var ps: [Partial] = []
    for (r, a, tau) in spec {
        let beat = rng.range(0.3, 1.2)
        ps.append(Partial(freq: f * r - beat / 2, amp: a * 0.5, tau: tau))
        ps.append(Partial(freq: f * r + beat / 2, amp: a * 0.5, tau: tau))
    }
    let len = Int(dur * SR)
    var strike = SVF(2500, 0.7)
    var out = [Double](repeating: 0, count: len)
    for i in 0..<len {
        let t = Double(i) / SR
        var v = 0.0
        for j in 0..<ps.count { v += ps[j].tick() }
        if t < 0.05 { v += strike.tick(rng.bi()).lp * exp(-t / 0.008) * 0.2 }
        let a = min(1, t / 0.002)
        out[i] = tanh(v * a * vel)
    }
    fadeTail(&out, 0.5)
    return out
}

func kick(vel: Double, f0: Double = 150, f1: Double = 48, pitchT: Double = 0.035, decay: Double = 0.3,
          drive: Double = 1.6, click: Double = 0.3, rng: inout RNG) -> [Double] {
    let len = Int(min(1.4, decay * 5) * SR)
    var out = [Double](repeating: 0, count: len)
    var ph = 0.0
    var cf = SVF(2500, 0.7)
    let norm = tanh(drive)
    for i in 0..<len {
        let t = Double(i) / SR
        let f = f1 + (f0 - f1) * exp(-t / pitchT)
        ph += f / SR; if ph >= 1 { ph -= 1 }
        let amp = exp(-t / decay) * min(1, t / 0.001)
        var v = sin(TAU * ph) * amp
        if t < 0.012 { v += cf.tick(rng.bi()).lp * exp(-t / 0.002) * click }
        out[i] = tanh(drive * v) / norm * vel
    }
    fadeTail(&out, 0.05)
    return out
}

func snare(vel: Double, tone: Double = 190, tail: Double = 0.18, lpf: Double = 7000, rng: inout RNG) -> [Double] {
    let len = Int(0.75 * SR)
    var out = [Double](repeating: 0, count: len)
    var hp = SVF(1400, 0.7), lp = SVF(lpf, 0.7)
    var p1 = 0.0, p2 = 0.0
    for i in 0..<len {
        let t = Double(i) / SR
        let bend = 1 + 0.25 * exp(-t / 0.01)
        p1 += tone * bend / SR; p2 += tone * 1.72 * bend / SR
        let body = sin(TAU * p1) * exp(-t / 0.055) + 0.5 * sin(TAU * p2) * exp(-t / 0.035)
        let nz = lp.tick(hp.tick(rng.bi()).hp).lp * exp(-t / tail)
        let a = min(1, t / 0.0005)
        out[i] = tanh(1.4 * (0.55 * body + 0.9 * nz) * a) * vel
    }
    fadeTail(&out, 0.08)
    return out
}

func hat(vel: Double, open: Bool, rng: inout RNG, lpf: Double = 11000) -> [Double] {
    let decay = open ? 0.26 : 0.042
    let len = Int((open ? 0.9 : 0.2) * SR)
    let freqs = [205.3, 304.4, 369.6, 522.7, 540.0, 800.0].map { $0 * 1.6 }
    var sq = freqs.map { _ in Pulse(ph: rng.uni(), w: 0.5) }
    var bp = SVF(9500, 1.0), hp = SVF(7000, 0.7), lp = SVF(lpf, 0.7)
    var out = [Double](repeating: 0, count: len)
    for i in 0..<len {
        let t = Double(i) / SR
        var m = 0.0
        for j in 0..<sq.count { m += sq[j].tick(freqs[j]) }
        let x = m * 0.12 + rng.bi() * 0.7
        let y = lp.tick(hp.tick(bp.tick(x).bp).hp).lp
        let a = min(1, t / 0.0004)
        out[i] = y * exp(-t / decay) * a * vel
    }
    fadeTail(&out, 0.03)
    return out
}

func brushTap(vel: Double, rng: inout RNG) -> [Double] {
    let len = Int(0.45 * SR)
    var bp = SVF(2300, 0.6), lp = SVF(5000, 0.7)
    var out = [Double](repeating: 0, count: len)
    for i in 0..<len {
        let t = Double(i) / SR
        let e = min(1, t / 0.003) * (exp(-t / 0.08) + 0.18 * exp(-t / 0.25))
        out[i] = lp.tick(bp.tick(rng.bi()).bp / 0.6).lp * e * vel
    }
    fadeTail(&out, 0.05)
    return out
}

func brushSweep(dur: Double, rng: inout RNG) -> [Double] {
    let len = Int(dur * SR)
    var lp = SVF(3200, 0.7), hp = OnePole(700)
    var out = [Double](repeating: 0, count: len)
    for i in 0..<len {
        let x = Double(i) / Double(len)
        let s = sin(Double.pi * x)
        out[i] = hp.hp(lp.tick(rng.bi()).lp) * (0.15 + 0.85 * s * s)
    }
    return out
}

func ride(vel: Double, rng: inout RNG) -> [Double] {
    let len = Int(2.4 * SR)
    let fr = [430.0, 683, 1012, 1340, 1820, 2477, 3210, 4380, 5675]
    var ps = fr.enumerated().map { (k, f) in
        Partial(freq: f * rng.range(0.99, 1.01), amp: rng.range(0.3, 1.0) * 0.25, tau: 1.6 / (1 + 0.25 * Double(k)))
    }
    var hp = SVF(1800, 0.7), nh = SVF(5000, 0.7), ping = SVF(6500, 2)
    var out = [Double](repeating: 0, count: len)
    for i in 0..<len {
        let t = Double(i) / SR
        var v = 0.0
        for j in 0..<ps.count { v += ps[j].tick() }
        let nz = rng.bi()
        v += nh.tick(nz).hp * 0.3 * exp(-t / 0.35)
        v += ping.tick(nz).bp * 0.15 * exp(-t / 0.004)
        out[i] = tanh(hp.tick(v).hp * vel * min(1, t / 0.0005))
    }
    fadeTail(&out, 0.3)
    return out
}

func sub(_ f: Double, gate: Double, vel: Double) -> [Double] {
    let rel = 0.09
    let len = Int((gate + rel) * SR)
    var out = [Double](repeating: 0, count: len)
    var ph = 0.0
    var lp = SVF(380, 0.7)
    for i in 0..<len {
        let t = Double(i) / SR
        let e = env(t, a: 0.006, d: 0.6, s: 0.75, r: rel, gate: gate)
        ph += f / SR; if ph >= 1 { ph -= 1 }
        let x = sin(TAU * ph)
        let y = 0.55 * x + 0.45 * tanh(2.5 * x) + 0.12 * sin(2 * TAU * ph)
        out[i] = lp.tick(y * e * vel).lp
    }
    return out
}

struct PadOpts {
    var attack = 1.0, release = 1.5
    var cutoff = 1200.0, cutoffEnd: Double? = nil, q = 0.7
    var saws = 3, detune = 8.0
    var vibRate = 0.0, vibCents = 0.0
    var wobble = 0.0           // tape wobble depth in cents
    var glide = 0.0            // semitones over the note's whole life
    var hann = false           // sin^2 window over whole length instead of ADSR
    var spread = 0.8, hpf = 90.0
}

func pad(_ notes: [Double], gate: Double, o: PadOpts, rng: inout RNG) -> ([Double], [Double]) {
    let total = gate + (o.hann ? 0 : o.release)
    let len = Int(total * SR)
    struct V { var osc: Saw; let f: Double; let det: Double; let gl: Double; let gr: Double; let vr: Double; let vp: Double }
    var vs: [V] = []
    for n in notes {
        for s in 0..<o.saws {
            let c = o.saws > 1 ? (Double(s) / Double(o.saws - 1) * 2 - 1) : 0
            let pan = rng.range(-o.spread, o.spread)
            let p = (pan + 1) * 0.25 * Double.pi
            vs.append(V(osc: Saw(rng.uni()), f: mtof(n), det: c * o.detune + rng.range(-1.5, 1.5),
                        gl: cos(p), gr: sin(p), vr: o.vibRate * rng.range(0.9, 1.1), vp: rng.range(0, TAU)))
        }
    }
    let norm = 1 / sqrt(Double(vs.count))
    var fl = SVF(o.cutoff, o.q), fr = SVF(o.cutoff, o.q)
    var hl = OnePole(o.hpf), hr = OnePole(o.hpf)
    let w1 = rng.range(0, TAU), w2 = rng.range(0, TAU)
    var L = [Double](repeating: 0, count: len), R = [Double](repeating: 0, count: len)
    for i in 0..<len {
        let t = Double(i) / SR
        let e: Double
        if o.hann { let s = sin(Double.pi * t / total); e = s * s }
        else { e = env(t, a: o.attack, d: 1, s: 1, r: o.release, gate: gate) }
        var cents = o.glide * 100 * t / total
        if o.wobble > 0 { cents += o.wobble * (sin(TAU * 0.45 * t + w1) + 0.5 * sin(TAU * 0.11 * t + w2)) }
        if i & 31 == 0, let ce = o.cutoffEnd {
            let c = o.cutoff + (ce - o.cutoff) * t / total
            fl.set(c, o.q); fr.set(c, o.q)
        }
        var l = 0.0, r = 0.0
        for j in 0..<vs.count {
            var c = cents + vs[j].det
            if o.vibCents > 0 { c += o.vibCents * sin(TAU * vs[j].vr * t + vs[j].vp) }
            let x = vs[j].osc.tick(vs[j].f * exp2(c / 1200))
            l += x * vs[j].gl; r += x * vs[j].gr
        }
        L[i] = hl.hp(fl.tick(l).lp) * e * norm
        R[i] = hr.hp(fr.tick(r).lp) * e * norm
    }
    return (L, R)
}

func brass(_ notes: [Double], gate: Double, vel: Double, rng: inout RNG) -> ([Double], [Double]) {
    let rel = 0.18
    let len = Int((gate + rel) * SR)
    var oscs: [(Saw, Double, Double, Double)] = []   // osc, freq, gl, gr
    for (k, n) in notes.enumerated() {
        for d in [-7.0, 7.0] {
            let pan = (Double(k) / Double(max(1, notes.count - 1)) * 2 - 1) * 0.4 + (d > 0 ? 0.1 : -0.1)
            let p = (pan + 1) * 0.25 * Double.pi
            oscs.append((Saw(rng.uni()), mtof(n) * exp2(d / 1200), cos(p), sin(p)))
        }
    }
    let norm = 1 / sqrt(Double(oscs.count))
    var fl = SVF(), fr = SVF()
    var L = [Double](repeating: 0, count: len), R = [Double](repeating: 0, count: len)
    for i in 0..<len {
        let t = Double(i) / SR
        if i & 15 == 0 {
            let fe = min(1, t / 0.015) * exp(-t / 0.12)
            let c = 350 + 1900 * vel * fe
            fl.set(c, 1.3); fr.set(c, 1.3)
        }
        let e = env(t, a: 0.012, d: 0.18, s: 0.5, r: rel, gate: gate)
        var l = 0.0, r = 0.0
        for j in 0..<oscs.count {
            let x = oscs[j].0.tick(oscs[j].1)
            l += x * oscs[j].2; r += x * oscs[j].3
        }
        L[i] = tanh(1.5 * fl.tick(l * norm).lp) * e * vel
        R[i] = tanh(1.5 * fr.tick(r * norm).lp) * e * vel
    }
    return (L, R)
}

/// Muted-trumpet-ish lead: saw+pulse, filter envelope, harmon-mute resonance,
/// delayed vibrato, a small pitch scoop and breath noise.
func trumpet(_ f: Double, gate: Double, vel: Double, rng: inout RNG) -> [Double] {
    let rel = 0.14
    let len = Int((gate + rel) * SR)
    var out = [Double](repeating: 0, count: len)
    var saw = Saw(0), pul = Pulse(ph: 0.25, w: 0.35)
    var lp = SVF(), mute = SVF(1450, 3.0), breath = SVF(2600, 1.2)
    var hp = OnePole(280)
    let vibRate = 5.0 + rng.range(-0.3, 0.3)
    for i in 0..<len {
        let t = Double(i) / SR
        let vibD = 0.16 * min(1, max(0, (t - 0.28) / 0.45))
        let semis = vibD * sin(TAU * vibRate * t) - 0.55 * exp(-t / 0.035)
        let fr = f * exp2(semis / 12)
        let e = env(t, a: 0.045, d: 0.5, s: 0.82, r: rel, gate: gate)
        if i & 15 == 0 { lp.set(450 + 2400 * e * vel, 1.1) }
        let y = lp.tick(0.7 * saw.tick(fr) + 0.3 * pul.tick(fr)).lp
        let mu = mute.tick(y).bp / 3.0
        let tone = hp.hp(0.45 * y + 1.1 * mu)
        let br = breath.tick(rng.bi()).bp / 1.2 * (0.05 * e + 0.12 * exp(-t / 0.03))
        out[i] = tanh(1.4 * (tone + br) * e) * vel
    }
    return out
}

func siren(dur: Double, lo: Double, hi: Double, period: Double, rng: inout RNG) -> [Double] {
    let len = Int(dur * SR)
    var out = [Double](repeating: 0, count: len)
    var f = lo, ph = 0.0
    let glide = 1 - exp(-1 / (0.035 * SR))
    var lp = SVF(2200, 0.7), hp = OnePole(350)
    let flutterP = rng.range(0, TAU)
    for i in 0..<len {
        let t = Double(i) / SR
        let target = Int(t / (period / 2)) % 2 == 0 ? hi : lo
        f += (target - f) * glide
        let fd = f * exp2(-0.4 * t / dur / 12)
        ph += fd / SR; if ph >= 1 { ph -= 1 }
        let v = sin(TAU * ph) + 0.35 * sin(2 * TAU * ph) + 0.18 * sin(3 * TAU * ph)
        let x = t / dur
        let swell = pow(sin(Double.pi * x), 2) * (1 + 0.15 * sin(TAU * 0.7 * t + flutterP))
        out[i] = hp.hp(lp.tick(v).lp) * swell
    }
    return out
}

func heartbeat(vel: Double) -> [Double] {
    let len = Int(0.8 * SR)
    var out = [Double](repeating: 0, count: len)
    var lp = SVF(320, 0.7)
    var p1 = 0.0, p2 = 0.0
    for i in 0..<len {
        let t = Double(i) / SR
        var v = 0.0
        let f1 = 38 + 42 * exp(-t / 0.03)
        p1 += f1 / SR
        v += sin(TAU * p1) * exp(-t / 0.09) * min(1, t / 0.004)
        let t2 = t - 0.27
        if t2 > 0 {
            let f2 = 36 + 36 * exp(-t2 / 0.03)
            p2 += f2 / SR
            v += 0.7 * sin(TAU * p2) * exp(-t2 / 0.1) * min(1, t2 / 0.004)
        }
        out[i] = lp.tick(tanh(2.2 * v)).lp * vel
    }
    fadeTail(&out, 0.1)
    return out
}

func addCrackle(_ m: Mix, level: Double, rng: inout RNG) {
    var hl = SVF(4000, 0.5), hr = SVF(4000, 0.5), hh = OnePole(500), hh2 = OnePole(500)
    var pl = SVF(2600, 1.4), pr = SVF(2600, 1.4)
    for i in 0..<m.n {
        var il = 0.0, ir = 0.0
        if rng.uni() < 7 / SR { il = pow(rng.uni(), 2.5) * (rng.chance(0.5) ? 1 : -1) * 1.6 }
        if rng.uni() < 7 / SR { ir = pow(rng.uni(), 2.5) * (rng.chance(0.5) ? 1 : -1) * 1.6 }
        if rng.uni() < 45 / SR { let v = rng.bi() * 0.25; il += v; ir += v * 0.6 }
        let l = hh.hp(hl.tick(rng.bi()).lp) * 0.05 + pl.tick(il).bp
        let r = hh2.hp(hr.tick(rng.bi()).lp) * 0.05 + pr.tick(ir).bp
        m.L[i] += Float(l * level); m.R[i] += Float(r * level)
    }
}

// MARK: - Track 1: street-a (late-night noir jazz, 84 BPM, D minor, AABA x 8 bars)

func streetA() -> Mix {
    let bpm = 84.0, beat = 60 / bpm, bars = 32
    let m = Mix(seconds: Double(bars) * 4 * beat)
    var rng = RNG(101)
    func T(_ bar: Int, _ b: Double) -> Double { (Double(bar) * 4 + b) * beat }

    struct Ch { let root: Int; let tones: [Int]; let voicing: [Int] }
    let Dm9 = Ch(root: 2, tones: [5, 9, 0, 4], voicing: [53, 57, 60, 64])
    let Dm11 = Ch(root: 2, tones: [5, 9, 0, 7], voicing: [53, 55, 60, 64])
    let Gm9 = Ch(root: 7, tones: [10, 2, 5, 9], voicing: [58, 62, 65, 69])
    let Gm11 = Ch(root: 7, tones: [10, 2, 5, 0], voicing: [58, 60, 65, 69])
    let Bbm7 = Ch(root: 10, tones: [2, 5, 9, 4], voicing: [57, 62, 64, 65])
    let Em7b5 = Ch(root: 4, tones: [7, 10, 2], voicing: [55, 58, 62, 64])
    let A7b9 = Ch(root: 9, tones: [1, 4, 7, 10], voicing: [55, 58, 61, 64])
    let A7alt = Ch(root: 9, tones: [1, 7, 5, 10], voicing: [55, 61, 65, 70])
    let C9 = Ch(root: 0, tones: [4, 7, 10, 2], voicing: [52, 58, 62, 67])
    let Fmaj9 = Ch(root: 5, tones: [9, 0, 4, 7], voicing: [57, 60, 64, 67])
    let secA = [Dm9, Dm11, Gm9, Gm11, Bbm7, Em7b5, A7b9, A7alt]
    let secB = [Gm9, C9, Fmaj9, Bbm7, Em7b5, A7b9, Dm9, A7alt]
    let form = secA + secA + secB + secA

    // Walking bass
    func pcOf(_ m: Int) -> Int { ((m % 12) + 12) % 12 }
    func nearest(_ pcs: [Int], to ref: Int, lo: Int = 31, hi: Int = 50, not: Int? = nil) -> Int {
        var best = ref, bd = 999
        for m in lo...hi where pcs.contains(pcOf(m)) && m != not {
            let d = abs(m - ref); if d < bd { bd = d; best = m }
        }
        return best
    }
    var roots = [Int](repeating: 38, count: bars)
    for b in 1..<bars { roots[b] = nearest([form[b].root], to: (roots[b - 1] + 40) / 2, lo: 33, hi: 45) }
    for b in 0..<bars {
        let ch = form[b], r = roots[b], nx = roots[(b + 1) % bars]
        let dir = nx >= r ? 1 : -1
        let n2 = nearest(ch.tones, to: r + dir * 4, not: r)
        var n3 = nearest(ch.tones + [ch.root], to: (n2 + nx) / 2, not: n2)
        if n3 == nx { n3 = nearest(ch.tones, to: n2 + dir * 3, not: n2) }
        var n4 = n3 > nx ? nx + 1 : nx - 1
        if n4 == n3 { n4 = n3 > nx ? nx - 1 : nx + 1 }
        let line = [r, n2, n3, n4]
        let skip = rng.chance(0.2)
        for (q, note) in line.enumerated() {
            let g = (skip && q == 2) ? 0.55 : 0.9
            let vel = (q == 0 ? 0.85 : 0.72) + rng.range(-0.06, 0.06)
            m.add(upright(mtof(Double(note)), gate: g * beat, vel: vel, rng: &rng),
                  at: T(b, Double(q)) + rng.range(-0.006, 0.006), gain: 0.55, pan: -0.05, send: 0.08)
        }
        if skip {
            m.add(upright(mtof(Double(n3)), gate: 0.25 * beat, vel: 0.4, rng: &rng),
                  at: T(b, 2.667), gain: 0.5, pan: -0.05, send: 0.08)
        }
    }

    // Electric piano comping (swung)
    var anticipated = false
    for b in 0..<bars {
        let ch = form[b], nextCh = form[(b + 1) % bars]
        var hits: [(Double, Double, Double, Ch)] = []
        let r = rng.int(4)
        if !anticipated {
            switch r {
            case 0: hits.append((0, 3.4, 0.62, ch))
            case 1: hits += [(0, 1.3, 0.6, ch), (1.667, 2.1, 0.5, ch)]
            case 2: hits += [(0, 1.8, 0.62, ch), (2.667, 1.1, 0.45, ch)]
            default: hits.append((0, 2.2, 0.6, ch))
            }
        } else if r < 2 { hits.append((2.667, 1.0, 0.42, ch)) }
        anticipated = false
        if b % 2 == 1 && b != bars - 1 && rng.chance(0.45) {
            hits.append((3.667, 2.4, 0.58, nextCh)); anticipated = true
        }
        for (pos, l, v, c) in hits {
            for (j, note) in c.voicing.enumerated() {
                let t = T(b, pos) + Double(j) * 0.011 + rng.range(0, 0.006)
                let pan = -0.35 + 0.7 * Double(j) / Double(c.voicing.count - 1)
                m.add(epiano(mtof(Double(note)), gate: l * beat, vel: v * rng.range(0.85, 1.05)),
                      at: t, gain: 0.2, pan: pan, send: 0.3)
            }
        }
    }

    // Brushes, ride, feathered kick
    let rideP: [(Double, Double)] = [(0, 0.7), (1, 0.55), (1.667, 0.38), (2, 0.7), (3, 0.55), (3.667, 0.38)]
    for b in 0..<bars {
        for q in 0..<4 {
            m.add(brushSweep(dur: beat, rng: &rng), at: T(b, Double(q)), gain: 0.05, pan: -0.2, send: 0.15)
            if q == 1 || q == 3 {
                m.add(brushTap(vel: 0.8 + rng.range(-0.1, 0.1), rng: &rng), at: T(b, Double(q)) + rng.range(-0.004, 0.004),
                      gain: 0.3, pan: -0.2, send: 0.2)
                m.add(hat(vel: 0.5, open: false, rng: &rng, lpf: 6000), at: T(b, Double(q)), gain: 0.08, pan: 0.25, send: 0.1)
            }
            if q == 0 || q == 2 {
                m.add(kick(vel: 0.35, f0: 110, f1: 50, decay: 0.25, click: 0.05, rng: &rng), at: T(b, Double(q)),
                      gain: 0.35, pan: 0, send: 0.05)
            }
        }
        for (pos, v) in rideP where !(pos == 1.667 && rng.chance(0.25)) {
            m.add(ride(vel: v + rng.range(-0.05, 0.05), rng: &rng), at: T(b, pos) + rng.range(-0.004, 0.004),
                  gain: 0.13, pan: 0.4, send: 0.2)
        }
    }

    // Muted trumpet lead: (bar, beat, midi, beats, vel)
    let lead: [(Int, Double, Int, Double, Double)] = [
        (1, 2.667, 69, 0.33, 0.7), (1, 3, 72, 0.6, 0.75), (1, 3.667, 74, 2.4, 0.85),
        (2, 3, 72, 0.3, 0.65), (2, 3.667, 70, 0.33, 0.7), (3, 0, 69, 1.5, 0.8), (3, 2, 65, 1.0, 0.7),
        (4, 1.667, 76, 0.33, 0.75), (4, 2, 74, 0.6, 0.8), (4, 2.667, 69, 1.8, 0.75),
        (5, 1, 70, 0.6, 0.7), (5, 1.667, 67, 0.33, 0.65), (5, 2, 64, 1.5, 0.7),
        (6, 0, 61, 0.6, 0.7), (6, 0.667, 64, 0.33, 0.65), (6, 1, 67, 0.6, 0.72), (6, 1.667, 70, 1.3, 0.8),
        (7, 0.667, 65, 2.4, 0.7),
        (9, 1.667, 74, 0.33, 0.75), (9, 2, 72, 0.6, 0.75), (9, 2.667, 69, 0.33, 0.7), (9, 3, 65, 1.2, 0.75),
        (10, 2, 70, 0.6, 0.72), (10, 2.667, 69, 0.33, 0.65), (10, 3, 67, 0.6, 0.7), (10, 3.667, 65, 0.33, 0.65),
        (11, 0, 62, 2.5, 0.72),
        (12, 1, 64, 0.6, 0.7), (12, 1.667, 65, 0.33, 0.68), (12, 2, 69, 0.6, 0.75), (12, 2.667, 72, 0.33, 0.78), (12, 3, 76, 1.5, 0.85),
        (13, 1, 74, 0.6, 0.78), (13, 1.667, 70, 1.0, 0.75), (13, 2.667, 67, 0.33, 0.68), (13, 3, 64, 1.0, 0.7),
        (14, 0, 70, 0.6, 0.75), (14, 0.667, 69, 0.33, 0.68), (14, 1, 67, 0.6, 0.7), (14, 1.667, 64, 0.33, 0.68), (14, 2, 61, 1.6, 0.72),
        (15, 3, 69, 0.6, 0.7), (15, 3.667, 70, 0.33, 0.72),
        (16, 0, 74, 2.0, 0.85), (16, 2.667, 72, 0.33, 0.72), (16, 3, 70, 0.6, 0.72), (16, 3.667, 69, 0.33, 0.7),
        (17, 0, 67, 1.5, 0.75), (17, 1.667, 70, 0.33, 0.7), (17, 2, 74, 0.6, 0.78), (17, 2.667, 76, 1.2, 0.85),
        (18, 1, 76, 0.6, 0.8), (18, 1.667, 72, 0.33, 0.72), (18, 2, 69, 1.5, 0.75),
        (19, 1, 76, 1.5, 0.85), (19, 2.667, 74, 0.33, 0.75), (19, 3, 69, 1.0, 0.72),
        (20, 0.667, 70, 0.33, 0.7), (20, 1, 67, 0.6, 0.7), (20, 1.667, 64, 0.33, 0.68), (20, 2, 62, 1.5, 0.72),
        (21, 1, 61, 0.6, 0.7), (21, 1.667, 64, 0.33, 0.7), (21, 2, 67, 0.6, 0.72), (21, 2.667, 70, 0.33, 0.75), (21, 3, 73, 1.2, 0.8),
        (22, 0, 74, 3.0, 0.85),
        (26, 2.667, 69, 0.33, 0.65), (26, 3, 72, 0.6, 0.7), (26, 3.667, 74, 1.5, 0.75),
        (27, 2.667, 70, 0.33, 0.65), (27, 3, 69, 1.5, 0.7),
        (30, 1, 65, 0.6, 0.65), (30, 1.667, 64, 0.33, 0.62), (30, 2, 61, 2.0, 0.68),
    ]
    for (bar, pos, note, dur, v) in lead {
        m.add(trumpet(mtof(Double(note)), gate: dur * beat, vel: v, rng: &rng),
              at: T(bar, pos) + rng.range(-0.008, 0.012), gain: 0.33, pan: 0.12, send: 0.38)
    }

    reverb(m, room: 0.8, damp: 0.45, wet: 0.9, predelay: 0.025)
    return m
}

// MARK: - Track 2: street-b (dusty trip-hop, 90 BPM, C minor, swung 16ths)

func streetB() -> Mix {
    let bpm = 90.0, beat = 60 / bpm, s16 = beat / 4, bars = 40, swing = 0.22
    let m = Mix(seconds: Double(bars) * 4 * beat)
    var rng = RNG(202)
    func T16(_ bar: Int, _ step: Double) -> Double {
        let sw = (step == step.rounded(.down) && Int(step) % 2 == 1) ? swing : 0
        return (Double(bar) * 16 + step + sw) * s16
    }
    // Sections: 0-3 intro, 4-15 beat, 16-23 breakdown, 24-37 beat, 38-39 outro
    func beatOn(_ b: Int) -> Bool { (4...15).contains(b) || (24...37).contains(b) }
    func breakdown(_ b: Int) -> Bool { (16...23).contains(b) }

    let padV: [[Double]] = [[48, 55, 58, 62, 63], [44, 51, 55, 60, 63], [41, 48, 51, 55, 56], [43, 50, 53, 56, 59]]
    let subRoot: [Double] = [36, 32, 29, 31]
    let lhDyad: [[Double]] = [[48, 55], [44, 51], [41, 48], [43, 50]]
    // Piano motif per 2-bar block: (barOffset, 16th, midi, len16)
    let motif: [[(Int, Double, Double, Double)]] = [
        [(0, 0, 67, 3), (0, 3, 75, 3), (0, 6, 74, 2), (0, 8, 72, 6), (1, 2, 70, 2), (1, 4, 67, 4), (1, 10, 63, 6)],
        [(0, 0, 72, 3), (0, 3, 79, 3), (0, 6, 75, 2), (0, 8, 72, 6), (1, 2, 70, 2), (1, 4, 68, 8)],
        [(0, 0, 68, 3), (0, 3, 75, 3), (0, 6, 72, 2), (0, 8, 67, 6), (1, 2, 65, 2), (1, 4, 63, 4), (1, 8, 60, 8)],
        [(0, 0, 67, 3), (0, 3, 74, 3), (0, 6, 71, 2), (0, 8, 68, 6), (1, 2, 67, 2), (1, 4, 65, 4), (1, 8, 62, 4), (1, 12, 71, 4)],
    ]

    for block in 0..<(bars / 2) {
        let b0 = block * 2, ci = block % 4
        // Tape-wobble pad
        var po = PadOpts()
        po.attack = 0.9; po.release = 1.4; po.cutoff = breakdown(b0) ? 1100 : 800; po.q = 0.9
        po.saws = 2; po.detune = 6; po.wobble = 9; po.spread = 0.7; po.hpf = 110
        let (pl, pr) = pad(padV[ci], gate: 8 * beat - 0.3, o: po, rng: &rng)
        m.addStereo(pl, pr, at: T16(b0, 0), gain: 0.42, send: 0.3)

        // Piano motif with dotted-8th echoes
        let soft = breakdown(b0)
        let up = (24...35).contains(b0)
        for (bo, st, note, l) in motif[ci] {
            if soft && bo == 1 { continue }
            let vel = (soft ? 0.5 : 0.62) + rng.range(-0.06, 0.06)
            let t = T16(b0 + bo, st) + rng.range(-0.004, 0.008)
            let n = note + (up && bo == 0 && st == 0 ? 12 : 0)
            let x = piano(mtof(n), gate: l * s16 * 1.1, vel: vel, rng: &rng, maxF: 5500, decay: 0.8)
            m.add(x, at: t, gain: 0.42, pan: 0.15, send: 0.3)
            m.add(x, at: t + 3 * s16, gain: 0.13, pan: -0.5, send: 0.4)
            m.add(x, at: t + 6 * s16, gain: 0.06, pan: 0.6, send: 0.5)
            if up && (st == 0 || st == 8) && bo == 0 {
                m.add(piano(mtof(note - 3 - (note.truncatingRemainder(dividingBy: 12) == 7 ? 1 : 0)), gate: l * s16, vel: vel * 0.7,
                            rng: &rng, maxF: 5000, decay: 0.8), at: t + 0.01, gain: 0.25, pan: 0.25, send: 0.3)
            }
        }
        // Left-hand dyad
        if !(0...3).contains(b0) {
            for (j, n) in lhDyad[ci].enumerated() {
                m.add(piano(mtof(n), gate: 7 * beat, vel: soft ? 0.42 : 0.38, rng: &rng, maxF: 3500, decay: 1.2),
                      at: T16(b0, 0) + Double(j) * 0.015, gain: 0.3, pan: -0.2, send: 0.25)
            }
        }
    }

    // Drums + sub
    let kA: [Double] = [0, 7, 10], kB: [Double] = [0, 3, 10]
    for b in 0..<bars {
        let ci = (b / 2) % 4, alt = b % 2 == 1
        if beatOn(b) {
            for st in (alt ? kB : kA) {
                m.add(kick(vel: st == 0 ? 0.95 : 0.8, f0: 140, f1: 46, decay: 0.32, drive: 2.0, click: 0.25, rng: &rng),
                      at: T16(b, st), gain: 0.5, pan: 0, send: 0.04)
            }
            for st in [4.0, 12.0] {
                m.add(snare(vel: 0.85 + rng.range(-0.05, 0.05), tone: 180, tail: 0.2, lpf: 5500, rng: &rng),
                      at: T16(b, st) + 0.008, gain: 0.36, pan: 0.05, send: 0.2)
            }
            let ghost: Double = alt ? 9 : 15
            m.add(snare(vel: 0.22, tone: 190, tail: 0.08, lpf: 5000, rng: &rng), at: T16(b, ghost), gain: 0.3, pan: 0.05, send: 0.1)
            // sub follows the kick
            let r = mtof(subRoot[ci])
            let s1 = alt ? 3.0 : 7.0
            m.add(sub(r, gate: s1 * s16 * 0.95, vel: 0.9), at: T16(b, 0), gain: 0.55, pan: 0, send: 0)
            m.add(sub(r, gate: (10 - s1) * s16 * 0.9, vel: 0.75), at: T16(b, s1), gain: 0.55, pan: 0, send: 0)
            let lastNote = (ci == 3 && alt) ? mtof(35) : r
            m.add(sub(lastNote, gate: 5.5 * s16, vel: 0.8), at: T16(b, 10), gain: 0.55, pan: 0, send: 0)
        } else if breakdown(b) && !alt {
            m.add(sub(mtof(subRoot[ci]), gate: 7 * beat, vel: 0.55), at: T16(b, 0), gain: 0.5, pan: 0, send: 0)
        }
        // hats
        for st in 0..<16 {
            let s = Double(st)
            var v = 0.0
            if beatOn(b) { v = st % 4 == 0 ? 0.55 : (st % 2 == 0 ? 0.4 : (rng.chance(0.35) ? 0.15 : 0)) }
            else if breakdown(b) { v = st % 4 == 2 ? 0.3 : 0 }
            else { v = st % 2 == 0 ? (st % 4 == 0 ? 0.35 : 0.25) : 0 }
            if v == 0 { continue }
            let open = beatOn(b) && alt && st == 14 && (b / 2) % 2 == 1
            m.add(hat(vel: v * rng.range(0.85, 1.1), open: open, rng: &rng, lpf: 8000), at: T16(b, s),
                  gain: 0.2, pan: 0.3, send: 0.08)
        }
    }

    addCrackle(m, level: 0.2, rng: &rng)
    reverb(m, room: 0.6, damp: 0.6, wet: 0.8, predelay: 0.015, highCut: 5000)
    return m
}

// MARK: - Track 3: heat (police close, 120 BPM, E phrygian tension)

func heat() -> Mix {
    let bpm = 120.0, beat = 60 / bpm, s16 = beat / 4, bars = 52
    let m = Mix(seconds: Double(bars) * 4 * beat)
    var rng = RNG(303)
    func T(_ bar: Int, _ b: Double) -> Double { (Double(bar) * 4 + b) * beat }
    // Sections: 0-7 intro, 8-23 A, 24-31 breakdown, 32-47 B, 48-51 outro
    func full(_ b: Int) -> Bool { (8...23).contains(b) || (32...47).contains(b) }
    func brk(_ b: Int) -> Bool { (24...31).contains(b) }

    let roots = [28, 28, 29, 28, 36, 36, 35, 34]
    let ost = [0, 0, 12, 0, 0, 12, 0, 0, 0, 0, 12, 0, 3, 0, 1, 0]
    let stabs: [Int: [Double]] = [28: [40, 47, 52, 55], 29: [41, 48, 53, 56], 36: [36, 43, 48, 51], 35: [35, 42, 47, 50], 34: [34, 41, 46, 49]]

    // Bass ostinato
    for b in 0..<bars {
        let root = roots[b % 8]
        let base: Double = brk(b) ? 380 : (full(b) ? 900 : 560)
        for st in 0..<16 {
            if brk(b) && st % 2 == 1 { continue }
            let note = Double(root + ost[st]) + 12
            let accent = st % 4 == 0
            let f = mtof(note)
            let len = Int(0.2 * SR)
            var x = [Double](repeating: 0, count: len)
            var sw = Saw(0), sq = Pulse(ph: 0, w: 0.5)
            var flt = SVF()
            let vel = (accent ? 0.9 : 0.68) + rng.range(-0.04, 0.04)
            let lfo = 0.85 + 0.15 * sin(TAU * Double(b * 16 + st) / 128)
            for i in 0..<len {
                let t = Double(i) / SR
                if i & 15 == 0 { flt.set(base * lfo * (1 + 2.2 * vel * exp(-t / 0.04)), 2.0) }
                let e = env(t, a: 0.003, d: 0.08, s: 0.5, r: 0.04, gate: s16 * 0.8)
                let y = flt.tick(0.6 * sw.tick(f) + 0.5 * sq.tick(f / 2)).lp
                x[i] = tanh(1.8 * y) * e * vel
            }
            m.add(x, at: T(b, Double(st) / 4), gain: 0.42, pan: -0.05, send: 0.05)
        }
    }

    for b in 0..<bars {
        let root = roots[b % 8]
        // ticking clock (all sections), hats in full sections
        for q in 0..<4 {
            var tk = [Double](repeating: 0, count: Int(0.03 * SR))
            var bp = SVF(q == 0 ? 2300 : 1900, 6)
            for i in 0..<tk.count { let t = Double(i) / SR; tk[i] = bp.tick(i < 40 ? rng.bi() : 0).bp * exp(-t / 0.006) * 0.25 }
            m.add(tk, at: T(b, Double(q)), gain: 0.35, pan: -0.45, send: 0.15)
        }
        if full(b) || (0...7).contains(b) || b >= 48 {
            let dense = full(b)
            for st in 0..<16 where dense || st % 2 == 0 {
                let v = (st % 4 == 2 ? 0.55 : (st % 2 == 0 ? 0.35 : 0.22)) * rng.range(0.85, 1.1)
                let open = dense && st == 14 && b % 4 == 3
                m.add(hat(vel: v, open: open, rng: &rng, lpf: 9000), at: T(b, Double(st) / 4),
                      gain: 0.14, pan: 0.35, send: 0.06)
            }
        }
        if full(b) {
            for pos in [0.0, 2.0] + (b % 2 == 1 ? [3.5] : []) {
                m.add(kick(vel: pos == 3.5 ? 0.6 : 0.85, f0: 130, f1: 44, decay: 0.28, drive: 1.8, click: 0.2, rng: &rng),
                      at: T(b, pos), gain: 0.5, pan: 0, send: 0.04)
            }
            // low brass stabs
            if let ch = stabs[root] {
                if b % 2 == 0 {
                    let (l, r) = brass(ch, gate: 0.32, vel: 0.85, rng: &rng)
                    m.addStereo(l, r, at: T(b, 0), gain: 0.42, send: 0.3)
                }
                if b % 4 == 3 {
                    let (l, r) = brass(ch, gate: 0.14, vel: 0.7, rng: &rng)
                    m.addStereo(l, r, at: T(b, 2.5), gain: 0.36, send: 0.3)
                    let (l2, r2) = brass(ch, gate: 0.14, vel: 0.75, rng: &rng)
                    m.addStereo(l2, r2, at: T(b, 3.0), gain: 0.36, send: 0.3)
                }
            }
        }
        if brk(b) && b % 2 == 0 {
            m.add(heartbeat(vel: 0.8), at: T(b, 0), gain: 0.5, pan: 0, send: 0.1)
            m.add(heartbeat(vel: 0.6), at: T(b, 2), gain: 0.5, pan: 0, send: 0.1)
        }
    }

    // Dissonant rising string pad: overlapping Hann-windowed voices that each glide up
    for k in 0..<(bars / 4) {
        let b0 = k * 4
        var po = PadOpts()
        po.hann = true; po.glide = 3; po.cutoff = 1100; po.cutoffEnd = 2600; po.q = 0.8
        po.saws = 3; po.detune = 10; po.vibRate = 5; po.vibCents = 6; po.spread = 0.9; po.hpf = 150
        let cluster: [Double] = [52, 53, 58, 64].map { $0 + Double(k % 2) }
        let (l, r) = pad(cluster, gate: 8 * 4 * beat, o: po, rng: &rng)
        m.addStereo(l, r, at: T(b0, 0), gain: brk(b0) ? 0.34 : 0.26, send: 0.4)
    }

    // Distant two-tone siren swells
    for (j, b0) in [4, 12, 20, 28, 36, 44].enumerated() {
        let s = siren(dur: 8, lo: 494, hi: 659, period: 1.1, rng: &rng)
        m.add(s, at: T(b0, 0), gain: 0.05, pan: j % 2 == 0 ? -0.6 : 0.6, send: 1.0)
    }

    reverb(m, room: 0.75, damp: 0.5, wet: 0.85, predelay: 0.02)
    return m
}

// MARK: - Track 4: finale (last nights, 70 BPM, B minor, building)

func finale() -> Mix {
    let bpm = 70.0, beat = 60 / bpm, bars = 32
    let m = Mix(seconds: Double(bars) * 4 * beat)
    var rng = RNG(404)
    func T(_ bar: Int, _ b: Double) -> Double { (Double(bar) * 4 + b) * beat }
    let intensity: [Double] = (0..<bars).map { b in
        switch b {
        case 0..<8: return 0.4
        case 8..<16: return 0.6
        case 16..<24: return 0.8
        case 24..<28: return 1.0
        case 28..<30: return 0.85
        default: return 0.6
        }
    }
    let voicings: [[Double]] = [
        [47, 54, 59, 62, 66], [43, 50, 55, 59, 62], [40, 52, 55, 59, 64], [42, 49, 54, 58, 61],
        [47, 54, 59, 62, 66], [43, 50, 54, 59, 62], [48, 52, 55, 60, 64], [42, 52, 54, 58, 61],
    ]
    let rootsLow: [Double] = [35, 31, 28, 30, 35, 31, 36, 30]

    for b in 0..<bars {
        let I = intensity[b], ci = b % 8
        // Wide string pad
        var po = PadOpts()
        po.attack = 1.0; po.release = 1.8; po.cutoff = 600 + 1800 * I; po.q = 0.7
        po.saws = 3; po.detune = 12; po.vibRate = 4.8; po.vibCents = 5; po.spread = 1.0; po.hpf = 70
        let (l, r) = pad(voicings[ci], gate: 4 * beat, o: po, rng: &rng)
        m.addStereo(l, r, at: T(b, 0), gain: 0.25 + 0.25 * I, send: 0.5)
        if b >= 16 {
            var up = po
            up.cutoff = 1500 + 1800 * I; up.saws = 2; up.hpf = 300
            let (l2, r2) = pad(voicings[ci].suffix(3).map { $0 + 12 }, gate: 4 * beat, o: up, rng: &rng)
            m.addStereo(l2, r2, at: T(b, 0), gain: 0.18 * I, send: 0.55)
        }
        // Low piano octave on the downbeat
        let rl = rootsLow[ci]
        for (j, n) in [rl, rl + 12].enumerated() {
            m.add(piano(mtof(n), gate: 4 * beat, vel: 0.45 + 0.35 * I, rng: &rng, maxF: 4000, decay: 1.4),
                  at: T(b, 0) + Double(j) * 0.01, gain: 0.4, pan: -0.15, send: 0.35)
        }
        // Tolling bell every two bars
        if b % 2 == 0 {
            m.add(bell(mtof(59), vel: 0.5 + 0.3 * I, dur: 7, rng: &rng), at: T(b, 0), gain: 0.32, pan: 0.2, send: 0.5)
        }
        // Heartbeat from bar 8
        if b >= 8 {
            for q in 0..<4 {
                m.add(heartbeat(vel: 0.5 + 0.5 * I), at: T(b, Double(q)), gain: 0.32 + 0.12 * I, pan: 0, send: 0.08)
            }
        }
        // Piano arpeggio (8ths) in the second half
        if b >= 16 {
            let v = voicings[ci].suffix(4).map { $0 + 12 }
            let pat = [0, 1, 2, 3, 2, 1, 2, 1]
            for (k, idx) in pat.enumerated() {
                m.add(piano(mtof(v[idx]), gate: 0.9 * beat, vel: 0.3 + 0.15 * I, rng: &rng, maxF: 6000),
                      at: T(b, Double(k) * 0.5) + rng.range(0, 0.008), gain: 0.2, pan: 0.35, send: 0.45)
            }
        }
    }
    // Piano melody in bars 16-31 (doubled at the octave from bar 24)
    let mel: [(Int, Double, Double, Double)] = [
        (0, 0, 78, 2), (0, 2, 74, 1), (0, 3, 73, 1), (1, 0, 71, 3), (1, 3, 74, 1),
        (2, 0, 79, 2), (2, 2, 78, 1), (2, 3, 76, 1), (3, 0, 73, 3), (3, 3, 70, 1),
        (4, 0, 71, 2), (4, 2, 74, 2), (5, 0, 78, 4), (6, 0, 76, 2), (6, 2, 79, 1), (6, 3, 76, 1),
        (7, 0, 76, 1), (7, 1, 73, 1), (7, 2, 70, 2),
    ]
    for cyc in [16, 24] {
        for (bo, pos, n, d) in mel {
            let b = cyc + bo
            let I = intensity[b]
            let t = T(b, pos) + rng.range(0, 0.01)
            m.add(piano(mtof(n), gate: d * beat, vel: 0.55 + 0.25 * I, rng: &rng), at: t, gain: 0.42, pan: 0.05, send: 0.5)
            if cyc == 24 {
                m.add(piano(mtof(n - 12), gate: d * beat, vel: 0.45 + 0.2 * I, rng: &rng), at: t + 0.012, gain: 0.3, pan: -0.1, send: 0.45)
            }
        }
    }

    reverb(m, room: 0.9, damp: 0.35, wet: 0.9, predelay: 0.035)
    return m
}

// MARK: - Mastering (circular)

func rms(_ a: [Float], _ b: [Float]) -> Double {
    var s = 0.0
    for i in 0..<a.count { s += Double(a[i]) * Double(a[i]) + Double(b[i]) * Double(b[i]) }
    return sqrt(s / Double(2 * a.count))
}

func peak(_ a: [Float], _ b: [Float]) -> Double {
    var p: Float = 0
    for i in 0..<a.count { p = max(p, abs(a[i]), abs(b[i])) }
    return Double(p)
}

func limit(_ a: [Double], _ b: [Double], gain: Double, ceiling: Double) -> ([Float], [Float], Double) {
    let n = a.count, W = Int(0.0015 * SR)
    var mn = [Double](repeating: 1, count: n)
    for i in 0..<n {
        let pk = max(abs(a[i]), abs(b[i])) * gain
        if pk > ceiling {
            let g = ceiling / pk
            for j in (i - W)...(i + W) { let k = (j + n) % n; if g < mn[k] { mn[k] = g } }
        }
    }
    let relC = 1 - exp(-1 / (0.15 * SR))
    var e = [Double](repeating: 1, count: n)
    var env = 1.0
    for _ in 0..<2 { for i in 0..<n { env = min(mn[i], env + (1 - env) * relC); e[i] = env } }
    let h = W / 2
    var sum = 0.0
    for j in -h...h { sum += e[(j + n) % n] }
    var oL = [Float](repeating: 0, count: n), oR = [Float](repeating: 0, count: n)
    var minG = 1.0
    for i in 0..<n {
        let g = sum / Double(2 * h + 1)
        minG = min(minG, g)
        oL[i] = Float(max(-ceiling, min(ceiling, a[i] * gain * g)))
        oR[i] = Float(max(-ceiling, min(ceiling, b[i] * gain * g)))
        sum += e[(i + h + 1) % n] - e[(i - h + n) % n]
    }
    return (oL, oR, minG)
}

func master(_ m: Mix, targetRMS: Double, ceiling: Double) -> ([Float], [Float]) {
    let n = m.n
    var a = [Double](repeating: 0, count: n), b = [Double](repeating: 0, count: n)
    var hl = OnePole(22), hr = OnePole(22)
    for pass in 0..<2 {
        for i in 0..<n {
            let l = hl.hp(Double(m.L[i])), r = hr.hp(Double(m.R[i]))
            if pass == 1 { a[i] = l; b[i] = r }
        }
    }
    var pre = 0.0
    for i in 0..<n { pre += a[i] * a[i] + b[i] * b[i] }
    var gain = targetRMS / sqrt(pre / Double(2 * n))
    var out: ([Float], [Float], Double) = ([], [], 1)
    for _ in 0..<5 {
        out = limit(a, b, gain: gain, ceiling: ceiling)
        gain *= targetRMS / rms(out.0, out.1)
    }
    out = limit(a, b, gain: gain, ceiling: ceiling)
    print(String(format: "    max gain reduction %.1f dB", -linToDb(out.2)))
    return (out.0, out.1)
}

// MARK: - IO + analysis

func readAudio(_ url: URL) throws -> ([Float], [Float], Double) {
    let f = try AVAudioFile(forReading: url)
    let fmt = f.processingFormat
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(f.length))!
    try f.read(into: buf)
    let n = Int(buf.frameLength)
    let c0 = buf.floatChannelData![0], c1 = buf.floatChannelData![fmt.channelCount > 1 ? 1 : 0]
    return (Array(UnsafeBufferPointer(start: c0, count: n)), Array(UnsafeBufferPointer(start: c1, count: n)), fmt.sampleRate)
}

func writeWav(_ url: URL, _ L: [Float], _ R: [Float]) throws {
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SR, AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
    ]
    let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SR, channels: 2, interleaved: false)!
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(L.count))!
    buf.frameLength = AVAudioFrameCount(L.count)
    L.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: L.count) }
    R.withUnsafeBufferPointer { buf.floatChannelData![1].update(from: $0.baseAddress!, count: R.count) }
    try file.write(from: buf)
}

func analyse(_ label: String, _ L: [Float], _ R: [Float], sr: Double) {
    let n = L.count
    var sumL = 0.0, sumR = 0.0, clip = 0, meanDiff = 0.0, maxDiff: Float = 0
    for i in 0..<n {
        sumL += Double(L[i]); sumR += Double(R[i])
        if abs(L[i]) >= 0.999 || abs(R[i]) >= 0.999 { clip += 1 }
        if i > 0 {
            let d = max(abs(L[i] - L[i - 1]), abs(R[i] - R[i - 1]))
            meanDiff += Double(d); maxDiff = max(maxDiff, d)
        }
    }
    meanDiff /= Double(n - 1)
    let jump = max(abs(L[n - 1] - L[0]), abs(R[n - 1] - R[0]))
    var localDiff = 0.0
    for i in (n - 64)..<(n - 1) { localDiff += Double(max(abs(L[i + 1] - L[i]), abs(R[i + 1] - R[i]))) }
    localDiff /= 63
    let w = Int(0.05 * sr)
    let head = rms(Array(L[0..<w]), Array(R[0..<w])), tail = rms(Array(L[(n - w)...]), Array(R[(n - w)...]))
    print(String(format: "  [%@] %.2f s  RMS %.2f dBFS  peak %.2f dBFS  DC L %.1e R %.1e  clipped %d",
                 label, Double(n) / sr, linToDb(rms(L, R)), linToDb(peak(L, R)), sumL / Double(n), sumR / Double(n), clip))
    print(String(format: "      loop: last->first jump %.5f (mean step %.5f, local step %.5f, max step %.4f)  first/last 50ms RMS %.2f / %.2f dB",
                 Double(jump), meanDiff, localDiff, Double(maxDiff), linToDb(head), linToDb(tail)))
}

// MARK: - Main

let fm = FileManager.default
let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
let resDir = cwd.appendingPathComponent("NoirMarket/Resources")
let refURL = resDir.appendingPathComponent("game-music.mp3")
guard fm.fileExists(atPath: refURL.path) else {
    print("Run from native/ (NoirMarket/Resources/game-music.mp3 not found)"); exit(1)
}
let tmpDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NOIR_MUSIC_TMP"] ?? NSTemporaryDirectory())
    .appendingPathComponent("noir-music")
try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)

let (refL, refR, refSR) = try readAudio(refURL)
let refRMS = rms(refL, refR)
print(String(format: "Reference game-music.mp3: %.1f s, RMS %.2f dBFS, peak %.2f dBFS",
             Double(refL.count) / refSR, linToDb(refRMS), linToDb(peak(refL, refR))))

let ceiling = dbToLin(-2.0)
let all: [(String, () -> Mix)] = [("street-a", streetA), ("street-b", streetB), ("heat", heat), ("finale", finale)]
let wanted = Set(CommandLine.arguments.dropFirst())

for (name, build) in all where wanted.isEmpty || wanted.contains(name) {
    let t0 = Date()
    print("\n\(name): rendering…")
    let mix = build()
    let (L, R) = master(mix, targetRMS: refRMS, ceiling: ceiling)
    analyse("wav", L, R, sr: SR)
    let wav = tmpDir.appendingPathComponent("music-\(name).wav")
    let out = resDir.appendingPathComponent("music-\(name).m4a")
    try writeWav(wav, L, R)
    try? fm.removeItem(at: out)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
    p.arguments = ["-f", "m4af", "-d", "aac", "-b", "160000", wav.path, out.path]
    try p.run(); p.waitUntilExit()
    guard p.terminationStatus == 0 else { print("afconvert failed"); exit(1) }
    let (dL, dR, dSR) = try readAudio(out)
    analyse("m4a", dL, dR, sr: dSR)
    let size = (try fm.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
    print(String(format: "  -> %@  %.2f MB  (%d frames, wav %d)  %.1f s render",
                 out.lastPathComponent, Double(size) / 1_048_576, dL.count, L.count, Date().timeIntervalSince(t0)))
}
