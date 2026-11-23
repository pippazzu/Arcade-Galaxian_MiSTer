// ---------------------------------------------------------------------------
// snd_mfb_bandpass - 2-pole multiple-feedback op-amp band-pass.
//
//                         +----||----+         C1 from A to the output
//                         |   C1     |
//   vin --o/ o--R1--+-----A          |
//        (sw)       |     |          |
//                   R2    +---||--+--/\/\/--+
//                   |       C2    |   R3    |
//                  GND            |  |\     |
//                                 +--|- \   |
//                                    |   >--+---- vo
//                          VREF -----|+ /
//                                    |/
//
// Modelled as two capacitor-voltage states (vC1 = A - vo, vC2 = A - VREF),
// with the op-amp ideal inside its output swing and vo clamped to
// [VMIN, VMAX] (an LM324 on 5 V cannot reach the top rail):
//
//   C2 dvC2/dt = (vC1 - vC2) / R3
//   C1 dvC1/dt = sw*(vin - A)/R1 - A/R2 - (vC1 - vC2)/R3,   A = vC2 + VREF
//   vo         = A - vC1
//
// sw = 0 opens the input (a 4066 off): R1 then carries no current, which also
// moves the filter's centre frequency slightly, as on the real board. MAME
// instead drives the input with 0 V when the switch is open.
//
// Centre frequency 1/(2 pi) * sqrt((R1+R2)/(R1 R2 R3 C1 C2)), peak gain
// -R3/R1 * C2/(C1+C2).
// ---------------------------------------------------------------------------
module snd_mfb_bandpass #(
	parameter integer FS    = 750000,      // model updates per second
	parameter integer R1    = 150000,
	parameter integer R2    = 22000,
	parameter integer R3    = 470000,
	parameter integer C1_PF = 10000,
	parameter integer C2_PF = 10000,
	parameter integer VREF  = 131072,     // 2 V
	parameter integer VMIN  = 0,
	parameter integer VMAX  = 229376,     // 3.5 V
	parameter integer W     = 24,          // width of a voltage
	parameter integer E     = 24           // extra fraction bits of the integrator
) (
	input                 clk,
	input                 rst,
	input                 ce,              // one model step
	input                 sw,
	input  signed [W-1:0] vin,
	output signed [W-1:0] vo
);

// Capacitor voltages, with E extra fraction bits. At rest node A sits at
// 0 V (R2 to ground), so both caps hold -VREF.
reg signed [W+E-1:0] c1 = -VREF * (64'sd1 << E);
reg signed [W+E-1:0] c2 = -VREF * (64'sd1 << E);

wire signed [W-1:0] v_c1 = c1[W+E-1:E];
wire signed [W-1:0] v_c2 = c2[W+E-1:E];

wire signed [W:0] v_a    = v_c2 + VREF;               // node A
wire signed [W:0] v_r3   = v_c1 - v_c2;               // across R3
wire signed [W:0] v_r1   = sw ? (vin - v_a) : 0;      // across R1 (no current while the switch is open)
wire signed [W:0] v_r2   = -v_a;                      // across R2, to ground

// each current times dt / C, as a voltage step on the cap it flows into
wire signed [W+E:0] step_c2_r3, step_c1_r1, step_c1_r2, step_c1_r3;

snd_kmul #(.FS(FS), .TAU_PS(64'd1 * R3 * C2_PF), .DW(W+1), .E(E)) u_c2_r3 (.d(v_r3), .inc(step_c2_r3));
snd_kmul #(.FS(FS), .TAU_PS(64'd1 * R1 * C1_PF), .DW(W+1), .E(E)) u_c1_r1 (.d(v_r1), .inc(step_c1_r1));
snd_kmul #(.FS(FS), .TAU_PS(64'd1 * R2 * C1_PF), .DW(W+1), .E(E)) u_c1_r2 (.d(v_r2), .inc(step_c1_r2));
snd_kmul #(.FS(FS), .TAU_PS(64'd1 * R3 * C1_PF), .DW(W+1), .E(E)) u_c1_r3 (.d(v_r3), .inc(step_c1_r3));

wire signed [W+1:0] vo_raw = v_a - v_c1;
assign vo = (vo_raw > VMAX) ? VMAX[W-1:0] :
            (vo_raw < VMIN) ? VMIN[W-1:0] : vo_raw[W-1:0];

always @(posedge clk) begin
	if (rst) begin
		c1 <= -VREF * (64'sd1 << E);
		c2 <= -VREF * (64'sd1 << E);
	end else if (ce) begin
		c2 <= c2 + step_c2_r3[W+E-1:0];
		c1 <= c1 + step_c1_r1[W+E-1:0] + step_c1_r2[W+E-1:0] - step_c1_r3[W+E-1:0];
	end
end

endmodule
