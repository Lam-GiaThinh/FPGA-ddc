// decimator.sv
// Keeps 1 of every D valid input samples (I and Q together).
// The first valid sample after reset is kept, then every D-th one after it:
// sample indices 0, D, 2D, ... -- same as keep = 1:D:nIn in golden_model.m.
//
// The FIR before this block removes everything above fs/(2*D), so dropping
// samples here does not cause aliasing of the wanted signal.
// Latency: 1 clock.

module decimator #(
    parameter int D = 8,        // decimation factor
    parameter int W = 16        // sample width (signed)
) (
    input  logic                clk,
    input  logic                rst,        // synchronous, active high
    input  logic                in_valid,
    input  logic signed [W-1:0] i_in,
    input  logic signed [W-1:0] q_in,
    output logic signed [W-1:0] i_out,
    output logic signed [W-1:0] q_out,
    output logic                out_valid
);

    localparam int CNT_W = (D > 1) ? $clog2(D) : 1;

    logic [CNT_W-1:0] cnt;    // position of the current input inside its group of D

    always_ff @(posedge clk) begin
        if (rst) begin
            cnt       <= '0;
            i_out     <= '0;
            q_out     <= '0;
            out_valid <= 1'b0;
        end else begin
            out_valid <= 1'b0;
            if (in_valid) begin
                if (cnt == 0) begin            // keep this sample
                    i_out     <= i_in;
                    q_out     <= q_in;
                    out_valid <= 1'b1;
                end
                cnt <= (cnt == CNT_W'(D - 1)) ? '0 : cnt + 1'b1;
            end
        end
    end

endmodule