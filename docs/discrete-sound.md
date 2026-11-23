# Galaxian sound: circuit model

This branch replaces the WAV samples (FIRE, HIT) and the sine-table VCOs (FS1–FS3) with
fixed-point models of the actual sound circuit. The models come from the Galaxian schematic
(sound section, manual page 22) and MAME's `galaxian_a.cpp`. The PITCH counter
(`MC_SOUND_A`) is unchanged; only its 6T outputs are now fed to the new mixer.

The old sound path (`mc_sound_b.vhd`, `mc_sound_vco.vhd`, `sine_package.vhd` and the WAV ROMs
`ROM/FIR.vhd`, `ROM/HIT.vhd`) is removed. The King & Balloon speech synthesiser is kept and
mixed with the model's output.

## Files

| File | What it is |
|---|---|
| `rtl/sound/snd_kcoef.vh` | The number format (1 V = 65536) and compile-time helpers that turn R (ohms) and C (pF) into integer constants: k = dt/RC, conductances in nS, Millman divider ratios |
| `rtl/sound/snd_kmul.v` | Multiplies a voltage difference by k (one multiplier) |
| `rtl/sound/snd_rc.v` | First-order RC section (low-pass; high-pass = x − y) |
| `rtl/sound/snd_diode_rc.v` | Cap charged through R + diode, discharged through R while a 4066 is on, held otherwise |
| `rtl/sound/snd_555_astable.v` | NE555 astable, threshold = CV, trigger = CV/2, RESET pin as enable |
| `rtl/sound/snd_555_cc.v` | 555 sawtooth charged by a constant-current source (MAME `DISCRETE_555_CC`) |
| `rtl/sound/snd_mfb_bandpass.v` | 2-pole multiple-feedback op-amp band-pass with a switchable input resistor |
| `rtl/sound/snd_lfsr_noise.v` | 17-bit 74164/7474/7486 LFSR with its sample-and-hold flip-flop |
| `rtl/sound/galaxian_sound.v` | The Galaxian / Moon Cresta board, built from the modules above |
| `sim/sound/` | Icarus Verilog testbench, a Python port of MAME's discrete graph, the comparison script |

The building blocks know nothing about Galaxian. Every one takes its component values as
parameters, so they can be reused for related boards (Sigma's *Spiders* has the same noise
source, 555 VCOs, fire and explosion circuits).

## How it is modelled

* All analog state is updated at 750 kHz (12 MHz / 16) in signed fixed point, 1 V = 65536,
  with 24 extra fraction bits in each integrator. Each RC section is
  `v += (target − v) · dt/RC`, which at this rate is within 0.6 % of the exact exponential
  for the fastest time constant used (R45·C27 = 220 µs).
* **Noise**: the LFSR shifts at the 6 MHz pixel rate while 256H and VSYNC allow it, like the
  star generator it shares on the real board, and is latched on the rising edge of 2V
  (3.96 kHz). Unlike the board, it is not cleared by STARS ON. King & Balloon keeps its stars
  forced off, and the noise would stop there otherwise.
* **Background**: the R15–R18 DAC with R19/R20 bias drives the 9R constant-current 555
  (0.18 s period at DAC 0, 1.25 s at DAC F). The LM324 level shifter
  (×1.4255 − 1.064 V, clipped to 0…3.5 V) drives the CV of the three 555s at 8R/8S/8T,
  which start and stop with their RESET pins (FS1–FS3). Their square outputs sum through
  R24/R27/R30 onto C20.
* **FIRE**: the 7S 555 (R44, R45, C27) has its CV pin pulled by NOISE through R46, by the
  C28 envelope through R48, and by the 555's own 5k/10k divider. FIRE charges C25 through
  R90/D2 in about 1 ms. The 555 output switches C25 onto R41 and the LM324 follower through
  a 4066, so C25 only discharges while the 555 is high.
* **HIT**: HIT charges C21 through R89/D1. NOISE switches C21 into the
  R35/R36/R37/C22/C23 band-pass through a 4066. While the switch is open, R35 carries no
  current. C21 discharges only while the switch is closed.
