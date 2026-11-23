// ---------------------------------------------------------------------------
// snd_555_astable - NE555 astable multivibrator with a driven CV pin.
//
//   VCC --R1--+--R2--+-- TH/TR
//             |      |
//            DIS     = C
//                    |
//                   GND
//
// The capacitor charges toward VCC through R1+R2 until it reaches the
// threshold (= CV), then discharges toward 0 through R2 until it reaches the
// trigger level (= CV/2). Output q is high while charging.
//
// The CV pin is an input here: whatever drives it (an op-amp, or a resistor
// network merged with the 555's internal 5k/5k/5k divider) is computed by the
// caller. For a free CV pin, tie cv to 2/3 VCC.
//
// en = 0 is the RESET pin held low: output low, discharge transistor on, so
// the cap bleeds to 0 through R2. When en returns to 1 the cap is below the
// trigger level and the 555 starts with a long first charge, as the real
// chip does.
// ---------------------------------------------------------------------------
module snd_555_astable #(
	parameter integer FS   = 750000,       // model updates per second
	parameter integer R1   = 10000,
	parameter integer R2   = 22000,
	parameter integer C_PF = 10000,
	parameter integer VCC  = 327680,        // 5 V, fixed point
	parameter integer W    = 24,           // width of a voltage
	parameter integer E    = 24            // extra fraction bits of the integrator
) (
	input                 clk,
	input                 rst,
	input                 ce,              // one model step
	input                 en,
	input  signed [W-1:0] cv,
	output signed [W-1:0] vcap,
	output reg            q = 1'b0
);

reg  signed [W+E-1:0] acc = 0;
assign vcap = acc[W+E-1:E];

wire charging = en & q;

wire signed [W:0]   d_chg = VCC - vcap;
wire signed [W:0]   d_dis = -vcap;
wire signed [W+E:0] inc_chg, inc_dis;

snd_kmul #(.FS(FS), .TAU_PS(64'd1 * (R1 + R2) * C_PF), .DW(W+1), .E(E)) u_kc (.d(d_chg), .inc(inc_chg));
snd_kmul #(.FS(FS), .TAU_PS(64'd1 * R2 * C_PF),        .DW(W+1), .E(E)) u_kd (.d(d_dis), .inc(inc_dis));

wire signed [W-1:0] trig = cv >>> 1;

always @(posedge clk) begin
	if (rst) begin
		acc <= 0;
		q   <= 1'b0;
	end else if (ce) begin
		acc <= acc + (charging ? inc_chg[W+E-1:0] : inc_dis[W+E-1:0]);
		if (!en)
			q <= 1'b0;
		else if (q && vcap >= cv)
			q <= 1'b0;
		else if (!q && vcap <= trig)
			q <= 1'b1;
	end
end

endmodule
