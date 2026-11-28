// tb_fir.sv
// Self-checking testbench for fir.sv.
//
// It feeds a short test pattern and compares every output with a reference
// computed inside this testbench (plain integer math, independent of the
// shift-register code in fir.sv):
//   1. Impulse of -32768 : output must equal -h[k] exactly (checks every
//      coefficient and the tap order)
//   2. Step of +32767    : checks accumulation, the >>> 15 scaling, and
//      positive saturation (the DC gain is slightly above 1)
//   3. Step of -32768    : checks negative saturation
// Prints PASS or FAIL at the end.

`timescale 1ns / 1ps

module tb_fir;

    localparam int N_TAPS    = 31;
    localparam int LEN       = 120;                   // samples in the test pattern
    localparam     COEF_FILE = "../data/coeffs.hex";  // path from <project>/sim/

    // ---------------- Clock and control ----------------
    logic clk = 1'b0;
    logic rst = 1'b1;
    always #5 clk = ~clk;                             // 100 MHz

    logic               in_valid = 1'b0;
    logic signed [15:0] din      = '0;
    logic signed [15:0] dout;
    logic               out_valid;

    fir #(
        .N_TAPS    (N_TAPS),
        .COEF_FILE (COEF_FILE)
    ) dut (
        .clk       (clk),
        .rst       (rst),
        .in_valid  (in_valid),
        .din       (din),
        .dout      (dout),
        .out_valid (out_valid)
    );

    // ---------------- Test pattern and reference ----------------
    logic signed [15:0] coef [0:N_TAPS-1];
    longint             x    [0:LEN-1];
    longint             expv [0:LEN-1];

    function automatic longint sat16(longint v);
        if (v >  32767) return  32767;
        if (v < -32768) return -32768;
        return v;
    endfunction

    initial begin
        $readmemh(COEF_FILE, coef);

        for (int n = 0; n < LEN; n++) begin
            if (n == 0)       x[n] = -32768;   // 1. impulse
            else if (n < 40)  x[n] = 0;
            else if (n < 80)  x[n] = 32767;    // 2. positive step
            else              x[n] = -32768;   // 3. negative step
        end

        for (int n = 0; n < LEN; n++) begin
            longint acc;
            acc = 0;                           // reset for every output sample
            for (int k = 0; k < N_TAPS; k++)
                if (n - k >= 0) acc += longint'(coef[k]) * x[n-k];
            expv[n] = sat16(acc >>> 15);       // floor, then saturate
        end
    end

    // ---------------- Checker ----------------
    int idx = 0, errors = 0;

    always @(posedge clk) begin
        if (out_valid && idx < LEN) begin
            if (dout !== expv[idx][15:0]) begin
                errors++;
                if (errors <= 10)
                    $display("Mismatch at n=%0d: got %0d, expected %0d", idx, dout, expv[idx]);
            end
            idx++;
        end
    end

    // ---------------- Stimulus ----------------
    initial begin
        repeat (3) @(posedge clk);
        rst <= 1'b0;
        for (int n = 0; n < LEN; n++) begin
            @(posedge clk);
            in_valid <= 1'b1;
            din      <= x[n][15:0];
        end
        @(posedge clk);
        in_valid <= 1'b0;

        wait (idx == LEN);
        @(posedge clk);
        $display("Impulse check: first outputs %0d %0d %0d (should be -h[0], -h[1], -h[2])",
                 expv[0], expv[1], expv[2]);
        $display("Step check: settled outputs %0d and %0d (saturated limits)",
                 expv[79], expv[LEN-1]);
        if (errors == 0)
            $display("PASS: all %0d FIR outputs match the reference", LEN);
        else
            $display("FAIL: %0d of %0d FIR outputs are wrong", errors, LEN);
        $finish;
    end

    initial begin
        #(10 * (LEN + 100) * 1ns);
        $display("TIMEOUT: only %0d of %0d outputs checked", idx, LEN);
        $finish;
    end

endmodule