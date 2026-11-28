// ddc_top.sv
// Digital down-converter (DDC): connects the four blocks.
//
//   din (12-bit, one sample per clock with in_valid)
//    |
//    +--> [2-clock delay] --+
//                           +--> mixer --> FIR (I) --+
//   fcw --> NCO ------------+          \-> FIR (Q) --+--> decimator --> i_out, q_out
//
// ALIGNMENT: the NCO output for sample n appears TWO clocks after sample n
// enters (table read + output register). The input is therefore delayed by
// two clocks so the mixer multiplies sample n by the NCO value for sample n.
// Without this delay every input would meet the wrong phase.
//
// Total latency: 7 clocks (alignment/NCO 2 + mixer 1 + FIR 3 + decimator 1).
// Version 1 had 4; the extra registers raise Fmax (maximum clock frequency).
// Bit-exact with golden_model.m.

module ddc_top #(
    parameter int IN_W      = 12,             // input sample width
    parameter int LO_W      = 16,             // NCO output width
    parameter int DATA_W    = 16,             // mixer / FIR / output width
    parameter int D         = 8,              // decimation factor
    parameter     LUT_FILE  = "nco_lut.hex",  // from golden_model.m
    parameter     COEF_FILE = "coeffs.hex"    // from design_fir.m
) (
    input  logic                     clk,
    input  logic                     rst,       // synchronous, active high
    input  logic                     in_valid,
    input  logic signed [IN_W-1:0]   din,
    input  logic [31:0]              fcw,       // NCO frequency control word
    output logic signed [DATA_W-1:0] i_out,
    output logic signed [DATA_W-1:0] q_out,
    output logic                     out_valid
);

    // ---------------- 1. Align input with NCO (both 2 clocks) ----------------
    logic signed [IN_W-1:0] din_d1, din_d;

    always_ff @(posedge clk) begin
        if (rst) begin
            din_d1 <= '0;
            din_d  <= '0;
        end else begin
            din_d1 <= din;        // plain 2-clock delay, same as the NCO pipeline
            din_d  <= din_d1;
        end
    end

    logic signed [LO_W-1:0] lo_i, lo_q;
    logic                   nco_valid;

    nco #(
        .PHASE_W  (32),
        .ADDR_W   (10),
        .DATA_W   (LO_W),
        .LUT_FILE (LUT_FILE)
    ) u_nco (
        .clk      (clk),
        .rst      (rst),
        .en       (in_valid),
        .fcw      (fcw),
        .cos_out  (lo_i),
        .msin_out (lo_q),
        .valid    (nco_valid)       // high exactly when din_d holds the matching sample
    );

    // ---------------- 2. Mixer ----------------
    logic signed [DATA_W-1:0] mix_i, mix_q;
    logic                     mix_valid;

    mixer #(
        .IN_W      (IN_W),
        .LO_W      (LO_W),
        .OUT_W     (DATA_W),
        .SHIFT     (11)
    ) u_mixer (
        .clk       (clk),
        .rst       (rst),
        .in_valid  (nco_valid),
        .din       (din_d),
        .lo_i      (lo_i),
        .lo_q      (lo_q),
        .i_out     (mix_i),
        .q_out     (mix_q),
        .out_valid (mix_valid)
    );

    // ---------------- 3. FIR, one per channel ----------------
    logic signed [DATA_W-1:0] fir_i, fir_q;
    logic                     fir_valid_i, fir_valid_q;

    fir #(
        .N_TAPS    (31),
        .DATA_W    (DATA_W),
        .OUT_W     (DATA_W),
        .COEF_FILE (COEF_FILE)
    ) u_fir_i (
        .clk       (clk),
        .rst       (rst),
        .in_valid  (mix_valid),
        .din       (mix_i),
        .dout      (fir_i),
        .out_valid (fir_valid_i)
    );

    fir #(
        .N_TAPS    (31),
        .DATA_W    (DATA_W),
        .OUT_W     (DATA_W),
        .COEF_FILE (COEF_FILE)
    ) u_fir_q (
        .clk       (clk),
        .rst       (rst),
        .in_valid  (mix_valid),
        .din       (mix_q),
        .dout      (fir_q),
        .out_valid (fir_valid_q)    // identical to fir_valid_i; kept for clarity
    );

    // ---------------- 4. Decimate by D ----------------
    decimator #(
        .D         (D),
        .W         (DATA_W)
    ) u_dec (
        .clk       (clk),
        .rst       (rst),
        .in_valid  (fir_valid_i),
        .i_in      (fir_i),
        .q_in      (fir_q),
        .i_out     (i_out),
        .q_out     (q_out),
        .out_valid (out_valid)
    );

endmodule