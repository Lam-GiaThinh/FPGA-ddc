// mixer.sv
// Complex (I/Q) mixer for the digital down-converter (DDC).
// Multiplies each input sample by the NCO outputs:
//     I = din * cos     Q = din * (-sin)
// then scales the product back to OUT_W bits with an arithmetic shift right.
//
// Bit-exact with golden_model.m:
//     mixI = floor(x * loI / 2^11),  12-bit x 16-bit = 28-bit product -> 16 bits
// ">>>" on a signed value rounds toward minus infinity, exactly like floor().
//
// Inputs din, lo_i and lo_q must belong to the SAME sample (ddc_top.sv aligns them).
// Latency: 1 clock.

module mixer #(
    parameter int IN_W  = 12,   // input sample width (signed)
    parameter int LO_W  = 16,   // NCO output width (signed)
    parameter int OUT_W = 16,   // output width (signed)
    parameter int SHIFT = 11    // product >>> SHIFT
) (
    input  logic                     clk,
    input  logic                     rst,        // synchronous, active high
    input  logic                     in_valid,
    input  logic signed [IN_W-1:0]   din,
    input  logic signed [LO_W-1:0]   lo_i,       // cos from the NCO
    input  logic signed [LO_W-1:0]   lo_q,       // -sin from the NCO
    output logic signed [OUT_W-1:0]  i_out,
    output logic signed [OUT_W-1:0]  q_out,
    output logic                     out_valid
);

    localparam int PROD_W = IN_W + LO_W;   // 28 bits: enough for any 12 x 16 product

    logic signed [PROD_W-1:0] prod_i, prod_q;
    logic signed [PROD_W-1:0] shift_i, shift_q;

    assign prod_i  = din * lo_i;           // both operands signed -> signed product
    assign prod_q  = din * lo_q;
    assign shift_i = prod_i >>> SHIFT;     // floor(prod / 2^SHIFT)
    assign shift_q = prod_q >>> SHIFT;

    always_ff @(posedge clk) begin
        if (rst) begin
            i_out     <= '0;
            q_out     <= '0;
            out_valid <= 1'b0;
        end else begin
            out_valid <= in_valid;
            if (in_valid) begin
                // golden_model.m checks that the result always fits in OUT_W bits
                i_out <= shift_i[OUT_W-1:0];
                q_out <= shift_q[OUT_W-1:0];
            end
        end
    end

endmodule