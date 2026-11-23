// ---------------------------------------------------------------------------
// snd_kcoef.vh - number format and compile-time helpers shared by the sound
// models in rtl/sound. `include it inside a module body.
//
// NUMBER FORMAT
//
//   Voltages are signed integers with 16 fractional bits: 1 V = 65536,
//   5 V = 327680, 0.7 V = 45875. A 24-bit signal covers -128 V .. +128 V,
//   far more than the 0..5 V the board uses.
//
//   Fractions (gains, divider ratios) use the same scale: 65536 = 1.0.
//
// HOW AN RC SECTION IS SIMULATED
//
//   Each model is updated FS times per second (750 kHz in the core). A
//   capacitor charging through a resistor toward a target voltage moves, per
//   step, by
//
//       v = v + (target - v) * k,        k = dt / (R*C),  dt = 1 / FS
//
//   (forward Euler). k is tiny (e.g. 1.3 us / 1 s = 0.0000013), so it is
//   stored as K / 2^S with K an 18-bit integer between 2^16 and 2^17 and a
//   shift S picked at compile time. That gives about five significant digits
//   for any time constant, using one small multiplier. snd_kmul.v does the
//   multiply; the integrators keep E extra fractional bits so that the very
//   small steps of slow RC sections are not lost.
//
// UNITS USED BY THE COMPILE-TIME FUNCTIONS BELOW (all integers)
//
//   R in ohms, C in picofarads, so R*C is in picoseconds.
//   Conductance G = 1/R in nanosiemens (1e9 / R ohms).
//   Millman's theorem (voltage of a node fed by several resistors) is then
//       V = sum(G_i * V_i) / sum(G_i)
//   computed with 64-bit integers and rounded to the nearest step.
//
// Apart from snd_scale (last), these functions make no hardware: they run while
// the design is compiled, to turn component values into constants.
// ---------------------------------------------------------------------------

localparam integer SND_ONE_V = 65536;       // 1 V

// Shift S of k = dt/tau = 1e12 / (FS * tau_ps): the largest S for which
// K = k * 2^S is still below 2^17.
function integer snd_kshift;
	input integer fs;
	input [63:0] tau_ps;
	reg [127:0] num, den, k;
	integer s;
	begin
		snd_kshift = 0;
		den = fs;
		den = den * tau_ps;
		for (s = 0; s < 72; s = s + 1) begin
			num = 128'd1000000000000 << s;
			k = num / den;
			if (k < 128'd131072) snd_kshift = s;
		end
	end
endfunction

// Mantissa K of k for that shift, rounded to nearest.
function integer snd_kmant;
	input integer fs;
	input [63:0] tau_ps;
	reg [127:0] num, den;
	integer s;
	begin
		s = snd_kshift(fs, tau_ps);
		den = fs;
		den = den * tau_ps;
		num = 128'd1000000000000 << s;
		snd_kmant = (num + (den >> 1)) / den;
		if (snd_kmant > 131071) snd_kmant = 131071;
	end
endfunction

// Conductance in nS of a resistor in ohms (0 ohms -> 0, meaning "absent").
function [63:0] snd_g;
	input integer r;
	begin
		if (r == 0) snd_g = 0;
		else snd_g = (64'd1000000000 + r/2) / r;
	end
endfunction

// Time constant in ps of a capacitor (pF) that sees a total conductance (nS).
function [63:0] snd_tau_cg;
	input integer c_pf;
	input [63:0] g_ns;
	reg [63:0] t;
	begin
		t = c_pf;
		snd_tau_cg = (t * 64'd1000000000 + g_ns/2) / g_ns;
	end
endfunction

// num / den, rounded to nearest.
function [63:0] snd_div;
	input [63:0] num, den;
	begin
		snd_div = (num + den/2) / den;
	end
endfunction

// The ratio num / den as a fraction (65536 = 1.0), rounded to nearest.
// Typical use: the share of one resistor in a node, snd_frac(G1, G_total).
function [63:0] snd_frac;
	input [63:0] num, den;
	begin
		snd_frac = (num * 65536 + den/2) / den;
	end
endfunction

// Runtime helper (this one does make a multiplier): voltage v times a
// fraction f (65536 = 1.0). The result is rounded down, like an arithmetic
// shift.
function signed [31:0] snd_scale;
	input signed [31:0] v;
	input        [17:0] f;
	reg   signed [50:0] p;
	begin
		p = v * $signed({1'b0, f});
		snd_scale = p >>> 16;
	end
endfunction