* **Mixer** (Galaxian): the three-node resistor network (FS bus B with C20, AUDIO bus A with
  the PITCH resistors and VOL1/VOL2, final node F with R40, R43/C26 and the R91 load) is
  solved exactly every step. C20 and C26 are the only states. The coefficients are worked
  out at elaboration time from the resistor values for each VOL1/VOL2 combination.
  **Moon Cresta** (also used for Moon Quasar and King & Balloon, as in MAME) follows the
  Gremlin 800-3121 sheet: one summing node with R34 = 15k, C20 = 0.01 µF, no
  series resistors into D1/D2 (100 Ω stands in for the 74LS259 output), and C39 into R42 +
  the 1k volume control as the node's load and output (about a 69 Hz high-pass).
* **Output**: C46 into the LM377 input (R92 100k, a 16 Hz high-pass), then two poles at
  10 kHz as an anti-alias filter for the 48 kHz audio path. 1 V at the final node gives
  16384 counts. The output is muted for about 87 ms after reset while C46 settles.

## Reading the code

Start with `rtl/sound/galaxian_sound.v`. Its header maps every sound (NOISE, LFO, FS1–3, FIRE,
HIT, mixer) to the schematic parts and to the module that models it. Then comes the parts
list, one line per component with its schematic name (`R34 = 5100`, `C21 = 2200000` pF), so
each value can be checked against the sheet. The sections after that follow the signal path
in the same order as the header.

Three conventions run through every file. `snd_kcoef.vh` explains them in more detail:

* **Voltages are integers, 1 V = 65536.** A signal named `v_...` is a voltage in this
  format. Fractions (gains, divider ratios) use the same scale, 65536 = 1.0, and
  `snd_scale(v, f)` multiplies a voltage by one.
* **Each capacitor is one integrator**, updated once per model step (`ce`, 750 kHz):
  `v += (target − v) · dt/RC`. `snd_kmul` does that multiply. The integrators keep 24 extra
  fraction bits (`E`) so that slow RC sections still move.
* **Constants are computed when the design is compiled**, from the component values, by the
  functions in `snd_kcoef.vh` (Millman sums with conductances in nS). None of these
  functions make hardware. To change a part, edit its line in the parts list.

The mixer is the only part that needs some algebra. The comment above it writes out the
node equations it solves.

## Where this differs from MAME on purpose

| Item | MAME `galaxian_a.cpp` | This model | Why |
|---|---|---|---|
| Noise latch clock | 7920 Hz (`60*264/2`) | 3.96 kHz, the 2V line | 2V has a 4-line period. This halves the noise bandwidth and puts the S/H null at 3.96 kHz |
| LFSR clock | `RNG_RATE/100` (122.9 kHz), to save CPU | 6 MHz pixel clock, gated by 256H / VSYNC | real rate; the LFSR sequence then repeats about 30 times per second, as on the board |
| 4066 open (HIT) | input driven to 0 V | R35 carries no current | how a 4066 behaves; also shifts the band-pass slightly while open |
| C21 / C25 charging | instantaneous | through R89 / R90 (1k), about 1–2 ms | circuit values |
| FIRE CV | Millman of NOISE/R46 and an RC-filtered envelope/R48 | also includes the 555's internal divider; C28 loaded by the CV network; C29 | the CV pin is not an ideal input, which keeps CV above ~1.2 V |
| 555 output high | 4.5 V (bg), 1.0 V (fire) | 3.6 V | NE555 at 5 V into 10k |
| LM324 output | clamped to 5 V (CV buffer) | clamped to 3.5 V | an LM324 on a 5 V rail cannot go higher (MAME already uses 3.5 V in the band-pass) |
| Mixer | two Millman stages, R34 counted twice, C26 high-pass through R43‖R91 | three-node network solved exactly | MAME's FIRE high-pass sits at 8.8 kHz, which is why FIRE is quieter in MAME |
| R40 | 2.2k × 0.6 ("volume adjust") | 2.2k | schematic value; see the HIT level below |
| 555 RESET | cap jumps to 0 | cap bleeds to 0 through R2 | circuit |
| PITCH clock | 1.536 MHz | 1.5 MHz (unchanged core clocking, 2.4 % flat) | the whole core runs at 6.000 instead of 6.144 MHz |

## Where this differs from the schematic

Roughly from most to least audible.

**Deliberate**

* **Noise LFSR not cleared by STARS ON.** On the board the 74164s (A1/B1) are the star-field
  generator, and STARS ON clears them, so the noise freezes while the stars are off. The model
  has its own copy of the LFSR that is never cleared, because King & Balloon (stars forced off
  in this core) would otherwise lose its FIRE/HIT noise.
