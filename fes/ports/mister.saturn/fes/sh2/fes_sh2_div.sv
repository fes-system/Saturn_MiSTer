// SPDX-License-Identifier: GPL-3.0-or-later
// SH7604 signed division peripheral. Unrelated accesses can continue while
// division runs. The caller holds requests to the division registers on busy.
module fes_sh2_div (
    input  wire clk, reset, tick,
    input  wire write,
    input  wire [2:0] index,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output wire busy, irq,
    output reg  [6:0] irq_vector
);
    reg [31:0] divisor, high, low;
    reg [5:0] left;
    reg overflow, ie, qneg, rneg, too_large;
    reg [63:0] magnitude;
    reg [31:0] den, quotient, remainder;
    wire [32:0] trial = {remainder, quotient[31]} - {1'b0, den};
    wire [63:0] numerator = index[2] ? {high, wdata} : {{32{wdata[31]}}, wdata};
    wire [63:0] limit = {1'b0, den, 31'b0} + (qneg ? {32'b0, den} : 64'b0);

    assign busy = left != 0;
    assign irq = overflow && ie;
    always @* case (index)
        0: rdata = divisor;
        2: rdata = {30'b0, ie, overflow};
        3: rdata = {25'b0, irq_vector};
        4, 6: rdata = high;
        default: rdata = low;
    endcase
    always @(posedge clk) begin
        if (reset) begin
            left <= 0;
            overflow <= 0;
            ie <= 0;
            irq_vector <= 0;
        end else if (busy) begin
            if (tick) begin
                left <= left - 1'd1;
                if (left == 38) begin
                    too_large <= magnitude >= limit;
                    {remainder, quotient} <= magnitude;
                    if (magnitude >= limit) left <= 4;
                end else if (left >= 6 || (too_large && left > 1)) begin
                    remainder <= trial[32] ? {remainder[30:0], quotient[31]} : trial[31:0];
                    quotient <= {quotient[30:0], !trial[32]};
                end else if (left == 1) begin
                    high <= rneg ? -remainder : remainder;
                    if (too_large) begin
                        overflow <= 1;
                        low <= ie ? quotient : {qneg, {31{!qneg}}};
                    end else low <= qneg ? -quotient : quotient;
                end
            end
        end else if (write) case (index)
            0: divisor <= wdata;
            1, 5: begin
                left <= 38;
                qneg <= numerator[63] ^ divisor[31];
                rneg <= numerator[63];
                magnitude <= numerator[63] ? -numerator : numerator;
                den <= divisor[31] ? -divisor : divisor;
            end
            2: begin
                ie <= wdata[1];
                overflow <= overflow && wdata[0];
            end
            3: irq_vector <= wdata[6:0];
            4: high <= wdata;
            default: ;
        endcase
    end
endmodule
