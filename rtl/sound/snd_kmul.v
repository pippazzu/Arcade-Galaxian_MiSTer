// ---------------------------------------------------------------------------
// snd_kmul - one Euler step of an RC section: d * dt / tau.
//
// d is a voltage difference (target - capacitor voltage). The result is how
// far the capacitor moves in one step, with E extra fractional bits so that
// it can be added straight into an integrator (see snd_kcoef.vh):
//
//     inc = d * K / 2^S * 2^E,     K / 2^S = dt / tau, chosen at compile time
//
// Combinational: one DW x 18-bit multiplier and a fixed shift.
// ---------------------------------------------------------------------------
module snd_kmul #(
	parameter integer FS     = 768000,      // model updates per second
	parameter [63:0]  TAU_PS = 64'd1000000, // time constant in ps (R ohms * C pF)
	parameter integer DW     = 24,          // width of d
	parameter integer E      = 24           // extra fractional bits of the result
) (
	input  signed [DW-1:0]   d,
	output signed [DW+E-1:0] inc
);
`include "snd_kcoef.vh"

localparam integer S  = snd_kshift(FS, TAU_PS);
localparam integer KI = snd_kmant(FS, TAU_PS);
localparam [17:0]  K  = KI;

wire signed [DW+18:0] product = d * $signed({1'b0, K});

// divide by 2^S and multiply by 2^E in one shift
generate
	if (S >= E) begin : g_shift_right
		wire signed [DW+18:0] shifted = product >>> (S - E);
		assign inc = shifted;
	end else begin : g_shift_left
		wire signed [DW+E-1:0] widened = product;
		assign inc = widened <<< (E - S);
	end
endgenerate

endmodule
