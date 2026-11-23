#!/usr/bin/env python3
"""
Port of MAME's galaxian_discrete / mooncrst_discrete sound graph
(src/mame/galaxian/galaxian_a.cpp, discrete nodes from src/devices/sound/disc_*.hxx)
to plain Python, so the RTL can be compared against MAME's behaviour without a
MAME build or ROMs.

Each node follows the MAME step() code for the options galaxian_a.cpp uses,
at MAME's default 48 kHz stream rate. Inputs come from the same script file
the RTL testbench reads ("time_ms signal hexvalue" per line).

Usage: mame_ref.py script.txt out.wav [--mooncrst]
"""
import math, sys, wave, struct

SR = 48000.0
DT = 1.0 / SR

def rc_exp(rc, dt=DT):
    return 1.0 - math.exp(-dt / rc)

K = 1e3
GAL = dict(R15=100*K, R16=220*K, R17=470*K, R18=1000*K, R19=330*K, R20=15*K, R21=100*K,
           R22=100*K, R23=470*K, R24=10*K, R25=100*K, R26=330*K, R27=10*K, R28=100*K,
           R29=220*K, R30=10*K, R31=47*K, R32=47*K, R33=10*K, R34=5.1*K, MCRST_R34=15*K,
           R35=150*K, R36=22*K, R37=470*K, R38=33*K, R39=22*K, R40=2.2*K*0.6, R41=100*K,
           R43=2.2*K, R44=10*K, R45=22*K, R46=10*K, R47=2.2*K, R48=2.2*K, R49=10*K,
           R50=22*K, R51=33*K, R52=15*K, R91=10*K,
           C15=1e-6, C17=0.01e-6, C18=0.01e-6, C19=0.01e-6, C20=0.1e-6, C21=2.2e-6,
           C22=0.01e-6, C23=0.01e-6, C25=1e-6, C26=0.01e-6, C27=0.01e-6, C28=47e-6, C46=0.1e-6)
G = GAL
TTL_OUT = 4.0
MASTER = 18432000
SOUND_CLOCK = MASTER / 6 / 2          # 1.536 MHz
RNG_RATE = MASTER / 3 * 2


class LFSR:
    """DISCRETE_LFSR_NOISE with galaxian_lfsr: 17 bits, XOR of bits 4 and 16,
    second input inverted, shifted into bit 0, output = F0."""
    def __init__(self, clock):
        self.reg = 0
        self.t_clock = 1.0 / clock
        self.t_left = 0.0
        self.out = 0

    def step(self):
        cycles = (self.t_left + DT) / self.t_clock
        n = int(cycles)
        self.t_left = (cycles - n) * self.t_clock
        for _ in range(n):
            b4 = (self.reg >> 4) & 1
            b16 = (self.reg >> 16) & 1
            f0 = b4 ^ (b16 ^ 1)
            self.reg = ((self.reg << 1) | f0) & 0x1ffff
            self.out = f0
        return self.out


class SquareFix:
    def __init__(self, freq, duty=50):
        self.t_off = 1.0 / freq
        self.t_on = self.t_off * duty / 100
        self.t_off -= self.t_on
        self.ff = 1
        self.t_left = self.t_on  # reset: ff=1, t_left = t_on (approximately)

    def step(self):
        self.t_left -= DT
        while self.t_left <= 0:
            self.ff ^= 1
            self.t_left += self.t_on if self.ff else self.t_off
        return self.ff


