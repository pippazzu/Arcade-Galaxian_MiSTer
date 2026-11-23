# Core vs. schematics

Sources compared:

* Galaxian: Midway manual, logic board A082-91352-A/B000, schematic pages 19–22
  (PDF pages 24–27).
* Moon Cresta: Gremlin "Moon Cresta schematic electronics modified" 800-3121, main board
  sheets 1–3, and PROM sub-boards A and B.
* The RTL in this repository (branch `discrete-sound`).

Most of the core is a part-by-part transcription of the Galaxian schematic: the signal names
follow the IC positions (`W_8E1_Q`, `W_45N_Q`, `W_6J_Q`, `reg_2HJ` for 2H/2J, and so on). The
list below is what differs. Sound differences inside the new circuit model are in
[discrete-sound.md](discrete-sound.md#where-this-differs-from-the-schematic).

## Clocks and timing

| Item | Schematic | Core | Effect |
|---|---|---|---|
| Master clock | 18.432 MHz crystal, ÷3 → 6.144 MHz pixel clock | 6.000 MHz from the PLL (12 MHz system clock) | everything is 2.4 % slow: 59.2 Hz instead of 60.6 Hz refresh, CPU 3.000 instead of 3.072 MHz, PITCH 1.500 instead of 1.536 MHz |
| H counter | 7474 (6E) + 74161 ×2 (5C/3A/4A), 384 counts | same count (0–255, then 384–511) | matches |
| V counter | 7474 (6C) + 74161 ×2 (5A/6A), 264 lines | same count (0–255, then 504–511); VSYNC = V8 | matches |
| VBLANK | 6F 7474 set and cleared from the 16V…128V decode | flip-flop set at line 240, cleared at line 16 | same lines |
| HBLANK, sync, CMPBLK | 3D/3C/4C/4D logic | `MC_HV_COUNT`, `MC_LD_PLS`, `MC_COL_PAL` | equivalent; the core's video timing logic runs on 6 MHz and 12 MHz edges instead of the TTL's propagation delays |

## CPU, memory and I/O

| Item | Schematic | Core | Effect |
|---|---|---|---|
| CPU | Z80A (7B), 3.072 MHz | T80 soft core, 3.000 MHz clock enable | 2.4 % slow (see above) |
| Work RAM | Galaxian: 2× 2114 (7P/7N) = 1 KB, mirrored; Moon Cresta: 2 KB | 2 KB for every game | for Galaxian the 4400–47FF mirror of 4000–43FF is missing (separate memory instead). Only code that relies on the mirror would notice |
| Address decode | 8E 74139, 8P/8N/8M 74138, 7400/7408 glue | the same decoders as VHDL models, plus per-game memory maps (`mod_*`) | matches for Galaxian. Other games use alternative maps |
| VRAM wait states | 6S: two 7474s clocked by 1H, enabled outside blanking, hold WAIT while the CPU accesses VRAM | one flip-flop on the 6 MHz clock: `WAIT = HBLANK or not VRAM-select`, released in VBLANK | waits are similar in intent but not cycle-exact; CPU timing during VRAM access can differ by a cycle or so |
| NMI | 9N Q1 (NMI ON) enables 6F 7474; set from the V counter at the start of VBLANK | set on the falling edge of VBLANK, cleared while NMI ON is low | same edge in practice |
| Watchdog | 6T 74393 counts frames and resets the CPU unless WDR (7800 read) clears it; pads to disable it | **not implemented**: WDR is decoded but unused | a crashed or stuck game never resets itself. Harmless in normal play |
| Reset | RESET switch, C31 + 6E/6N | MiSTer reset (OSD, button, ROM load) | |
| Inputs / DIP | 74368 buffers 9C/9D/9E/9F, 6-way DIP SW2 | `MC_INPORT`, DIPs from the MRA, per-game input maps | King & Balloon: a random bit is injected on SW1 bit 5 and the speech DIP is forced (game-specific hacks) |
| 9M outputs | coin counter, coin lockout, start lamps (ULN2075) | not connected | no lamps or counters |
| CPU data bus | 74LS245 / 8216 buffers, open bus floats | OR of all read sources, 0 when nothing is selected | reads from unmapped addresses return 0 instead of floating values |

## Video

| Item | Schematic | Core | Effect |
|---|---|---|---|
| VRAM | 2× 2114 (3H/3F) with 74157 address muxes | dual-port block RAM; the CPU and the video read in parallel | no contention artefacts. The wait logic above still slows the CPU |
| Object RAM | 2× 2101 (4F/5F), 256 × 8 | dual-port block RAM | same |
| Position adder, tile/sprite fetch | 74283 (4N/5N), 74273 (2M/4L), 74157 (6J/5E/4E/2E/2F/3E/3J/3K) | transcribed gate by gate (`mc_video.vhd`) | matches; a few latches use the 12 MHz clock edges instead of combinational strobes |
| Graphics ROMs | 2716 at 1H/1K (Galaxian); Moon Cresta adds sub-board B with bank logic from 9M | dual-port RAM loaded from the MRA; per-game bank logic | Moon Cresta banking follows MAME's `gfxbank` |
| Shift registers | 74194 ×4 (2H/2J/2K/2L) | VHDL 74194 models on the 6 MHz clock | matches |
| Line buffer | 27LS00 ×4 (1N/1P/1R/…) (Galaxian), 93425 (Moon Cresta) | block RAM, written on 6 MHz and read on 12 MHz edges | same function |
| Missiles / shells | 74161 ×4 (5R/4R/5S/4S) + 7474 (5P) | transcribed (`mc_missile.vhd`) | matches. The colour is fixed: missile yellow, shell white |
| Stars | 74164 ×2 (A1/B1) LFSR, 7474 (2D), 74366 output buffers | transcribed (`mc_stars.vhd`); forced off for King & Balloon | matches for Galaxian |
| Colour PROM | 82S123 (6L), 32 × 8 | block RAM loaded from the MRA | same |
| Video output | **analog**: PROM bits through 1k/470/220 Ω (R74–R81), stars through 100/150 Ω (R68–R73), missile/shell through 100 Ω (R58–R60), all summed into 470 Ω loads (R61–R63) | **digital OR** of 3-bit codes: PROM bits used directly as 3 bits per channel (blue 2 bits), stars and missiles ORed in as fixed codes | brightness levels are close to linear rather than set by the resistor network. Stars and shells over a coloured background OR together instead of adding. MAME computes these levels from the resistor values |
| Sync | composite through 7408 / 74LS368 to the monitor | separate H/V sync and blanking to the MiSTer video pipeline | n/a |

## Sound (before this branch)

The original core's sound, now removed: the PITCH counter was exact,
but its DAC was fixed constants with no VOL1/VOL2 resistor network. FIRE and HIT were 11 kHz WAV
samples started on a rising edge, so they ignored how long the latch is held and how they
interact with the shared noise. FS1–FS3 were sine waves swept from a look-up table, there was
no noise source, and the mix was a plain sum with no filtering. The new circuit model is
described in [discrete-sound.md](discrete-sound.md).

## Moon Cresta board vs. Galaxian board

The Moon Cresta sheets use the same sound circuit as Galaxian with different values. MAME
models only the mixer difference (`mooncrst_mixer_desc`). The circuit model uses the
schematic's values (except C21, see below) when Moon Cresta mixing is selected (Moon Cresta, Moon Quasar, King &
Balloon):

