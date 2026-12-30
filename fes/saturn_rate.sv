// SPDX-License-Identifier: GPL-3.0-or-later
// FES Saturn: emit floor(n * RATE / source_hz) pulses after n enabled
// input ticks. All supported source rates fit in 26 bits. The extra bit
// carries the sum across a tick even at the 57 MHz dot-clock setting.
module fes_saturn_rate #(
    parameter logic [25:0] RATE = 26'd4000000
) (
    input  wire        clk,
    input  wire        tick,
    input  wire [25:0] source_hz,
    output wire        enable
);
    logic [25:0] phase = '0;
    wire [26:0] total = {1'b0, phase} + {1'b0, RATE};
    wire [26:0] residue = total - {1'b0, source_hz};
    // A region change can lower the modulus. Retain the accumulated
    // credit across the switch and drain it at most once per source tick.
    assign enable = tick && source_hz != 0 && !residue[26];
    always @(posedge clk) begin
        if (tick && source_hz != 0)
            phase <= enable ? residue[25:0] : total[25:0];
    end
endmodule
