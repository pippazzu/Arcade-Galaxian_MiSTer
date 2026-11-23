#!/usr/bin/env python3
"""
Compare the RTL model (tb output, 46875 Hz) against the MAME port (48 kHz).

  compare.py out_gal.txt mame_gal.f32 tag

Writes <tag>_rtl.wav, <tag>_spec.png (MAME on top, RTL below) and prints a
metrics table (markdown) for the segments of script.txt.
"""
import sys, struct, zlib, wave
import numpy as np

FS_RTL = 750000 / 16
FS_MAME = 48000.0

SEGMENTS = [  # name, start ms, end ms
    ('FIRE 200 ms', 300, 1500),
    ('FIRE 30 ms', 1500, 2500),
    ('HIT 100 ms', 2500, 5000),
    ('FS1-3, LFO DAC 0', 5000, 7000),
    ('FS1-3, LFO DAC F', 7000, 9000),
    ('PITCH E0/C0/80', 9200, 10100),
]


def load(rtl_txt, mame_f32):
    d = np.loadtxt(rtl_txt)
    r = d[:, 0] / 16384.0           # volts at the final node (OUT_GAIN)
    rcv = d[:, 3] / 65536.0         # VCO control voltage (7T output)
    m = np.fromfile(mame_f32, dtype=np.float32).astype(float)
    mcv = np.fromfile(mame_f32.replace('.f32', '_cv.f32'), dtype=np.float32).astype(float)
    return r, m, rcv, mcv


def cv_period(x, fs):
    drops = np.where(np.diff(x) < -0.3)[0]
    return np.median(np.diff(drops)) / fs if len(drops) > 1 else float('nan')


def seg(x, fs, t0, t1):
    return x[int(t0 / 1000 * fs):int(t1 / 1000 * fs)]


def env_db(x, fs, win_ms=10):
    n = max(1, int(fs * win_ms / 1000))
    k = len(x) // n
    e = np.sqrt(np.mean(x[:k * n].reshape(k, n) ** 2, axis=1) + 1e-20)
    return 20 * np.log10(e), win_ms


def decay_ms(x, fs, drop=20):
    e, w = env_db(x, fs)
    p = np.argmax(e)
    below = np.where(e[p:] < e[p] - drop)[0]
    return (below[0] * w) if len(below) else float('nan'), e[p]


def peak_freq_track(x, fs, nfft=4096, hop=1024, fmin=40, fmax=8000):
    w = np.hanning(nfft)
    f = np.fft.rfftfreq(nfft, 1 / fs)
    sel = (f >= fmin) & (f <= fmax)
    out = []
    for i in range(0, len(x) - nfft, hop):
        s = np.abs(np.fft.rfft(x[i:i + nfft] * w))
        s = s[sel]
        k = np.argmax(s)
        # parabolic interpolation
        if 0 < k < len(s) - 1:
            a, b, c = np.log(s[k - 1] + 1e-12), np.log(s[k] + 1e-12), np.log(s[k + 1] + 1e-12)
            d = 0.5 * (a - c) / (a - 2 * b + c)
        else:
            d = 0
        out.append((i / fs, f[sel][0] + (k + d) * (f[1] - f[0]), 20 * np.log10(s[k] + 1e-12)))
    return np.array(out)


def lfo_period(track):
    """period of the frequency modulation, from autocorrelation of the track"""
    if len(track) < 8:
        return float('nan')
    t = track[:, 0]
    v = track[:, 1] - np.mean(track[:, 1])
    ac = np.correlate(v, v, 'full')[len(v) - 1:]
    ac /= ac[0] + 1e-12
    # first peak after the first zero crossing
    z = np.where(ac < 0)[0]
    if not len(z):
        return float('nan')
    k = z[0] + np.argmax(ac[z[0]:])
    return k * (t[1] - t[0])


def centroid(x, fs):
    s = np.abs(np.fft.rfft(x * np.hanning(len(x)))) ** 2
    f = np.fft.rfftfreq(len(x), 1 / fs)
    return float(np.sum(f * s) / (np.sum(s) + 1e-20))


