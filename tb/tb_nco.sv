// tb_nco.sv
// Self-checking testbench for nco.sv.
// Runs the NCO for N_SAMPLES clocks and compares every cos / -sin output with
// expected_nco.hex from golden_model.m. Prints PASS or FAIL at the end.
//
// File paths assume the simulator runs inside a folder next to data/,
// for example <project>/sim/. Change LUT_FILE and EXP_FILE if your layout differs.

`timescale 1ns / 1ps

module tb_nco;

    localparam int          N_SAMPLES = 8448;            // = nIn in golden_model.m
    localparam logic [31:0] FCW       = 32'd429496730;   // 10 MHz at 100 MHz clock
    // Paths relative to the folder the simulator runs in (e.g. <project>/sim/)
    localparam              LUT_FILE  = "../data/nco_lut.hex";
    localparam              EXP_FILE  = "../data/expected_nco.hex";

    // ---------------- Clock and control ----------------
    logic clk = 1'b0;
    logic rst = 1'b1;
    logic en  = 1'b0;
    always #5 clk = ~clk;                                // 10 ns period = 100 MHz

    // ---------------- Device under test ----------------
    logic signed [15:0] cos_out, msin_out;
    logic               valid;

    nco #(
        .LUT_FILE(LUT_FILE)
    ) dut (
        .clk      (clk),
        .rst      (rst),
        .en       (en),
        .fcw      (FCW),
        .cos_out  (cos_out),
        .msin_out (msin_out),
        .valid    (valid)
    );

    // ---------------- Expected values ----------------
    // expected_nco.hex holds "COS MSIN" per line; $readmemh reads them in order,
    // so even entries are cos and odd entries are -sin.
    logic [15:0] exp_mem [0:2*N_SAMPLES-1];

    int idx    = 0;   // output sample being checked
    int errors = 0;

    // ---------------- Checker ----------------
    // At each rising edge this reads the outputs registered on the previous edge.
    always @(posedge clk) begin
        if (valid && idx < N_SAMPLES) begin
            if (cos_out !== exp_mem[2*idx] || msin_out !== exp_mem[2*idx+1]) begin
                errors++;
                if (errors <= 10)
                    $display("Mismatch at n=%0d: got cos=%0d -sin=%0d, expected cos=%0d -sin=%0d",
                             idx, cos_out, msin_out,
                             $signed(exp_mem[2*idx]), $signed(exp_mem[2*idx+1]));
            end
            idx++;
        end
    end

    // ---------------- Stimulus ----------------
    initial begin
        $readmemh(EXP_FILE, exp_mem);

        repeat (3) @(posedge clk);
        rst <= 1'b0;
        @(posedge clk);
        en  <= 1'b1;                       // run continuously

        wait (idx == N_SAMPLES);
        @(posedge clk);
        en  <= 1'b0;

        if (errors == 0)
            $display("PASS: all %0d NCO samples match golden_model.m", N_SAMPLES);
        else
            $display("FAIL: %0d of %0d NCO samples differ from golden_model.m", errors, N_SAMPLES);
        $finish;
    end

    // Safety timeout in case valid never rises
    initial begin
        #(10 * (N_SAMPLES + 100) * 1ns);
        $display("TIMEOUT: only %0d of %0d samples checked", idx, N_SAMPLES);
        $finish;
    end

endmodule