* **Clock 2.4 % low.** The core runs at 6.000 MHz instead of 18.432 MHz / 3 = 6.144 MHz, so the
  PITCH counter (1.5 vs 1.536 MHz) and the noise shift clock are 2.4 % slow. This predates the
  sound model.
* **Output stage.** R91 (volume pot) is modelled at full volume, and C46 into a 100k input (R92).
  The LM377 power amp (R93–R95, C47–C51) is reduced to a fixed gain. Two 10 kHz poles that are
  not on the board act as an anti-alias filter for the 48 kHz audio path, and the output is
  muted for ~87 ms after reset.

**Approximations inside the models**

* Op-amps are ideal, only clipped to 0…3.5 V: no slew rate, offset or crossover distortion.
  While the band-pass output is clipped, its internal states keep integrating as if it were not.
* Diodes are a fixed 0.7 V drop. The 4066 switches have no on-resistance (~270 Ω real) and no
  leakage. 555 outputs are 3.6 V / 0 V, and their thresholds are exactly CV and CV/2. TTL
  outputs are 4.0 V / 0 V.
* C21 discharges through R35+R36 to 0 V, rather than into the actual band-pass input node.
  C29 (FIRE CV) and C28 (FIRE envelope) are solved as separate RC sections, so their slight
  interaction is lost. The FS bus (C20) uses the AUDIO node voltage from the previous step
  (1.3 µs earlier).
* 555 switching is quantised to 750 kHz steps, so each period can be up to 1.3 µs off: under 0.1 %
  for the background VCOs and under 0.7 % for the FIRE 555.
* The LFO current source (Q1/Q2) is ideal: constant current until it saturates at Vin + 0.7 V,
  then an instant discharge.
* VOL1/VOL2 connect or disconnect R49/R52 (as MAME does). The real 74LS259 drive of these
  resistors, on the previous schematic page, was not traced.

**Values taken from MAME rather than read off the scan**

* PITCH resistors R49–R52 and the VOL wiring (previous page, not read), and the DAC bias of
  4.4 V through R20.
* On page 22, the legible values (R15–R48, the capacitors) matched MAME. A few are hard to
  read on the copy used (e.g. C25 1 µF, C28 47 µF).
* Moon Cresta / Moon Quasar / King & Balloon use the Gremlin Moon Cresta sheet (800-3121).
  Moon Quasar and King & Balloon boards were not checked; they get the Moon Cresta values.

**Not modelled**

* Supply ripple and sag, temperature, component tolerances, trimmers, speaker and cabinet.

## Comparison with MAME

There is no MAME build or Galaxian ROM set on the build machine, so the reference is
`sim/sound/mame_ref.py`: a line-by-line Python port of the MAME discrete nodes that
`galaxian_discrete` / `mooncrst_discrete` use (`dsd_555_astbl`, `dsd_555_cc`, `dst_rcdisc5`,
`dst_op_amp_filt` band-pass 1M, `dst_mixer`, `dss_lfsr_noise`, `dss_note`), run at MAME's
48 kHz. The RTL side is the actual Verilog, simulated with Icarus Verilog at 6 MHz
(`sim/sound/tb_galaxian_sound.v`), so the noise LFSR runs at its real rate. Both read
the same event script (`sim/sound/script.txt`):

| time | event |
|---|---|
| 0.3 s | FIRE on for 200 ms |
| 1.5 s | FIRE on for 30 ms |
| 2.5 s | HIT on for 100 ms |
| 5.0 s | FS1–FS3 on, LFO DAC = 0 (fast) |
| 7.0 s | LFO DAC = F (slow) |
| 9.2 s | VOL1 = VOL2 = 1, PITCH E0, C0, 80 (300 ms each), then VOL1/VOL2 off |

