// ---------------------------------------------------------------------------
// snd_lfsr_noise - 17-bit noise source: 2x 74164 + 7474 + 7486, sampled by a
// second 7474.
//
// Galaxian: 74164 A1/B1 (16 bits) feed the 7474 at 2D (bit 17). The 7486 at
// 3B XORs /Q of 2D with QE of A1 into the serial input. The other half of 2D
// latches /Q on 2V and gives NOISE (2V = 15.84 kHz lines / 4 = 3.96 kHz). The same
// chain is the star-field generator; Spiders (Sigma) uses the same circuit
// with a 3.75 kHz sample clock.
//
// shift_ce : one pulse per shift clock edge (Galaxian: the 6 MHz pixel clock,
//            gated by 256H and VSYNC)
// sample_ce: one pulse per sample clock rising edge (Galaxian: 2V)
// ---------------------------------------------------------------------------
module snd_lfsr_noise (
	input      clk,
	input      rst,
	input      shift_ce,
	input      sample_ce,
	output reg noise = 1'b0
);

reg [15:0] sr   = 16'd0;   // 74164 x2, QA of the first = sr[0]
reg        q17n = 1'b1;    // 7474 /Q

always @(posedge clk) begin
	if (rst) begin
		sr    <= 16'd0;
		q17n  <= 1'b1;
		noise <= 1'b0;
	end else begin
		if (shift_ce) begin
			sr   <= {sr[14:0], q17n ^ sr[4]};
			q17n <= ~sr[15];
		end
		if (sample_ce)
			noise <= q17n;
	end
end

endmodule