| Part | Galaxian | Moon Cresta (800-3121) | MAME | Core (circuit model) |
|---|---|---|---|---|
| C21 (HIT envelope) | 2.2 µF | printed **22** / 16 V | 2.2 µF | 2.2 µF. A Sega/Gremlin board recording decays at 11.4 dB/s, matching 2.2 µF (10.6 dB/s), not 22 µF (0.5 dB/s): the sheet has lost a decimal point |
| R89 / R90 (series into D1 / D2) | 1k | **none** (diode straight from the 74LS259) | none (instant charge) | 100 Ω, standing in for the 74LS259 output resistance |
| C20 (FS bus filter) | 0.1 µF | **0.01 µF** | 0.1 µF | 0.01 µF: a brighter background (with R34 = 15k the corner is ~5.8 kHz instead of ~580 Hz) |
| Mixing | AUDIO bus → R34 5.1k → final node with R40/R43/R91 | one node: R34 15k from the FS bus, PITCH resistors, R40, R43/C26 | single node, R34 = 15k | same as the schematic |
| Output load | R91 10k pot, C46 0.1 µF into the LM377 | C39 0.1 µF into R42 22k + 1k "VOL. CONT." to the amplifier | no load; C46 high-pass | C39 into 23k as a load on the node; output = signal across the 23k (~69 Hz high-pass) |
| Power amp | LM377 | MB3712 | not modelled | not modelled |
| FIRE latch name | FIRE | MSHOOT (same 9L Q5) | | |

Other Moon Cresta board differences visible on the sheets: 93425 line buffers, 2 KB of work
RAM, the PROM sub-boards (eight 2708s on sub-board A, 2716 graphics plus 7400/7410 bank logic
driven by 9M on sub-board B), and an MB3712 amplifier. None of these change behaviour in the
core beyond what is listed above.

## MiSTer-only additions

Not on any schematic: the per-game memory maps, decryption and input maps (`mod_*`), Devil
Fish using INT instead of NMI, hiscore save, pause (OSD or button, with dimming), the
Flip Vertical option (it inverts the game's flip latches), rotation, aspect-ratio and
scandoubler options, ROM, PROM and DIP loading from MRA files.
