// SPDX-License-Identifier: GPL-3.0-or-later
// Simulation boundary for the primary SH-2. Expose the first transaction
// outside the boot ROM rather than inventing responses for other devices.
module fes_saturn_boot_probe(
    input wire clk, reset,
    output wire [18:1] word_address,
    output wire read_word,
    input wire busy,
    input wire [15:0] word_data,
    output wire outside, wr, execute,
    output wire [31:0] addr, pc,
    output wire [15:0] insn
);
    wire valid, selected, ready;
    wire [31:0] rdata;
    wire [3:0] lanes;
    assign outside = valid && !selected;
    fes_sh7604 master (
        .clk, .reset, .manual_reset(1'b0), .tick(1'b1),
        .valid, .wr, .addr, .lanes, .ready, .rdata,
        .external_accept(), .external_level(4'd0), .external_vector(7'd0), .nmi_pin(1'b1),
        .dreq(2'd0), .serial_rx(1'b1), .serial_clock_in(1'b1),
        .capture_in(1'b0), .external_clock(1'b0),
        .pc, .insn, .execute
    );
    fes_saturn_boot_rom boot (
        .clk, .reset, .valid, .wr, .addr, .lanes, .selected,
        .ready, .rdata, .read_word, .word_address, .busy, .word_data
    );
endmodule
