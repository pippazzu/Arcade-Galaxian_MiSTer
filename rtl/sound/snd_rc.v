// ---------------------------------------------------------------------------
// snd_rc - first-order RC section (one-pole low-pass).
//
//   y += (x - y) * dt / tau     on every ce, unless hold = 1
//
// tau = R*C by default (R in ohms, C in pF), or set TAU_PS directly when the
// capacitor sees a Thevenin resistance. A high-pass is x - y.
// ---------------------------------------------------------------------------
module snd_rc #(
	parameter integer FS     = 750000,     // model updates per second
	parameter integer R      = 1000,
	parameter integer C_PF   = 1000,
	parameter [63:0]  TAU_PS = 64'd1 * R * C_PF,
	parameter integer W      = 24,         // width of a voltage
	parameter integer E      = 24,         // extra fraction bits of the integrator
	parameter integer INIT   = 0          // initial voltage, fixed point
) (
	input                 clk,
	input                 rst,
	input                 ce,              // one model step
	input                 hold,
	input  signed [W-1:0] x,
	output signed [W-1:0] y
);

reg  signed [W+E-1:0] acc = INIT * (64'sd1 << E);
wire signed [W:0]     d   = x - y;
wire signed [W+E:0]   inc;

assign y = acc[W+E-1:E];

snd_kmul #(.FS(FS), .TAU_PS(TAU_PS), .DW(W+1), .E(E)) u_k (.d(d), .inc(inc));

always @(posedge clk) begin
	if (rst)
		acc <= INIT * (64'sd1 << E);
	else if (ce && !hold)
		acc <= acc + inc[W+E-1:0];
end

endmodule