class Astable555CV:
    """dsd_555_astbl with a CV node, v_charge = 5 V."""
    def __init__(self, r1, r2, c, out_type, v_out_high):
        self.tc = (r1 + r2) * c
        self.td = r2 * c
        self.ec = rc_exp(self.tc)
        self.ed = rc_exp(self.td)
        self.vcap = 0.0
        self.ff = 1
        self.out_type = out_type   # 'energy' or 'sqw'
        self.vh = v_out_high
        self.out = 0.0

    def step(self, enable, cv):
        if not enable:
            self.out = 0.0
            self.ff = 1
            self.vcap = 0.0
            return self.out
        if cv < 0.25:
            return self.out
        th, tr = cv, cv / 2.0
        v = self.vcap
        ff = self.ff
        cnt = 0
        if v >= th:
            ff = 0; cnt += 1
        elif v <= tr:
            ff = 1; cnt += 1
        dt = DT
        x_time = 0.0
        upd = False
        vch = 5.0
        while True:
            if ff:
                e = rc_exp(self.tc, dt) if upd else self.ec
                vn = v + (vch - v) * e
                dt = 0
                if vn >= th:
                    dt = self.tc * math.log(1.0 / (1.0 - ((vn - th) / (vch - v))))
                    x_time = dt
                    vn = th; ff = 0; cnt += 1; upd = True
            else:
                e = rc_exp(self.td, dt) if upd else self.ed
                vn = v - v * e
                dt = 0
                if vn <= tr:
                    if vn < tr:
                        dt = self.td * math.log(1.0 / (1.0 - ((tr - vn) / v)))
                    x_time = dt
                    vn = tr; ff = 1; cnt += 1; upd = True
            v = vn
            if not dt:
                break
        self.vcap = v
        x_time /= DT
        if self.out_type == 'energy':
            if x_time == 0:
                x_time = 1.0
            o = self.vh * (x_time if ff else (1.0 - x_time))
        else:
            if cnt >= 2:
                o = 0.0 if self.ff else self.vh
            else:
                o = ff * self.vh
        self.ff = ff
        self.out = o
        return o


class CC555:
    """dsd_555_cc type 0 (no rBias/rGnd/rDis), output = cap voltage."""
    def __init__(self, r, c, vcc=5.0, vj=0.7):
        self.r, self.c, self.vcc, self.vj = r, c, vcc, vj
        self.th, self.tr = vcc * 2 / 3, vcc / 3
        self.v = 0.0
        self.ff = 1

    def step(self, vin):
        lim = vin + self.vj
        i = (self.vcc - lim) / self.r
        if i < 0:
            i = 0
        v = self.v
        dt = DT
        ff = self.ff
        while True:
            if ff:
                if i == 0:
                    vn = v - v * rc_exp(10e6 * self.c, dt)
                    dt = 0
                else:
                    vn = v + i * dt / self.c
                    if vn > lim:
                        vn = lim
                    dt = 0
                    if vn >= self.th:
                        dt = self.c * (vn - self.th) / i
                        vn = self.th
                        ff = 0
            else:
                vn = self.tr
                ff = 1
            v = vn
            if not dt:
                break
        self.v = v
        self.ff = ff
        return v


class RCDisc5:
    def __init__(self, r, c):
        self.e = rc_exp(r * c)
        self.v = 0.0

    def step(self, enable, vin):
        u = max(vin - 0.7, 0.0)
        diff = u - self.v
        if enable:
            if diff < 0:
                diff *= self.e
            self.v += diff
            return self.v
        if diff > 0:
            self.v = u
        return 0.0


class BandPass1M:
    """dst_op_amp_filt, DISC_OP_AMP_FILTER_IS_BAND_PASS_1M, galaxian_bandpass_desc."""
    def __init__(self, r1, r2, rf, c1, c2, vref, vp, vn=0.0):
        self.rtot = 1.0 / (1.0 / r1 + 1.0 / r2)
        self.r1, self.r2, self.vref = r1, r2, vref
        self.vp = vp - 1.5
        self.vn = vn
        fc = 1.0 / (2 * math.pi * math.sqrt(self.rtot * rf * c1 * c2))
        d = (c1 + c2) / math.sqrt(rf / self.rtot * c1 * c2)
        gain = -rf / self.rtot * c2 / (c1 + c2)
        wc = SR * 2.0 * math.tan(math.pi * fc / SR)
        t2 = 2 * SR
        den = t2 * t2 + d * wc * t2 + wc * wc
        self.a1 = 2.0 * (-t2 * t2 + wc * wc) / den
        self.a2 = (t2 * t2 - d * wc * t2 + wc * wc) / den
        b0 = d * wc * t2 / den
        self.b0, self.b1, self.b2 = b0 * gain, 0.0, -b0 * gain
        self.x1 = self.x2 = self.y1 = self.y2 = 0.0
        self.fc, self.q = fc, 1.0 / d

    def step(self, in1, in2=0.0):
        i = (in1 - self.vref) / self.r1 + (in2 - self.vref) / self.r2
        v = i * self.rtot
        vo = (-self.a1 * self.y1 - self.a2 * self.y2 + self.b0 * v + self.b1 * self.x1
              + self.b2 * self.x2 + self.vref)
        self.x2, self.x1 = self.x1, v
        self.y2 = self.y1
        vo = min(max(vo, self.vn), self.vp)
        self.y1 = vo - self.vref
        return vo