def spec_img(x, fs, height, width, fmax=8000, nfft=2048):
    hop = max(1, (len(x) - nfft) // width)
    w = np.hanning(nfft)
    f = np.fft.rfftfreq(nfft, 1 / fs)
    nb = np.searchsorted(f, fmax)
    cols = []
    for i in range(width):
        a = i * hop
        s = np.abs(np.fft.rfft(x[a:a + nfft] * w))[:nb]
        cols.append(20 * np.log10(s + 1e-9))
    S = np.array(cols).T[::-1]
    # resample rows to height
    idx = np.linspace(0, S.shape[0] - 1, height).astype(int)
    S = S[idx]
    S = np.clip((S - (S.max() - 80)) / 80, 0, 1)
    return S


def colormap(v):
    # dark blue -> magenta -> yellow
    r = np.clip(1.6 * v, 0, 1)
    g = np.clip(2.0 * v - 0.9, 0, 1)
    b = np.clip(0.5 + 1.5 * v - 2.2 * v * v, 0, 1)
    return (np.stack([r, g, b], -1) * 255).astype(np.uint8)


def write_png(path, rgb):
    h, w, _ = rgb.shape
    raw = b''.join(b'\x00' + rgb[y].tobytes() for y in range(h))
    def chunk(t, d):
        c = struct.pack('>I', len(d)) + t + d
        return c + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')
    open(path, 'wb').write(png)


def write_wav(path, x, fs, gain):
    y = np.clip(np.round(x * gain), -32768, 32767).astype('<i2')
    with wave.open(path, 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(int(round(fs)))
        w.writeframes(y.tobytes())


def main():
    rtl_txt, mame_f32, tag = sys.argv[1:4]
    r, m, rcv, mcv = load(rtl_txt, mame_f32)
    write_wav(tag + '_rtl.wav', r, FS_RTL, 16384)

    print('| segment | metric | MAME port | RTL |')
    print('|---|---|---|---|')
    for name, t0, t1 in SEGMENTS:
        xr, xm = seg(r, FS_RTL, t0, t1), seg(m, FS_MAME, t0, t1)
        if len(xr) < 4096 or len(xm) < 4096:
            continue
        dm, pm = decay_ms(xm, FS_MAME)
        dr, pr = decay_ms(xr, FS_RTL)
        print('| %s | peak level (dBV, 10 ms RMS) | %.1f | %.1f |' % (name, pm, pr))
        if name.startswith(('FIRE', 'HIT')):
            print('| | time to -20 dB (ms) | %.0f | %.0f |' % (dm, dr))
            tm = peak_freq_track(xm, FS_MAME, nfft=2048, hop=512, fmin=100)
            tr = peak_freq_track(xr, FS_RTL, nfft=2048, hop=512, fmin=100)
            if name.startswith('FIRE'):
                def sweep(t):
                    loud = t[t[:, 2] > t[:, 2].max() - 20]
                    return '%.0f -> %.0f' % (loud[0, 1], loud[-1, 1]) if len(loud) else '-'
                print('| | dominant freq, start -> end (Hz) | %s | %s |' % (sweep(tm), sweep(tr)))
            else:
                n = int(0.3 * FS_MAME); nr = int(0.3 * FS_RTL)
                print('| | spectral centroid, first 300 ms (Hz) | %.0f | %.0f |'
                      % (centroid(xm[:n], FS_MAME), centroid(xr[:nr], FS_RTL)))
        elif name.startswith('FS'):
            tm = peak_freq_track(xm[int(0.3 * FS_MAME):], FS_MAME, fmin=80, fmax=1500)
            tr = peak_freq_track(xr[int(0.3 * FS_RTL):], FS_RTL, fmin=80, fmax=1500)
            print('| | strongest partial, min..max (Hz) | %.0f..%.0f | %.0f..%.0f |'
                  % (tm[:, 1].min(), tm[:, 1].max(), tr[:, 1].min(), tr[:, 1].max()))
            cm, cr = seg(mcv, FS_MAME, t0 + 300, t1), seg(rcv, FS_RTL, t0 + 300, t1)
            print('| | VCO control voltage, min..max (V) | %.2f..%.2f | %.2f..%.2f |'
                  % (cm.min(), cm.max(), cr.min(), cr.max()))
            print('| | LFO period, from the CV sawtooth (s) | %.3f | %.3f |'
                  % (cv_period(cm, FS_MAME), cv_period(cr, FS_RTL)))
        else:
            # 6T QD = counter clock / (256 - pitch) / 16; MAME 1.536 MHz, core 1.5 MHz
            for k, ((a, b), p) in enumerate(zip([(0, 300), (300, 600), (600, 900)], [0xe0, 0xc0, 0x80])):
                ym, yr = seg(xm, FS_MAME, a + 20, b - 20), seg(xr, FS_RTL, a + 20, b - 20)
                fq = 1.536e6 / (256 - p) / 16
                fm = peak_freq_track(ym, FS_MAME, nfft=8192, hop=4096, fmin=0.8 * fq, fmax=1.2 * fq)
                fr = peak_freq_track(yr, FS_RTL, nfft=8192, hop=4096, fmin=0.8 * fq, fmax=1.2 * fq)
                print('| | pitch %02X, QD fundamental (Hz) | %.1f | %.1f |'
                      % (p, np.median(fm[:, 1]), np.median(fr[:, 1])))

    # spectrogram: MAME on top, RTL below, 8 kHz tall
    W, H = 1400, 220
    sm = spec_img(m, FS_MAME, H, W)
    sr = spec_img(r, FS_RTL, H, W)
    img = np.concatenate([colormap(sm), np.full((6, W, 3), 255, np.uint8), colormap(sr)], 0)
    write_png(tag + '_spec.png', img)


if __name__ == '__main__':
    main()