Levels are in dBV at the final mixing node (MAME's output node, before its 32767/V scaling;
the RTL's output divided by 16384).

**Galaxian mixing**

| segment | metric | MAME port | RTL |
|---|---|---|---|
| FIRE 200 ms | peak level (dBV, 10 ms RMS) | -17.2 | -9.1 |
| | time to -20 dB (ms) | 480 | 460 |
| | dominant freq, start -> end (Hz) | 2789 -> 3364 | 3066 -> 2517 |
| FIRE 30 ms | peak level (dBV, 10 ms RMS) | -18.3 | -9.6 |
| | time to -20 dB (ms) | 370 | 400 |
| | dominant freq, start -> end (Hz) | 3107 -> 2575 | 2873 -> 2498 |
| HIT 100 ms | peak level (dBV, 10 ms RMS) | -10.1 | -7.1 |
| | time to -20 dB (ms) | 1080 | 1110 |
| | spectral centroid, first 300 ms (Hz) | 257 | 239 |
| FS1-3, LFO DAC 0 | peak level (dBV, 10 ms RMS) | -16.3 | -17.4 |
| | strongest partial, min..max (Hz) | 127..236 | 120..461 |
| | VCO control voltage, min..max (V) | 1.31..3.69 | 1.31..3.50 |
| | LFO period, from the CV sawtooth (s) | 0.177 | 0.177 |
| FS1-3, LFO DAC F | peak level (dBV, 10 ms RMS) | -17.5 | -19.4 |
| | strongest partial, min..max (Hz) | 125..471 | 131..476 |
| | VCO control voltage, min..max (V) | 1.31..3.69 | 1.31..3.50 |
| | LFO period, from the CV ramp slope (s) | 1.250 | 1.250 |
| PITCH E0/C0/80 | peak level (dBV, 10 ms RMS) | -19.0 | -17.3 |
| | pitch E0, QD fundamental (Hz) | 3000.0 | 2929.7 |
| | pitch C0, QD fundamental (Hz) | 1500.0 | 1464.8 |
| | pitch 80, QD fundamental (Hz) | 750.0 | 732.4 |

**Moon Cresta board** (`mooncrst=1`). The RTL uses the 800-3121 schematic values (C20 0.01 µF, no series resistors, C39/23k load; C21 2.2 µF as measured on a board); MAME uses its single-node mixer with Galaxian's values:

| segment | metric | MAME port | RTL |
|---|---|---|---|
| FIRE 200 ms | peak level (dBV, 10 ms RMS) | -14.4 | -8.7 |
| | time to -20 dB (ms) | 480 | 460 |
| | dominant freq, start -> end (Hz) | 2789 -> 3045 | 3066 -> 2517 |
| FIRE 30 ms | peak level (dBV, 10 ms RMS) | -15.4 | -9.2 |
| | time to -20 dB (ms) | 370 | 400 |
| | dominant freq, start -> end (Hz) | 3107 -> 2575 | 2873 -> 2498 |
| HIT 100 ms | peak level (dBV, 10 ms RMS) | -9.1 | -7.2 |
| | time to -20 dB (ms) | 1080 | 1110 |
| | spectral centroid, first 300 ms (Hz) | 257 | 251 |
| FS1-3, LFO DAC 0 | peak level (dBV, 10 ms RMS) | -21.9 | -18.8 |
| | strongest partial, min..max (Hz) | 127..235 | 144..462 |
| | VCO control voltage, min..max (V) | 1.31..3.69 | 1.31..3.50 |
| | LFO period, from the CV sawtooth (s) | 0.177 | 0.177 |
| FS1-3, LFO DAC F | peak level (dBV, 10 ms RMS) | -23.1 | -19.8 |
| | strongest partial, min..max (Hz) | 125..471 | 131..476 |
| | VCO control voltage, min..max (V) | 1.31..3.69 | 1.31..3.50 |
| | LFO period, from the CV ramp slope (s) | 1.250 | 1.250 |
| PITCH E0/C0/80 | peak level (dBV, 10 ms RMS) | -13.0 | -8.6 |
| | pitch E0, QD fundamental (Hz) | 3000.0 | 2929.7 |
| | pitch C0, QD fundamental (Hz) | 1500.0 | 1464.8 |
| | pitch 80, QD fundamental (Hz) | 750.0 | 732.4 |

"Strongest partial" is the loudest spectral line with three VCOs sounding together. It jumps
between VCOs and harmonics, so it is only a rough indicator. The CV and LFO rows are measured
directly on the control voltage.

Spectrograms (0–8 kHz, 80 dB range; MAME port on top, RTL below; segments as in the script):

Galaxian mixing: ![Galaxian](img/gal_spec.png)

Moon Cresta mixing: ![Moon Cresta](img/mc_spec.png)

The WAV renders (MAME port at 48 kHz, RTL at 46.875 kHz) are not in the repository: the commands under [Reproducing](#reproducing) write them.

### Reading the results

* **Timing matches.** FIRE and HIT decay times are within 4–8 % of MAME. The LFO period is
  identical (0.177 s at DAC 0, 1.250 s at DAC F), and so is the VCO control-voltage range,
  except at the top, where this model clips at the LM324's 3.5 V and MAME goes up to 3.69 V.
  This shortens the low end of each VCO sweep slightly.
* **The HIT band-pass agrees**: spectral centroid 239 Hz vs 257 Hz. The difference comes from
  the 2V sample rate (3.96 kHz here vs MAME's 7.92 kHz). That rate also shows in the
  spectrogram as the S/H null at 3.96 kHz in the RTL's HIT noise.
* **FIRE has the same shape**: the pitch rises while FIRE is held (C28 discharges, CV falls)
  and drops back after release, while C25 decays. In MAME the strongest component during the
  hold is the 7.92 kHz noise clock; here it is the 555 itself (about 3–3.9 kHz), because the
  555's internal divider keeps CV above ~1.2 V. FIRE is about 8 dB louder than in MAME, which
  routes C26 through R43‖R91 (an 8.8 kHz high-pass) instead of into the mixing node.
* **The PITCH frequencies are 2.4 % low**: the core's 1.5 MHz counter clock against the board's
  1.536 MHz. This is unchanged from the existing core.
* **Background level**: within 1–2 dB of MAME with Galaxian mixing.
* **Moon Cresta board**: with the schematic's C20 (0.01 µF) the background's square waves
  reach the mix with much less filtering. It comes out about 3 dB louder than in MAME (which
  keeps Galaxian's 0.1 µF) and brighter. The sheet's C21 "22/16" was first modelled as 22 µF,
  then reverted to 2.2 µF after the board recording below showed Galaxian-like decay.
* The output peaks at about ±16000 (Galaxian) and ±16200 (Moon Cresta) counts in this script,
  leaving about 5 dB of headroom with FIRE, HIT and the background overlapping.

## Comparison with a real board recording

Reference: "Galaxian – Credit ~ Game Start ~ Play Medley" from Namco's *Namco Arcade 80's*
CD (Scitron SCDC-00272), 61 s, 128 kb/s MP3. It contains the start melody, many FIRE events,
diving-alien PITCH sweeps, the background swarm, and an explosion at the end. The CD was
mastered: absolute level, EQ and possibly peak limiting are unknown (every FIRE peak lands at
−12…−13 dB, which looks like limiting). Frequencies, timing and harmonic patterns survive
mastering. Level ratios between voices are given with a few dB of uncertainty.

| What | Board (CD) | RTL model | MAME port | Verdict |
|---|---|---|---|---|
| PITCH frequencies | every melody note = 96000 / n Hz (375, 500, 631, 750, 999, 561, 596, 842, 1263, 1333, 1496 Hz; n = 256…64) | 93750 / n (1.5 MHz clock) | 96000 / n | the board's PITCH clock is 1.536 MHz. **The core is 2.4 % flat** (core clocking, not the sound model) |
| PITCH timbre (harmonics 1–12, dB re h1) | 0, −4, −10, **−40…−47**, −14, −14, −19, −9, −23, −20, −25, … | VOL1=0/VOL2=1: 0, −3, −10, **null**, −14, −13, −17, −7, −19, −17, −21, null | same weights | **matches** (R51 33k / R50 22k / R52 15k confirmed). The melody uses VOL2 only. The upper harmonics are 2–4 dB lower on the CD (EQ or amp roll-off) |
| Background VCOs | 8R 234 → 138 Hz, 8T 495 → 272 Hz, falling each LFO cycle | 239 → 130 Hz, 488 → 250 Hz | same as RTL (CV clipped differently) | **matches** within the measurement |
| LFO period during play | ~0.28 s | 0.177 s (DAC 0) … 1.25 s (DAC F) | same | consistent (an intermediate DAC value) |
| FIRE pitch track | rises 2.85 → 4.0 kHz in ~120 ms, falls to ~3.0 kHz | 3.07 → 3.91 kHz, falls to ~2.7 kHz (200 ms hold) | strongest line is the 7.92 kHz noise clock | **matches**; MAME's FIRE does not show the 555 tone as clearly |
| HIT spectrum (noise hump) | peak 152 Hz; bands 50…500 Hz: −12, −5, 0, 0, 0, −5, −8, −10, −13 | peak 160 Hz; −12, −4, 0, 0, −1, −4, −8, −10, −12 | peak 182 Hz | **matches** (RTL closer than MAME). Above 2 kHz the CD has more energy (overlapping sounds, mastering) |
| Background level re melody | −0.7 dB | −0.6 dB | +3.6 dB | **matches** |
| FIRE level re melody | +7.4 dB | +12.0 dB | +6.3 dB | RTL about 4–5 dB louder than the CD |
| HIT level re melody | +0.9 dB | +10.1 dB | +8.5 dB | RTL about 9 dB louder than the CD (MAME too, although its comment says HIT was "too low compared with recordings") |

The noise sample clock (2V = 4 kHz on the schematic, 1V-like 8 kHz in MAME) could not be
settled from this recording: the explosion overlaps background harmonics, and the tail is
below the noise floor.

**Conclusion:** frequencies, timbre and envelopes of all voices agree with the board. The
open items are the 2.4 % clock (core-wide), and the FIRE and HIT levels, which are louder
than on the CD by about 5 and 9 dB. That could be mastering (limiting, low-frequency EQ)
or a real difference in the circuit (band-pass gain, 4066 on-resistance, LM324 drive into
R40/R43).

## Comparison with a Moon Cresta board recording

Reference: "[基板テスト] MOON CRESTA PCB, SEGA/Gremlin licensed version" (YouTube
kA2TAuxfO60), 3 min 18 s of a Sega/Gremlin board, the same version as the 800-3121 schematic.
It is an unmastered direct recording (AAC 128 kb/s), so level ratios between voices can be
trusted.

| What | Board | RTL model (Moon Cresta mode) | Verdict |
|---|---|---|---|
| PITCH frequencies | melody notes = 96000 / n Hz exactly (n = 256, 128, 108, 86, 64) | 93750 / n | board clock 1.536 MHz again: **the core is 2.4 % flat** |
| PITCH timbre | VOL1 = VOL2 = 1: 0, +6, −10, −20, −11, −1, −14, −3, −13, −3 dB (h1…h10) | 0, +7, −10, null, −14, −3, −17, −7, −19, −7 | matches the VOL11 mix. On the board, the 4th harmonic is not fully nulled and the upper harmonics are 3–5 dB stronger |
| HIT decay after release | 11.4 dB/s | 2.2 µF: 10.6 dB/s (22 µF: 0.5 dB/s) | C21 is **2.2 µF**; the model uses that now |
| HIT level re melody | −0.1 dB | −1.4 dB | **matches** |
| FIRE | 555 tone near 3.2 kHz inside the noise burst | ~3–3.9 kHz | tone matches. Level not measurable: FIRE always overlaps the music |
| Background (FS1–3) | not used in this recording (the wavy tones are the PITCH generator) | | C20 = 0.01 µF stays unverified |

The HIT level agrees on this unmastered board, so the band-pass and R40 path is right. The
9 dB difference against the Galaxian CD is therefore more likely mastering (or Galaxian's
different network around R34/R91) than a fault in the HIT model.

## Reproducing

```
cd sim/sound
iverilog -g2005 -I ../../rtl/sound -o tb.vvp tb_galaxian_sound.v ../../rtl/sound/*.v
vvp -n tb.vvp +out=out_gal.txt                 # ~25 min for the 11 s script
vvp -n tb.vvp +mooncrst=1 +out=out_mc.txt
python mame_ref.py script.txt mame_gal.wav
python mame_ref.py script.txt mame_mc.wav --mooncrst
python compare.py out_gal.txt mame_gal.f32 gal
python compare.py out_mc.txt mame_mc.f32 mc
```

## Build and resources

Quartus 17.0 Lite (the project's version): fit and timing are clean, with worst setup slack
0.49 ns and worst hold slack 0.24 ns. Without the old sound path the design uses 16,122 ALMs, 131 RAM blocks and 76 of 112 DSP blocks. The sound model uses about 1,450 ALMs and 42
DSP blocks (each `snd_kmul` is one 27×27 multiplier).

## Not verified yet

* Only two recordings were available (see above): a mastered Galaxian CD track and a Moon
  Cresta board video. No Galaxian board has been measured directly.
* The HIT level relative to the other voices. MAME scales R40 by 0.6 because its HIT was
  "too low compared with recordings". This model uses the schematic value, and its HIT is
  already about 3 dB louder than MAME's.
* Absolute output level: the 16384 counts/V gain was chosen so that FIRE + HIT + background
  together stay below clipping. Compare it with other cores by ear.
* Not yet tested on a MiSTer.
