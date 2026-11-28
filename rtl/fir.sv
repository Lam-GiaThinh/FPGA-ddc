// fir.sv  (version 2: pipelined transposed form)
// 31-tap low-pass FIR filter, Q1.15 coefficients from coeffs.hex.
// Bit-exact with golden_model.m:  y[n] = sat16( floor( sum h[k]*x[n-k] / 2^15 ) )
//
// WHY VERSION 2: version 1 (direct form) added all 31 products in ONE clock.
// That long adder chain limited Fmax (maximum clock frequency) to 44 MHz on
// Cyclone IV E, below the 100 MHz target.
//
// TRANSPOSED FORM: the adder chain is cut into one adder per register.
//
//   x ──┬──────────┬──────────┬─── ... ──┐
//      ×h[30]     ×h[29]     ×h[28]     ×h[0]
//       │          │          │          │
//      [z30] ──+─>[z29] ──+─>[z28] ...──+─>[z0] ─> >>>15, saturate ─> dout
//
// Each clock, every z register does ONE add: z[k] <= z[k+1] + h[k]*x.
// Integer math is exact, so the sum is identical to the direct form.
//
// Pipeline (each stage advances only on valid samples):
//   stage 1: products p[k] = h[k] * din     (registered, in DSP multipliers)
//   stage 2: z[k] <= z[k+1] + p[k]           (one add per register)
//   stage 3: dout <= saturate(z[0] >>> 15)
// Latency: 3 clocks (version 1 had 1). The testbenches check outputs by
// out_valid, so they do not depend on latency.

(* multstyle = "dsp" *)   // Quartus: build the multipliers in DSP blocks, not logic
module fir #(
    parameter int N_TAPS    = 31,
    parameter int DATA_W    = 16,            // input width (signed)
    parameter int COEF_W    = 16,            // coefficient width (signed, Q1.15)
    parameter int ACC_W     = 40,            // accumulator width (golden model needs ~30)
    parameter int FRAC      = 15,            // fractional bits of the coefficients
    parameter int OUT_W     = 16,            // output width (signed, saturated)
    parameter     COEF_FILE = "coeffs.hex"   // written by design_fir.m
) (
    input  logic                     clk,
    input  logic                     rst,       // synchronous, active high
    input  logic                     in_valid,
    input  logic signed [DATA_W-1:0] din,
    output logic signed [OUT_W-1:0]  dout,
    output logic                     out_valid
);

    localparam int PROD_W = DATA_W + COEF_W;   // 32 bits: any 16 x 16 product fits

    logic signed [COEF_W-1:0] coef [0:N_TAPS-1];
    initial $readmemh(COEF_FILE, coef);

    localparam logic signed [ACC_W-1:0] MAX_V = (ACC_W'(1) <<< (OUT_W-1)) - 1;  //  32767
    localparam logic signed [ACC_W-1:0] MIN_V = -(ACC_W'(1) <<< (OUT_W-1));     // -32768

    logic signed [PROD_W-1:0] prod [0:N_TAPS-1];   // stage 1
    logic signed [ACC_W-1:0]  z    [0:N_TAPS-1];   // stage 2 (z[0] holds the full sum)
    logic                     v1, v2;              // valid flags of stages 1 and 2

    // Stage 3 logic: shift and saturate the finished sum
    logic signed [ACC_W-1:0] shifted;
    logic signed [OUT_W-1:0] sat;

    always_comb begin
        shifted = z[0] >>> FRAC;                   // floor(sum / 2^15)
        if (shifted > MAX_V)      sat = MAX_V[OUT_W-1:0];
        else if (shifted < MIN_V) sat = MIN_V[OUT_W-1:0];
        else                      sat = shifted[OUT_W-1:0];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            for (int k = 0; k < N_TAPS; k++) begin
                prod[k] <= '0;
                z[k]    <= '0;
            end
            v1        <= 1'b0;
            v2        <= 1'b0;
            dout      <= '0;
            out_valid <= 1'b0;
        end else begin
            v1        <= in_valid;
            v2        <= v1;
            out_valid <= v2;

            // Stage 1: multiply the newest sample by every coefficient
            if (in_valid)
                for (int k = 0; k < N_TAPS; k++)
                    prod[k] <= coef[k] * din;

            // Stage 2: shift partial sums toward z[0], adding one product each
            if (v1) begin
                z[N_TAPS-1] <= ACC_W'(prod[N_TAPS-1]);
                for (int k = 0; k < N_TAPS-1; k++)
                    z[k] <= z[k+1] + ACC_W'(prod[k]);
            end

            // Stage 3: register the saturated output
            if (v2)
                dout <= sat;
        end
    end

endmodule