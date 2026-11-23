// ---------------------------------------------------------------------------
// galaxian_sound - circuit model of the Galaxian / Moon Cresta sound board.
//
// Source: Galaxian schematic, sound section (Midway manual, page 22), and the
// Gremlin Moon Cresta sheet 800-3121 for the Moon Cresta values.
//
// Instead of playing samples, this module simulates the analog circuit: every
// capacitor is a state variable that is updated 750,000 times a second from
// the resistors around it. All constants are computed from the parts list
// below when the design is compiled, so changing a component value is a
// one-line edit. See snd_kcoef.vh for the number format (1 V = 65536).
//
// Everything except the PITCH counter (MC_SOUND_A, unchanged) is here:
//
//   Circuit                                   Schematic parts        Module
//   ---------------------------------------   --------------------   ---------------
//   NOISE  shift-register noise, sampled on   74164 A1/B1, 7474 2D,  snd_lfsr_noise
//          the 2V line (3.96 kHz)             7486 3B
//   LFO    slow sawtooth for the background   9R 555, Q1/Q2,         snd_555_cc
//          "swarm" sound; its speed is set    R15-R21, C15
//          by the 4-bit DAC on 9M Q4-Q7
//   CV     level shifter, LFO -> 555 CV pins  7T LM324, R31-R33
//   FS1-3  three background tone oscillators  8R/8S/8T 555,          snd_555_astable
//          (one per FS latch bit)             R22-R30, C17-C19
//   FIRE   555 tone whose pitch wobbles with  7S 555, R44-R48,       snd_555_astable,
//          NOISE, with a decaying envelope    C25-C29, D2, R90,      snd_rc,
//          gated by the 555 (4066)            R41, 4066, LM324       snd_diode_rc
//   HIT    NOISE-gated envelope into a        D1, R89, C21, 4066 7R, snd_diode_rc,
//          band-pass filter (explosion)       R35-R39, C22, C23, 7T  snd_mfb_bandpass
//   MIXER  resistor network that sums all     R24/R27/R30, R34, C20, (below)
//          sources, plus the output coupling  R40, R43, C26, R49-R52,
//                                             R91, C46, R92
//
// mooncrst = 1 selects the Moon Cresta board (Moon Cresta, Moon Quasar,
// King & Balloon). Differences: no 1k resistors in front of D1/D2, C20 is
// 0.01 uF, R34 is 15k and the AUDIO and final nodes are one node, and the
// output load is C39 into R42 (22k) + the 1k volume control.
//
// Parts whose value differs between the two boards exist twice below (one
// instance per board) and mooncrst picks which one is heard.
// ---------------------------------------------------------------------------
module galaxian_sound #(
	parameter integer CLK_HZ   = 12000000,
	parameter integer CE_DIV   = 16,        // model rate = CLK_HZ / CE_DIV
	parameter integer OUT_GAIN = 16384      // output counts per volt at the final node
) (
	input             clk,
	input             rst,

	input             noise_shift,   // 1-clk pulse per noise shift (pixel clock, gated by 256H / VSYNC)
	input             v2,            // 2V line of the vertical counter (rising edge is detected here)

	input       [2:0] fs,            // FS1..FS3   (9L Q0-Q2)
	input             hit,           // HIT        (9L Q3)
	input             fire,          // FIRE       (9L Q5)
	input             vol1,          // VOL1       (9L Q6)
	input             vol2,          // VOL2       (9L Q7)
	input       [3:0] lfo_dac,       // LFO speed  (9M Q4-Q7, into R18 1M, R17 470k, R16 220k, R15 100k)
	input       [3:0] pitch_q,       // PITCH tone (6T 74LS393 QA-QD)
	input             mooncrst,      // 1 = Moon Cresta board values

	output reg signed [15:0] snd_out = 16'sd0
);
`include "snd_kcoef.vh"

localparam integer FS = CLK_HZ / CE_DIV;   // model updates per second
localparam integer W  = 24;                // width of a voltage signal
localparam integer E  = 24;                // extra fraction bits inside the integrators

// =========================================================== parts list
// Resistors in ohms
localparam integer R15 = 100000, R16 = 220000, R17 = 470000, R18 = 1000000;  // LFO DAC
localparam integer R19 = 330000, R20 = 15000,  R21 = 100000;                 // LFO bias, current source
localparam integer R22 = 100000, R23 = 470000;                               // 8R (FS1)
localparam integer R25 = 100000, R26 = 330000;                               // 8S (FS2)
localparam integer R28 = 100000, R29 = 220000;                               // 8T (FS3)
localparam integer R24 = 10000,  R27 = 10000,  R30 = 10000;                  // FS outputs into the FS bus
localparam integer R31 = 47000,  R32 = 47000,  R33 = 10000;                  // CV level shifter
localparam integer R34 = 5100;                                               // FS bus -> AUDIO -> final node
localparam integer R35 = 150000, R36 = 22000,  R37 = 470000;                 // HIT band-pass
localparam integer R38 = 33000,  R39 = 22000;                                // HIT band-pass bias (2 V)
localparam integer R40 = 2200;                                               // HIT into the final node
localparam integer R41 = 100000;                                             // FIRE envelope discharge
localparam integer R43 = 2200;                                               // FIRE into the final node
localparam integer R44 = 10000,  R45 = 22000;                                // 7S (FIRE 555)
localparam integer R46 = 10000,  R47 = 2200,   R48 = 2200;                   // FIRE CV network
localparam integer R49 = 10000,  R50 = 22000,  R51 = 33000, R52 = 15000;     // PITCH into AUDIO
localparam integer R89 = 1000,   R90 = 1000;                                 // in front of D1 / D2
localparam integer R91 = 10000;                                              // volume pot (full volume)
localparam integer R92 = 100000;                                             // LM377 input
localparam integer R555_CV = 3333;     // inside every 555: the 5k/10k divider at CV, as one resistor

// Capacitors in picofarads (1 uF = 1,000,000 pF)
localparam integer C15 = 1000000;                          // LFO, 1 uF
localparam integer C17 = 10000,  C18 = 10000, C19 = 10000; // 8R/8S/8T, 0.01 uF
localparam integer C20 = 100000;                           // FS bus filter, 0.1 uF
localparam integer C21 = 2200000;                          // HIT envelope, 2.2 uF
localparam integer C22 = 10000,  C23 = 10000;              // HIT band-pass, 0.01 uF
localparam integer C25 = 1000000;                          // FIRE envelope, 1 uF
localparam integer C26 = 10000;                            // FIRE coupling, 0.01 uF
localparam integer C27 = 10000;                            // 7S timing, 0.01 uF
localparam integer C28 = 47000000;                         // FIRE CV envelope, 47 uF
localparam integer C29 = 10000;                            // 7S CV pin, 0.01 uF
localparam integer C46 = 100000;                           // output coupling, 0.1 uF

// Moon Cresta board (800-3121): values that differ from Galaxian
localparam integer MC_R34 = 15000;
localparam integer MC_C20 = 10000;          // 0.01 uF
// The sheet prints C21 as "22/16" (22 uF). A Sega/Gremlin board recording
// decays at 11.4 dB/s, which matches 2.2 uF (10.6 dB/s) and not 22 uF
// (0.5 dB/s), so the sheet has lost a decimal point. Same as Galaxian.
localparam integer MC_C21 = 2200000;        // 2.2 uF
localparam integer MC_R_DIODE = 100;        // no R89/R90: the 74LS259 output resistance instead
localparam integer MC_C39 = 100000;         // 0.1 uF output coupling
localparam integer MC_R_LOAD = 22000 + 1000; // R42 + volume control

// ============================================================ voltages
localparam integer V_CC     = 5 * SND_ONE_V;    // 5 V supply
localparam integer V_TTL    = 4 * SND_ONE_V;    // LS TTL output high
localparam integer V_555_HI = 235930;           // 3.6 V: NE555 output high into 10k
localparam integer V_DIODE  = 45875;            // 0.7 V diode drop
localparam integer V_OPAMP_MAX = 229376;        // 3.5 V: highest LM324 output on 5 V
localparam integer V_DAC_BIAS  = 288358;        // 4.4 V: LFO DAC bias source (5 V minus a diode)
localparam integer V_555_CV = 218453;           // 2/3 * 5 V: voltage of an unconnected 555 CV pin

// ========================================================= conductances
// G = 1/R in nanosiemens, used for Millman sums (see snd_kcoef.vh).
localparam [63:0] G15 = snd_g(R15), G16 = snd_g(R16), G17 = snd_g(R17), G18 = snd_g(R18);
localparam [63:0] G19 = snd_g(R19), G20 = snd_g(R20);
localparam [63:0] G24 = snd_g(R24), G27 = snd_g(R27), G30 = snd_g(R30);
localparam [63:0] G34 = snd_g(R34), G40 = snd_g(R40), G43 = snd_g(R43), G91 = snd_g(R91);
localparam [63:0] G46 = snd_g(R46), G47 = snd_g(R47), G48 = snd_g(R48);
localparam [63:0] G49 = snd_g(R49), G50 = snd_g(R50), G51 = snd_g(R51), G52 = snd_g(R52);
localparam [63:0] G555_CV = snd_g(R555_CV);
localparam [63:0] MC_G34 = snd_g(MC_R34), MC_G_LOAD = snd_g(MC_R_LOAD);

// ============================================================ timebase
// ce: one pulse every CE_DIV clocks; every analog model advances by one
// step (1/FS seconds) on it.
reg [7:0] ce_cnt = 0;
reg       ce = 1'b0;
always @(posedge clk) begin
	ce <= 1'b0;
	if (ce_cnt == CE_DIV - 1) begin
		ce_cnt <= 0;
		ce     <= 1'b1;
	end else
		ce_cnt <= ce_cnt + 1'd1;
end

// 2V rising edge (2V comes from another clock domain, so synchronise it)
reg [2:0] v2_sync = 0;
always @(posedge clk) v2_sync <= {v2_sync[1:0], v2};
wire v2_rise = v2_sync[1] & ~v2_sync[2];

// PITCH counter outputs come from a ripple counter: synchronise them too
reg [3:0] pitch_sync1 = 0, pq = 0;
always @(posedge clk) begin
	pitch_sync1 <= pitch_q;
	pq          <= pitch_sync1;
end

// =============================================================== NOISE
wire noise;
snd_lfsr_noise u_noise (
	.clk(clk), .rst(rst), .shift_ce(noise_shift), .sample_ce(v2_rise), .noise(noise)
);

// ================================================= background LFO (9R)
// The 4-bit DAC is a resistor network (R15-R18 from the 9M latch outputs,
// R20 from the 4.4 V bias, R19 to ground). Its voltage, by Millman, for each
// of the 16 codes:
function integer lfo_dac_volts;
	input [3:0] code;
	reg [63:0] g_sum, i_sum;
	begin
		g_sum = G15 + G16 + G17 + G18 + G19 + G20;
		i_sum = G20 * V_DAC_BIAS;
		if (code[0]) i_sum = i_sum + G18 * V_TTL;   // 9M Q4, 1M
		if (code[1]) i_sum = i_sum + G17 * V_TTL;   // 9M Q5, 470k
		if (code[2]) i_sum = i_sum + G16 * V_TTL;   // 9M Q6, 220k
		if (code[3]) i_sum = i_sum + G15 * V_TTL;   // 9M Q7, 100k
		lfo_dac_volts = snd_div(i_sum, g_sum);
	end
endfunction

wire signed [W-1:0] lfo_dac_table [0:15];
genvar n;
generate
	for (n = 0; n < 16; n = n + 1) begin : g_lfo_dac
		localparam integer V = lfo_dac_volts(n);
		assign lfo_dac_table[n] = V;
	end
endgenerate

reg signed [W-1:0] v_lfo_dac = 0;
always @(posedge clk) v_lfo_dac <= lfo_dac_table[lfo_dac];

// The DAC voltage sets the current that charges C15: a lower voltage means a
// faster sawtooth.
wire signed [W-1:0] v_lfo;
snd_555_cc #(.FS(FS), .R(R21), .C_PF(C15), .VCC(V_CC), .VBE(V_DIODE), .W(W), .E(E)) u_lfo (
	.clk(clk), .rst(rst), .ce(ce), .vin(v_lfo_dac), .vcap(v_lfo)
);

// LM324 (7T) level shifter, LFO sawtooth -> CV of the three tone 555s:
//   v_out = v_lfo * (1 + R33/R31 + R33/R32) - 5 V * R33/R31, limited to 0 .. 3.5 V
localparam [17:0]  CV_GAIN   = SND_ONE_V + snd_div(SND_ONE_V * R33, R31) + snd_div(SND_ONE_V * R33, R32);
localparam integer CV_OFFSET = snd_div(64'd1 * V_CC * R33, R31);

wire signed [W:0]   v_bg_cv_raw = snd_scale(v_lfo, CV_GAIN) - CV_OFFSET;
reg  signed [W-1:0] v_bg_cv = 0;
always @(posedge clk)
	v_bg_cv <= (v_bg_cv_raw < 0)           ? 0 :
	           (v_bg_cv_raw > V_OPAMP_MAX) ? V_OPAMP_MAX :
	                                         v_bg_cv_raw[W-1:0];

// =========================================== FS1..FS3 tones (8R/8S/8T)
// Each FS latch bit drives the RESET pin of one 555.
wire fs1_out, fs2_out, fs3_out;
snd_555_astable #(.FS(FS), .R1(R22), .R2(R23), .C_PF(C17), .VCC(V_CC), .W(W), .E(E)) u_8r (
	.clk(clk), .rst(rst), .ce(ce), .en(fs[0]), .cv(v_bg_cv), .vcap(), .q(fs1_out));
snd_555_astable #(.FS(FS), .R1(R25), .R2(R26), .C_PF(C18), .VCC(V_CC), .W(W), .E(E)) u_8s (
	.clk(clk), .rst(rst), .ce(ce), .en(fs[1]), .cv(v_bg_cv), .vcap(), .q(fs2_out));
snd_555_astable #(.FS(FS), .R1(R28), .R2(R29), .C_PF(C19), .VCC(V_CC), .W(W), .E(E)) u_8t (
	.clk(clk), .rst(rst), .ce(ce), .en(fs[2]), .cv(v_bg_cv), .vcap(), .q(fs3_out));

// ================================================================ FIRE
// The pitch of the 7S 555 is set by its CV pin, which is fed by three
// sources:
//   - NOISE through R46 (the wobble),
//   - C28 through R48 (the slow downward sweep; C28 is charged through R47
//     by the 8L 7400, i.e. by inverted FIRE),
//   - the 555's own internal divider (V_555_CV through R555_CV).
//
// C28 (47 uF) is slow and C29 on the CV pin (0.01 uF) is fast, so they are
// solved as two separate RC sections. For C28, everything on the CV side of
// R48 is replaced by one equivalent source (Thevenin):
localparam [63:0]  G_CV_SIDE     = G46 + G555_CV;             // CV pin without R48
localparam integer R_CV_SIDE     = snd_div(64'd1000000000, G_CV_SIDE);
localparam [63:0]  G_C28_TO_CV   = snd_g(R48 + R_CV_SIDE);    // R48 in series with that source
localparam [63:0]  G_C28_TOTAL   = G47 + G_C28_TO_CV;

// voltage C28 moves toward, for each state of inverted FIRE and NOISE
function integer c28_target;
	input fire_n_high;
	input noise_high;
	reg [63:0] v_cv_side, i_sum;
	begin
		v_cv_side  = snd_div((noise_high ? V_TTL : 0) * G46 + V_555_CV * G555_CV, G_CV_SIDE);
		i_sum      = (fire_n_high ? V_TTL : 0) * G47 + v_cv_side * G_C28_TO_CV;
		c28_target = snd_div(i_sum, G_C28_TOTAL);
	end
endfunction

localparam integer C28_FIRE_OFF_NOISE_HI = c28_target(1, 1);
localparam integer C28_FIRE_OFF_NOISE_LO = c28_target(1, 0);
localparam integer C28_FIRE_ON_NOISE_HI  = c28_target(0, 1);
localparam integer C28_FIRE_ON_NOISE_LO  = c28_target(0, 0);

wire signed [W-1:0] v_c28_target = fire ? (noise ? C28_FIRE_ON_NOISE_HI  : C28_FIRE_ON_NOISE_LO)
                                        : (noise ? C28_FIRE_OFF_NOISE_HI : C28_FIRE_OFF_NOISE_LO);
wire signed [W-1:0] v_c28;
snd_rc #(.FS(FS), .TAU_PS(snd_tau_cg(C28, G_C28_TOTAL)), .W(W), .E(E),
         .INIT(C28_FIRE_OFF_NOISE_LO)) u_c28 (
	.clk(clk), .rst(rst), .ce(ce), .hold(1'b0), .x(v_c28_target), .y(v_c28));

// CV pin of 7S (C29): Millman of C28 through R48, NOISE through R46 and the
// internal divider.
localparam [63:0]  G_CV_TOTAL     = G46 + G48 + G555_CV;
localparam [17:0]  CV_SHARE_C28   = snd_frac(G48, G_CV_TOTAL);
localparam integer CV_PART_NOISE_HI = snd_div(V_TTL * G46 + V_555_CV * G555_CV, G_CV_TOTAL);
localparam integer CV_PART_NOISE_LO = snd_div(V_555_CV * G555_CV, G_CV_TOTAL);

wire signed [W-1:0] v_fire_cv_target = snd_scale(v_c28, CV_SHARE_C28)
                                     + (noise ? CV_PART_NOISE_HI : CV_PART_NOISE_LO);
wire signed [W-1:0] v_fire_cv;
snd_rc #(.FS(FS), .TAU_PS(snd_tau_cg(C29, G_CV_TOTAL)), .W(W), .E(E), .INIT(V_555_CV)) u_c29 (
	.clk(clk), .rst(rst), .ce(ce), .hold(1'b0), .x(v_fire_cv_target), .y(v_fire_cv));

wire fire_555_out;
snd_555_astable #(.FS(FS), .R1(R44), .R2(R45), .C_PF(C27), .VCC(V_CC), .W(W), .E(E)) u_7s (
	.clk(clk), .rst(rst), .ce(ce), .en(1'b1), .cv(v_fire_cv), .vcap(), .q(fire_555_out));

// FIRE envelope: the FIRE latch charges C25 through R90 and D2; while the
// 555 output is high the 4066 connects C25 to the LM324 follower and to R41,
// which slowly discharges it.
wire signed [W-1:0] v_fire_latch = fire ? V_TTL : 0;
wire signed [W-1:0] v_c25_gal, v_c25_mc;
snd_diode_rc #(.FS(FS), .R_CHG(R90), .R_DIS(R41), .C_PF(C25), .VD(V_DIODE), .W(W), .E(E)) u_c25_gal (
	.clk(clk), .rst(rst), .ce(ce), .dis(fire_555_out), .vin(v_fire_latch), .vc(v_c25_gal));
snd_diode_rc #(.FS(FS), .R_CHG(MC_R_DIODE), .R_DIS(R41), .C_PF(C25), .VD(V_DIODE), .W(W), .E(E)) u_c25_mc (
	.clk(clk), .rst(rst), .ce(ce), .dis(fire_555_out), .vin(v_fire_latch), .vc(v_c25_mc));
wire signed [W-1:0] v_c25 = mooncrst ? v_c25_mc : v_c25_gal;

// follower output: C25 while the switch is on, 0 V (R41 to ground) while off
wire signed [W-1:0] v_fire = !fire_555_out          ? 0 :
                             (v_c25 > V_OPAMP_MAX)  ? V_OPAMP_MAX :
                                                      v_c25;

// ================================================================= HIT
// The HIT latch charges C21 through R89 and D1. NOISE switches the 4066 (7R)
// that connects C21 to the band-pass filter, so the filter is fed random
// bursts of a decaying voltage: an explosion.
wire signed [W-1:0] v_hit_latch = hit ? V_TTL : 0;
wire signed [W-1:0] v_c21_gal, v_c21_mc;
snd_diode_rc #(.FS(FS), .R_CHG(R89), .R_DIS(R35 + R36), .C_PF(C21), .VD(V_DIODE), .W(W), .E(E)) u_c21_gal (
	.clk(clk), .rst(rst), .ce(ce), .dis(noise), .vin(v_hit_latch), .vc(v_c21_gal));
snd_diode_rc #(.FS(FS), .R_CHG(MC_R_DIODE), .R_DIS(R35 + R36), .C_PF(MC_C21), .VD(V_DIODE), .W(W), .E(E)) u_c21_mc (
	.clk(clk), .rst(rst), .ce(ce), .dis(noise), .vin(v_hit_latch), .vc(v_c21_mc));
wire signed [W-1:0] v_c21 = mooncrst ? v_c21_mc : v_c21_gal;

localparam integer V_HIT_BIAS = snd_div(64'd1 * V_CC * R39, R38 + R39);   // R38/R39 divider, 2 V

wire signed [W-1:0] v_hit;
snd_mfb_bandpass #(.FS(FS), .R1(R35), .R2(R36), .R3(R37), .C1_PF(C22), .C2_PF(C23),
                   .VREF(V_HIT_BIAS), .VMIN(0), .VMAX(V_OPAMP_MAX), .W(W), .E(E)) u_hit_bp (
	.clk(clk), .rst(rst), .ce(ce), .sw(noise), .vin(v_c21), .vo(v_hit));

// =============================================================== MIXER
// Galaxian board, three nodes:
//
//   B  FS bus:  the three tone 555s through R24/R27/R30, C20 to ground,
//               R34 to node A
//   A  AUDIO:   the PITCH resistors (R51 from QA, R50 from QC, R49 from QC
//               when VOL1 is on, R52 from QD when VOL2 is on), R34 to B,
//               R34 to F
//   F  final:   R34 to A, R40 from HIT, R43 from FIRE (behind C26),
//               R91 to ground. This is the output.
//
// The capacitor voltages (C20 at B, C26 in front of R43) are states that
// change slowly. With them known, A and F follow from the currents into
// each node (Kirchhoff), where Gp is the conductance of the PITCH resistors
// that are connected and Ip the current they push in:
//
//   gA * vA = Ip + G34*vB + G34*vF                  gA = Gp + 2*G34
//   gF * vF = G34*vA + G40*vHIT + G43*vR43          gF = G34 + G40 + G43 + G91
//
// where vR43 is the voltage on the FIRE side of R43. Putting the first
// equation into the second:
//
//   vF = (G34*Ip + G34*G34*vB + gA*G40*vHIT + gA*G43*vR43) / (gF*gA - G34*G34)
//
// so vF is a constant plus a fixed share of each source. Those shares depend
// only on VOL1/VOL2, so they are computed at compile time for all four
// settings. vA (needed by node B) is then taken from the first equation,
// using vF from the previous step.
//
// Moon Cresta board: A and F are a single node, fed through MC_R34 (15k)
// from B and loaded by C39 in series with MC_R_LOAD instead of R91:
//
//   gF * vF = Ip + MC_G34*vB + G40*vHIT + G43*vR43 + G_LOAD*vC39
//   gF = Gp + MC_G34 + G40 + G43 + G_LOAD

// PITCH resistors that are connected to node A
function [63:0] pitch_g;
	input vol1_on, vol2_on;
	begin
		pitch_g = G51 + G50 + (vol1_on ? G49 : 0) + (vol2_on ? G52 : 0);
	end
endfunction

// current they push into node A (in nS * fixed-point volts)
function [63:0] pitch_i;
	input vol1_on, vol2_on, qa, qc, qd;
	begin
		pitch_i = (qa ? G51 : 0) + (qc ? G50 : 0) + ((qc && vol1_on) ? G49 : 0) + ((qd && vol2_on) ? G52 : 0);
		pitch_i = pitch_i * V_TTL;
	end
endfunction

localparam [63:0] GAL_GF = G34 + G40 + G43 + G91;

function [63:0] gal_ga;              // gA, Galaxian
	input vol1_on, vol2_on;
	begin
		gal_ga = pitch_g(vol1_on, vol2_on) + G34 + G34;
	end
endfunction

function [63:0] gal_den;             // gF*gA - G34*G34, Galaxian
	input vol1_on, vol2_on;
	begin
		gal_den = GAL_GF * gal_ga(vol1_on, vol2_on) - G34 * G34;
	end
endfunction

function [63:0] mc_gf;               // gF, Moon Cresta
	input vol1_on, vol2_on;
	begin
		mc_gf = pitch_g(vol1_on, vol2_on) + MC_G34 + G40 + G43 + MC_G_LOAD;
	end
endfunction

// Shares of each source in vF (and vA), for the four VOL1/VOL2 settings.
// Index: {vol2, vol1}.
wire [17:0] gal_f_from_b    [0:3], mc_f_from_b    [0:3];
wire [17:0] gal_f_from_hit  [0:3], mc_f_from_hit  [0:3];
wire [17:0] gal_f_from_fire [0:3], mc_f_from_fire [0:3];
wire [17:0]                        mc_f_from_load [0:3];
wire [17:0] gal_a_from_b    [0:3];
wire [17:0] gal_a_from_f    [0:3];

generate
	for (n = 0; n < 4; n = n + 1) begin : g_mix_shares
		localparam V1 = n % 2, V2 = n / 2;
		localparam [17:0] GAL_FB = snd_frac(G34 * G34,              gal_den(V1, V2));
		localparam [17:0] GAL_FH = snd_frac(G40 * gal_ga(V1, V2),   gal_den(V1, V2));
		localparam [17:0] GAL_FF = snd_frac(G43 * gal_ga(V1, V2),   gal_den(V1, V2));
		localparam [17:0] GAL_AB = snd_frac(G34,                    gal_ga(V1, V2));
		localparam [17:0] GAL_AF = snd_frac(G34,                    gal_ga(V1, V2));
		localparam [17:0] MC_FB  = snd_frac(MC_G34,                 mc_gf(V1, V2));
		localparam [17:0] MC_FH  = snd_frac(G40,                    mc_gf(V1, V2));
		localparam [17:0] MC_FF  = snd_frac(G43,                    mc_gf(V1, V2));
		localparam [17:0] MC_FL  = snd_frac(MC_G_LOAD,              mc_gf(V1, V2));
		assign gal_f_from_b[n]    = GAL_FB;   assign mc_f_from_b[n]    = MC_FB;
		assign gal_f_from_hit[n]  = GAL_FH;   assign mc_f_from_hit[n]  = MC_FH;
		assign gal_f_from_fire[n] = GAL_FF;   assign mc_f_from_fire[n] = MC_FF;
		assign                                       mc_f_from_load[n] = MC_FL;
		assign gal_a_from_b[n]    = GAL_AB;
		assign gal_a_from_f[n]    = GAL_AF;
	end
endgenerate

// The constant term (PITCH current) for every VOL1/VOL2 setting and PITCH
// counter state. Index: {vol2, vol1, QD, QC, QA}. QB is not connected.
wire signed [W-1:0] gal_f_from_pitch [0:31], mc_f_from_pitch [0:31];
wire signed [W-1:0] gal_a_from_pitch [0:31];

generate
	for (n = 0; n < 32; n = n + 1) begin : g_mix_pitch
		localparam QA = n % 2, QC = (n / 2) % 2, QD = (n / 4) % 2;
		localparam V1 = (n / 8) % 2, V2 = n / 16;
		localparam integer GAL_F = snd_div(G34 * pitch_i(V1, V2, QA, QC, QD), gal_den(V1, V2));
		localparam integer GAL_A = snd_div(      pitch_i(V1, V2, QA, QC, QD), gal_ga(V1, V2));
		localparam integer MC_F  = snd_div(      pitch_i(V1, V2, QA, QC, QD), mc_gf(V1, V2));
		assign gal_f_from_pitch[n] = GAL_F;
		assign gal_a_from_pitch[n] = GAL_A;
		assign mc_f_from_pitch[n]  = MC_F;
	end
endgenerate

wire [1:0] vol       = {vol2, vol1};
wire [4:0] pitch_sel = {vol2, vol1, pq[3], pq[2], pq[0]};

wire [17:0] f_from_b    = mooncrst ? mc_f_from_b[vol]    : gal_f_from_b[vol];
wire [17:0] f_from_hit  = mooncrst ? mc_f_from_hit[vol]  : gal_f_from_hit[vol];
wire [17:0] f_from_fire = mooncrst ? mc_f_from_fire[vol] : gal_f_from_fire[vol];
wire [17:0] f_from_load = mooncrst ? mc_f_from_load[vol] : 18'd0;
wire signed [W-1:0] f_from_pitch = mooncrst ? mc_f_from_pitch[pitch_sel] : gal_f_from_pitch[pitch_sel];

reg  signed [W-1:0] v_a = 0;    // node A (AUDIO)
reg  signed [W-1:0] v_f = 0;    // node F (final), the output

// ---- node B (C20): it moves toward the Millman voltage of the three 555
// outputs and of node A through R34.
localparam [63:0]  GAL_GB = G24 + G27 + G30 + G34;
localparam [63:0]  MC_GB  = G24 + G27 + G30 + MC_G34;
localparam integer GAL_B_PER_555 = snd_div(V_555_HI * G24, GAL_GB);   // per 555 output high (R24 = R27 = R30)
localparam integer MC_B_PER_555  = snd_div(V_555_HI * G24, MC_GB);
localparam [17:0]  GAL_B_FROM_A  = snd_frac(G34, GAL_GB);
localparam [17:0]  MC_B_FROM_F   = snd_frac(MC_G34, MC_GB);

wire signed [2:0] fs_high = fs1_out + fs2_out + fs3_out;   // how many 555 outputs are high

wire signed [W-1:0] v_b_target_gal = fs_high * GAL_B_PER_555 + snd_scale(v_a, GAL_B_FROM_A);
wire signed [W-1:0] v_b_target_mc  = fs_high * MC_B_PER_555  + snd_scale(v_f, MC_B_FROM_F);
wire signed [W-1:0] v_b_gal, v_b_mc;

snd_rc #(.FS(FS), .TAU_PS(snd_tau_cg(C20, GAL_GB)), .W(W), .E(E)) u_c20_gal (
	.clk(clk), .rst(rst), .ce(ce), .hold(1'b0), .x(v_b_target_gal), .y(v_b_gal));
snd_rc #(.FS(FS), .TAU_PS(snd_tau_cg(MC_C20, MC_GB)), .W(W), .E(E)) u_c20_mc (
	.clk(clk), .rst(rst), .ce(ce), .hold(1'b0), .x(v_b_target_mc), .y(v_b_mc));

wire signed [W-1:0] v_b = mooncrst ? v_b_mc : v_b_gal;

// ---- C26: charged by the current through R43 into node F
wire signed [W-1:0] v_c26;
snd_rc #(.FS(FS), .R(R43), .C_PF(C26), .W(W), .E(E)) u_c26 (
	.clk(clk), .rst(rst), .ce(ce), .hold(1'b0), .x(v_fire - v_f), .y(v_c26));
wire signed [W-1:0] v_r43 = v_fire - v_c26;    // FIRE side of R43

// ---- Moon Cresta output load: C39 in series with R42 + volume control
wire signed [W-1:0] v_c39;
snd_rc #(.FS(FS), .R(MC_R_LOAD), .C_PF(MC_C39), .W(W), .E(E)) u_c39 (
	.clk(clk), .rst(rst), .ce(ce), .hold(1'b0), .x(v_f), .y(v_c39));

// ---- solve nodes F and A
wire signed [W-1:0] v_f_next = f_from_pitch
                             + snd_scale(v_b,   f_from_b)
                             + snd_scale(v_hit, f_from_hit)
                             + snd_scale(v_r43, f_from_fire)
                             + snd_scale(v_c39, f_from_load);

wire signed [W-1:0] v_a_next = gal_a_from_pitch[pitch_sel]
                             + snd_scale(v_b, gal_a_from_b[vol])
                             + snd_scale(v_f, gal_a_from_f[vol]);

always @(posedge clk) begin
	if (rst) begin
		v_f <= 0;
		v_a <= 0;
	end else if (ce) begin
		v_f <= v_f_next;
		v_a <= mooncrst ? v_f_next : v_a_next;   // Moon Cresta: A and F are the same node
	end
end

// ============================================================== OUTPUT
// Galaxian: C46 into the LM377 input (R92), a ~16 Hz high-pass.
// Moon Cresta: the voltage across R42 + volume control behind C39 (~69 Hz).
// The LM377 / MB3712 power amplifier is a fixed gain (OUT_GAIN).
wire signed [W-1:0] v_c46;
snd_rc #(.FS(FS), .R(R92), .C_PF(C46), .W(W), .E(E)) u_c46 (
	.clk(clk), .rst(rst), .ce(ce), .hold(1'b0), .x(v_f), .y(v_c46));
wire signed [W-1:0] v_out_ac = mooncrst ? (v_f - v_c39) : (v_f - v_c46);

// Not on the board: two ~10 kHz low-pass poles in front of the 48 kHz audio
// output, against aliasing.
wire signed [W-1:0] v_aa1, v_aa2;
snd_rc #(.FS(FS), .R(15900), .C_PF(1000), .W(W), .E(E)) u_aa1 (
	.clk(clk), .rst(rst), .ce(ce), .hold(1'b0), .x(v_out_ac), .y(v_aa1));
snd_rc #(.FS(FS), .R(15900), .C_PF(1000), .W(W), .E(E)) u_aa2 (
	.clk(clk), .rst(rst), .ce(ce), .hold(1'b0), .x(v_aa1), .y(v_aa2));

wire signed [31:0] out_scaled = snd_scale(v_aa2, OUT_GAIN);

// Silence the output for ~87 ms (65535 steps) after reset while C46 charges
// to the DC level of node F (the real board thumps at power-on).
reg [15:0] mute = 16'hffff;
always @(posedge clk) begin
	if (rst)
		mute <= 16'hffff;
	else if (ce && mute != 0)
		mute <= mute - 1'd1;
	if (ce)
		snd_out <= (mute != 0)           ? 16'sd0 :
		           (out_scaled > 32767)  ? 16'sd32767 :
		           (out_scaled < -32768) ? 16'sh8000   :
		                                   out_scaled[15:0];
end

endmodule
