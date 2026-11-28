// fir.sv
// 31-tap low-pass FIR (finite impulse response) filter, direct form, one
// output per input sample. One instance filters the I channel, another the Q.
//
//     y[n] = sum_{k=0}^{30} h[k] * x[n-k]      (x before reset = 0)
//     dout = saturate( y[n] >>> 15 )           (coefficients are Q1.15)
//
// Bit-exact with golden_model.m (filter(), floor(acc / 2^15), saturate to 16 bits).
// Latency: 1 clock.
//
// Note: this direct form uses N_TAPS multipliers. It is the clearest version to
// verify; a later version can share multipliers or use a polyphase structure.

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

    // ---------------- Coefficients (ROM) ----------------
    logic signed [COEF_W-1:0] coef [0:N_TAPS-1];
    initial $readmemh(COEF_FILE, coef);

    // ---------------- Delay line ----------------
    // taps[0] = x[n-1], taps[1] = x[n-2], ..., taps[N_TAPS-2] = x[n-(N_TAPS-1)]
    logic signed [DATA_W-1:0] taps [0:N_TAPS-2];

    // ---------------- Multiply-accumulate ----------------
    localparam logic signed [ACC_W-1:0] MAX_V = (ACC_W'(1) <<< (OUT_W-1)) - 1;  //  32767
    localparam logic signed [ACC_W-1:0] MIN_V = -(ACC_W'(1) <<< (OUT_W-1));     // -32768

    logic signed [ACC_W-1:0] acc, shifted;
    logic signed [OUT_W-1:0] sat;

    always_comb begin
        acc = ACC_W'(coef[0]) * ACC_W'(din);                       // h[0] * x[n]
        for (int k = 1; k < N_TAPS; k++)
            acc = acc + ACC_W'(coef[k]) * ACC_W'(taps[k-1]);       // h[k] * x[n-k]

        shifted = acc >>> FRAC;                                    // floor(acc / 2^15)

        if (shifted > MAX_V)      sat = MAX_V[OUT_W-1:0];
        else if (shifted < MIN_V) sat = MIN_V[OUT_W-1:0];
        else                      sat = shifted[OUT_W-1:0];
    end

    // ---------------- Registers ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            for (int k = 0; k < N_TAPS-1; k++) taps[k] <= '0;
            dout      <= '0;
            out_valid <= 1'b0;
        end else begin
            out_valid <= in_valid;
            if (in_valid) begin
                dout    <= sat;
                taps[0] <= din;
                for (int k = 1; k < N_TAPS-1; k++) taps[k] <= taps[k-1];
            end
        end
    end

endmodule