def dac_r1(data):
    rs = [G['R18'], G['R17'], G['R16'], G['R15']]
    gt = sum(1 / r for r in rs) + 1 / G['R20'] + 1 / G['R19']
    i = 4.4 / G['R20']
    for b in range(4):
        if (data >> b) & 1:
            i += TTL_OUT / rs[b]
    return i / gt


def run(script, mooncrst=False):
    ev = []
    for line in open(script):
        p = line.split()
        if len(p) == 3:
            ev.append((int(p[0]), p[1], int(p[2], 16)))
    ev.sort(key=lambda e: e[0])
    end_ms = max(e[0] for e in ev if e[1] == 'end')
    st = dict(fs=0, hit=0, fire=0, vol1=0, vol2=0, dac=0, pitch=0xff)
    st['dac'] = 0  # MAME m_lfo_val starts at 0

    lfsr = LFSR(RNG_RATE / 100)
    v2 = SquareFix(60 * 264 / 2)
    dff_last = 0
    noise = 0
    lfo = CC555(G['R21'], G['C15'])
    vco = [Astable555CV(G['R22'], G['R23'], G['C17'], 'energy', 4.5),
           Astable555CV(G['R25'], G['R26'], G['C18'], 'energy', 4.5),
           Astable555CV(G['R28'], G['R29'], G['C19'], 'energy', 4.5)]
    bck_rt = 1.0 / (1 / G['R24'] + 1 / G['R27'] + 1 / G['R30'])
    bck_e = rc_exp(bck_rt * G['C20'])
    bck_v = 0.0
    # note counter
    note_t_clock = 1.0 / SOUND_CLOCK
    note_t_left = 0.0
    note_c1 = 0
    note_c2 = 0
    hit_env = RCDisc5(G['R35'] + G['R36'], G['C21'])
    bp = BandPass1M(G['R35'], G['R36'], G['R37'], G['C22'], G['C23'],
                    5.0 * G['R39'] / (G['R38'] + G['R39']), 5.0)
    fire_rc_e = rc_exp(G['R47'] * G['C28'])
    fire_rc = 0.0
    fire555 = Astable555CV(G['R44'], G['R45'], G['C27'], 'sqw', 1.0)
    fire_env = RCDisc5(G['R41'], G['C25'])
    # final mixer state
    c26_v = 0.0
    if mooncrst:
        r_fix = [G['R51'], G['R50'], G['MCRST_R34'], G['R40'], G['R43']]
        c26_rt = G['R43']
    else:
        c26_rt = 1.0 / (1 / G['R43'] + 1 / G['R91'])
    c26_e = rc_exp(c26_rt * G['C26'])
    amp_e = rc_exp(100e3 * G['C46'])
    amp_v = 0.0

    out = []
    cvs = []
    ei = 0
    n = int(end_ms / 1000.0 * SR)
    for k in range(n):
        t_ms = k * DT * 1000
        while ei < len(ev) and ev[ei][0] <= t_ms:
            _, name, val = ev[ei]
            if name in st:
                st[name] = val
            ei += 1
        # noise
        nb = lfsr.step()
        clk = v2.step()
        if not dff_last and clk:
            noise = nb
        dff_last = clk
        # background
        v100 = dac_r1(st['dac'])
        v105 = lfo.step(v100)
        par = 1.0 / (1 / G['R31'] + 1 / G['R32'] + 1 / G['R33'])
        v110 = v105 * G['R33'] / par - 5.0 * G['R33'] / G['R31']
        v111 = min(max(v110, 0.0), 5.0)
        vs = [vco[i].step((st['fs'] >> i) & 1, v111) for i in range(3)]
        vmix = sum(vs) / 3.0  # equal 10k Millman
        bck_v += (vmix - bck_v) * bck_e
        v120 = bck_v
        # pitch note
        cycles = (note_t_left + DT) / note_t_clock
        inc = int(cycles)
        note_t_left = (cycles - inc) * note_t_clock
        for _ in range(inc):
            note_c1 += 1
            if note_c1 > 255:
                note_c1 = st['pitch']
                note_c2 = (note_c2 + 1) & 15
        qa = TTL_OUT * (note_c2 & 1)
        qc = TTL_OUT * ((note_c2 >> 2) & 1)
        qd = TTL_OUT * ((note_c2 >> 3) & 1)
        # hit
        v155 = hit_env.step(noise, TTL_OUT * st['hit'])
        v157 = bp.step(v155)
        # fire
        f = st['fire']
        v171 = TTL_OUT * f
        v172 = TTL_OUT * (1 - f)
        fire_rc += (v172 - fire_rc) * fire_rc_e
        v178 = (noise * TTL_OUT / G['R46'] + fire_rc / G['R48']) * (1.0 / (1 / G['R46'] + 1 / G['R48']))
        v181 = fire555.step(1, v178)
        v182 = fire_env.step(v181, v171)
        # mixing
        if not mooncrst:
            gi = qa / G['R51'] + qc / G['R50'] + v120 / G['R34']
            gt = 1 / G['R51'] + 1 / G['R50'] + 1 / G['R34']
            if st['vol1']:
                gi += qc / G['R49']; gt += 1 / G['R49']
            if st['vol2']:
                gi += qd / G['R52']; gt += 1 / G['R52']
            v279 = gi / gt
            vt = v182
            c26_v += (vt - c26_v) * c26_e
            vt -= c26_v
            i = v279 / G['R34'] + v157 / G['R40'] + vt / G['R43']
            rt = 1.0 / (1 / G['R34'] + 1 / G['R40'] + 1 / G['R43'] + 1 / G['R91'])
            v = i * rt
        else:
            vt = v182
            c26_v += (vt - c26_v) * c26_e
            vt -= c26_v
            i = (qa / G['R51'] + qc / G['R50'] + v120 / G['MCRST_R34'] + v157 / G['R40']
                 + vt / G['R43'])
            gt = 1 / G['R51'] + 1 / G['R50'] + 1 / G['MCRST_R34'] + 1 / G['R40'] + 1 / G['R43']
            if st['vol1']:
                i += qc / G['R49']; gt += 1 / G['R49']
            if st['vol2']:
                i += qd / G['R52']; gt += 1 / G['R52']
            v = i / gt
        amp_v += (v - amp_v) * amp_e
        v -= amp_v
        out.append(v)
        cvs.append(v111)
    return out, cvs


def write_wav(path, samples, gain, rate=48000):
    with wave.open(path, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(b''.join(struct.pack('<h', max(-32768, min(32767, int(round(s * gain)))))
                               for s in samples))


if __name__ == '__main__':
    script, wav = sys.argv[1], sys.argv[2]
    mc = '--mooncrst' in sys.argv
    o, cvs = run(script, mc)
    # MAME: DISCRETE_OUTPUT(NODE_280, 32767.0/5.0*5) -> 32767 per volt
    write_wav(wav, o, 32767.0)
    import array
    with open(wav.replace('.wav', '.f32'), 'wb') as f:
        array.array('f', o).tofile(f)
    with open(wav.replace('.wav', '_cv.f32'), 'wb') as f:
        array.array('f', cvs).tofile(f)
    print('wrote', wav, len(o), 'samples')
