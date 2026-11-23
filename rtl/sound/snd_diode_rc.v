// ---------------------------------------------------------------------------
// snd_diode_rc - capacitor charged through a series resistor and a diode,
// discharged through a resistor that a switch (e.g. one 4066 section)
// connects only some of the time.
//
//          R_CHG   D                          switch    R_DIS
//   vin ---/\/\/---|>|----+--------------------o/ o----/\/\/--- V_DIS
//                         |                (dis = 1)
//                         = C
//                         |
//                        GND
//
// If vin - VD is above the capacitor voltage the diode conducts and the cap
// charges (tau = R_CHG*C). Otherwise, while dis = 1, it discharges toward
// V_DIS (tau = R_DIS*C). With dis = 0 it holds its charge.
//
// Galaxian HIT (D1, R89, C21) and FIRE (D2, R90, C25) are built like this.
// ---------------------------------------------------------------------------
module snd_diode_rc #(
	parameter integer FS     = 750000,     // model updates per second
	parameter integer R_CHG  = 1000,
	parameter integer R_DIS  = 100000,
	parameter integer C_PF   = 1000000,
	parameter integer VD     = 45875,      // diode drop, fixed point (0.7 V)
	parameter integer V_DIS  = 0,          // discharge target, fixed point
	parameter integer W      = 24,         // width of a voltage
	parameter integer E      = 24          // extra fraction bits of the integrator
) (
	input                 clk,
	input                 rst,
	input                 ce,              // one model step
	input                 dis,
	input  signed [W-1:0] vin,
	output signed [W-1:0] vc
);

reg  signed [W+E-1:0] acc = 0;
assign vc = acc[W+E-1:E];

wire signed [W:0]   u     = vin - VD;
wire                chg   = (u > vc);
wire signed [W:0]   d_chg = u - vc;
wire signed [W:0]   d_dis = V_DIS - vc;
wire signed [W+E:0] inc_chg, inc_dis;

snd_kmul #(.FS(FS), .TAU_PS(64'd1 * R_CHG * C_PF), .DW(W+1), .E(E)) u_kc (.d(d_chg), .inc(inc_chg));
snd_kmul #(.FS(FS), .TAU_PS(64'd1 * R_DIS * C_PF), .DW(W+1), .E(E)) u_kd (.d(d_dis), .inc(inc_dis));

always @(posedge clk) begin
	if (rst)
		acc <= 0;
	else if (ce) begin
		if (chg)
			acc <= acc + inc_chg[W+E-1:0];
		else if (dis)
			acc <= acc + inc_dis[W+E-1:0];
	end
end

endmodule
