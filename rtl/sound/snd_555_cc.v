// ---------------------------------------------------------------------------
// snd_555_cc - 555 sawtooth oscillator charged by a constant-current source.
//
// A PNP current source (emitter resistor R to VCC, base held at vin) charges
// C with i = (VCC - vin - VBE) / R. When the cap reaches 2/3 VCC the 555
// discharges it at once (DIS tied straight to the cap) to 1/3 VCC. The cap
// cannot rise above vin + VBE, where the source saturates; if that is below
// 2/3 VCC the oscillator stalls, as the real circuit does.
//
// Output is the cap voltage (a rising ramp). This is MAME's DISCRETE_555_CC
// with no rBias, rGnd or rDischarge (Galaxian 9R LFO).
// ---------------------------------------------------------------------------
module snd_555_cc #(
	parameter integer FS   = 750000,      // model updates per second
	parameter integer R    = 100000,      // emitter resistor, ohms
	parameter integer C_PF = 1000000,     // timing capacitor, pF
	parameter integer VCC  = 327680,      // 5 V
	parameter integer VBE  = 45875,       // 0.7 V
	parameter integer W    = 24,          // width of a voltage
	parameter integer E    = 24           // extra fraction bits of the integrator
) (
	input                 clk,
	input                 rst,
	input                 ce,             // one model step
	input  signed [W-1:0] vin,            // current-source base voltage
	output signed [W-1:0] vcap
);

localparam integer V_THRESHOLD = (2 * VCC) / 3;
localparam integer V_TRIGGER   = VCC / 3;

reg  signed [W+E-1:0] acc = 0;            // cap voltage with E extra fraction bits
assign vcap = acc[W+E-1:E];

// Constant current: per step the cap rises by i*dt/C = (i*R) * dt/(R*C),
// with i*R the voltage across the emitter resistor.
wire signed [W:0]   v_ceiling = vin + VBE;                  // source saturates here
wire signed [W:0]   v_across_r = VCC - v_ceiling;           // i * R
wire signed [W:0]   v_step_in = (v_across_r > 0) ? v_across_r : 0;
wire signed [W+E:0] step;

snd_kmul #(.FS(FS), .TAU_PS(64'd1 * R * C_PF), .DW(W+1), .E(E)) u_k (.d(v_step_in), .inc(step));

wire signed [W+E:0] acc_next = acc + step;
wire signed [W:0]   v_next   = acc_next[W+E:E];

always @(posedge clk) begin
	if (rst)
		acc <= 0;
	else if (ce) begin
		if (v_next >= V_THRESHOLD)
			acc <= V_TRIGGER * (64'sd1 << E);        // 555 discharges the cap
		else if (v_next > v_ceiling)
			acc <= v_ceiling * (64'sd1 << E);        // source saturated
		else
			acc <= acc_next[W+E-1:0];
	end
end

endmodule
