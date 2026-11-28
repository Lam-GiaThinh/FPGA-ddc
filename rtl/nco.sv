// nco.sv
// Numerically controlled oscillator (NCO) for the digital down-converter (DDC).
//
// Each clock with en = 1 it outputs cos and -sin of the CURRENT phase, then
// advances the phase by fcw (frequency control word):
//     f_out = fcw * f_clk / 2^PHASE_W
//
// Bit-exact with golden_model.m:
//   - 32-bit phase accumulator, starts at 0 after reset
//   - table address = top ADDR_W bits of the phase
//   - one sine table; cos(theta) = sin(theta + 90 deg) = table[addr + N/4]
//
// Latency: 2 clocks (version 2). valid follows en by two clocks.
//   clock 1: table read into on-chip RAM output registers (cos_q, sin_q)
//   clock 2: output registers (cos_out, msin_out = -sin_q)
// Version 1 had latency 1, but its reset on the table output kept Quartus from
// using RAM blocks (the 1024 x 16 table was built from logic cells instead).

module nco #(
    parameter int    PHASE_W  = 32,            // phase accumulator width
    parameter int    ADDR_W   = 10,            // table address width -> 1024 entries
    parameter int    DATA_W   = 16,            // table value width (signed)
    parameter        LUT_FILE = "nco_lut.hex"  // sine table written by golden_model.m
) (
    input  logic                       clk,
    input  logic                       rst,      // synchronous, active high
    input  logic                       en,       // advance one sample
    input  logic [PHASE_W-1:0]         fcw,      // frequency control word
    output logic signed [DATA_W-1:0]   cos_out,  // LO for the I channel
    output logic signed [DATA_W-1:0]   msin_out, // LO for the Q channel (-sin)
    output logic                       valid
);

    localparam int LUT_SIZE = 1 << ADDR_W;

    // Sine look-up table (becomes a ROM in Quartus)
    logic signed [DATA_W-1:0] lut [0:LUT_SIZE-1];
    initial $readmemh(LUT_FILE, lut);

    logic [PHASE_W-1:0] phase;
    logic signed [DATA_W-1:0] cos_q, sin_q;   // table outputs (inside the RAM block)
    logic [ADDR_W-1:0]  addr_sin, addr_cos;

    assign addr_sin = phase[PHASE_W-1 -: ADDR_W];                // top ADDR_W bits
    assign addr_cos = addr_sin + ADDR_W'(LUT_SIZE / 4);          // +90 deg, wraps mod LUT_SIZE

    // Clock 1 -- table read: registered, with NO reset, so Quartus can place
    // the table in on-chip RAM (M9K blocks). A reset here would force the
    // table into logic cells.
    always_ff @(posedge clk) begin
        if (en) begin
            cos_q <= lut[addr_cos];
            sin_q <= lut[addr_sin];
        end
    end

    // Clock 2 -- output registers; phase accumulator; valid flags
    logic v1;

    always_ff @(posedge clk) begin
        if (rst) begin
            phase    <= '0;
            v1       <= 1'b0;
            valid    <= 1'b0;
            cos_out  <= '0;
            msin_out <= '0;
        end else begin
            v1       <= en;
            valid    <= v1;
            cos_out  <= cos_q;
            msin_out <= -sin_q;       // table never holds -32768, so no overflow
            if (en) phase <= phase + fcw;
        end
    end

endmodule