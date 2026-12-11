// Testbench for galaxian_sound: plays a fixed script of sound-latch writes
// and writes the 16-bit output, one sample every 16 model steps
// (768 kHz / 16 = 48000 Hz), to out.txt.
//
// The clock is the 6.144 MHz pixel clock (CE_DIV = 8 -> FS = 768 kHz), so the
// noise LFSR shifts at its real rate. The PITCH counter (MC_SOUND_A) is
// modelled here behaviourally: 8-bit preset counter at 1.536 MHz, reloaded
// from the latch on 0xFF, clocking the 4-bit 6T counter on each reload.
//
// Script times are in ms; see script.txt (time_ms  signal  value).
`timescale 1ns/1ps
module tb;

reg clk = 0;
always #81.380 clk = ~clk;       // 6.144 MHz

reg rst = 1;
reg [2:0] fs = 0;
reg hit = 0, fire = 0, vol1 = 0, vol2 = 0;
reg [3:0] lfo_dac = 4'hf;
reg [7:0] pitch = 8'hff;
reg mooncrst = 0;

// ------------------------------------------------ video timing (384 x 264)
reg [8:0] hcnt = 0, vcnt = 0;
always @(posedge clk) begin
	if (hcnt == 383) begin
		hcnt <= 0;
		vcnt <= (vcnt == 263) ? 9'd0 : vcnt + 1'd1;
	end else
		hcnt <= hcnt + 1'd1;
end
wire hblank_n = (hcnt < 256);
wire vsync    = (vcnt >= 248) && (vcnt < 256);
wire noise_shift = hblank_n & ~vsync;   // pixel clock gated by 256H / VSYNC
wire v2 = vcnt[1];

// ------------------------------------------------------------ PITCH (9K/8K/6T)
reg [2:0] pdiv = 0;
reg [7:0] pcnt = 0;
reg [3:0] q6t  = 0;
always @(posedge clk) begin
	pdiv <= (pdiv == 3) ? 3'd0 : pdiv + 1'd1;   // 6.144 MHz / 4 = 1.536 MHz
	if (pdiv == 0) begin
		if (pcnt == 8'hff) begin
			pcnt <= pitch;
			q6t  <= q6t + 1'd1;
		end else
			pcnt <= pcnt + 1'd1;
	end
end

wire signed [15:0] out;
galaxian_sound #(.CLK_HZ(6144000), .CE_DIV(8)) dut (
	.clk(clk), .rst(rst),
	.noise_shift(noise_shift), .v2(v2),
	.fs(fs), .hit(hit), .fire(fire), .vol1(vol1), .vol2(vol2),
	.lfo_dac(lfo_dac), .pitch_q(q6t), .mooncrst(mooncrst),
	.snd_out(out)
);

// --------------------------------------------------------------- recording
integer fo, nsamp = 0;
reg [7:0] sdiv = 0;
always @(posedge clk) if (dut.ce) begin
	sdiv <= sdiv + 1'd1;
	if (sdiv[3:0] == 0) begin
		$fwrite(fo, "%0d %0d %0d %0d %0d\n", out, dut.v_hit, dut.v_fire, dut.v_bg_cv, dut.v_fire_cv);
		nsamp = nsamp + 1;
	end
end

// ------------------------------------------------------------------ script
integer fs_in, r, t_ms, val;
reg [8*16-1:0] name;
reg [8*256-1:0] fname;
initial begin
	if (!$value$plusargs("mooncrst=%d", val)) val = 0;
	mooncrst = val;
	if (!$value$plusargs("out=%s", fname)) fname = "out.txt";
	fo = $fopen(fname, "w");
	if (!$value$plusargs("script=%s", fname)) fname = "script.txt";
	fs_in = $fopen(fname, "r");
	#1000 rst = 0;
	while (!$feof(fs_in)) begin
		r = $fscanf(fs_in, "%d %s %h\n", t_ms, name, val);
		if (r == 3) begin
			while ($realtime / 1e6 < t_ms) #1000;
			case (name)
				"fs":    fs = val;
				"hit":   hit = val;
				"fire":  fire = val;
				"vol1":  vol1 = val;
				"vol2":  vol2 = val;
				"dac":   lfo_dac = val;
				"pitch": pitch = val;
				"end":   begin $fclose(fo); $display("done, %0d samples", nsamp); $finish; end
			endcase
		end
	end
	$fclose(fo);
	$finish;
end

endmodule
