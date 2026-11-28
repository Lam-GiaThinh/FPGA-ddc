// tb_ddc.sv
// Self-checking testbench for the complete DDC (ddc_top.sv).
//   - reads stimulus.hex (from golden_model.m) and feeds one sample per clock
//   - compares every I/Q output with expected.hex (bit-exact)
//   - writes every output to output.hex for analyze.m
//   - prints PASS or FAIL
// File paths are relative to <project>/sim/.

`timescale 1ns / 1ps

module tb_ddc;

    localparam int          N_IN      = 8448;            // nIn     in golden_model.m
    localparam int          N_OUT     = 1056;            // nOutAll in golden_model.m
    localparam logic [31:0] FCW       = 32'd429496730;   // 10 MHz at 100 MHz
    localparam              STIM_FILE = "../data/stimulus.hex";
    localparam              EXP_FILE  = "../data/expected.hex";
    localparam              OUT_FILE  = "../data/output.hex";
    localparam              LUT_FILE  = "../data/nco_lut.hex";
    localparam              COEF_FILE = "../data/coeffs.hex";

    // ---------------- Clock and control ----------------
    logic clk = 1'b0;
    logic rst = 1'b1;
    always #5 clk = ~clk;                                // 100 MHz

    logic               in_valid = 1'b0;
    logic signed [11:0] din      = '0;
    logic signed [15:0] i_out, q_out;
    logic               out_valid;

    ddc_top #(
        .LUT_FILE  (LUT_FILE),
        .COEF_FILE (COEF_FILE)
    ) dut (
        .clk       (clk),
        .rst       (rst),
        .in_valid  (in_valid),
        .din       (din),
        .fcw       (FCW),
        .i_out     (i_out),
        .q_out     (q_out),
        .out_valid (out_valid)
    );

    // ---------------- Data files ----------------
    logic [11:0] stim    [0:N_IN-1];
    logic [15:0] exp_mem [0:2*N_OUT-1];   // "I Q" per line -> I at even, Q at odd index
    integer      fout;

    int idx = 0, errors = 0;

    // ---------------- Checker and file writer ----------------
    always @(posedge clk) begin
        if (out_valid && idx < N_OUT) begin
            $fwrite(fout, "%h %h\n", i_out, q_out);
            if (i_out !== exp_mem[2*idx] || q_out !== exp_mem[2*idx+1]) begin
                errors++;
                if (errors <= 10)
                    $display("Mismatch at output %0d: got I=%0d Q=%0d, expected I=%0d Q=%0d",
                             idx, i_out, q_out,
                             $signed(exp_mem[2*idx]), $signed(exp_mem[2*idx+1]));
            end
            idx++;
        end
    end

    // ---------------- Stimulus ----------------
    initial begin
        $readmemh(STIM_FILE, stim);
        $readmemh(EXP_FILE,  exp_mem);
        fout = $fopen(OUT_FILE, "w");

        repeat (3) @(posedge clk);
        rst <= 1'b0;

        for (int n = 0; n < N_IN; n++) begin     // one input sample per clock
            @(posedge clk);
            in_valid <= 1'b1;
            din      <= stim[n];
        end
        @(posedge clk);
        in_valid <= 1'b0;

        wait (idx == N_OUT);
        @(posedge clk);
        $fclose(fout);

        if (errors == 0)
            $display("PASS: all %0d DDC outputs (I and Q) match golden_model.m", N_OUT);
        else
            $display("FAIL: %0d of %0d DDC outputs differ from golden_model.m", errors, N_OUT);
        $display("Wrote %0d outputs to %s", idx, OUT_FILE);
        $finish;
    end

    initial begin
        #(10 * (N_IN + 200) * 1ns);
        $display("TIMEOUT: only %0d of %0d outputs checked", idx, N_OUT);
        $finish;
    end

endmodule