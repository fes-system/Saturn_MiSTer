// SPDX-License-Identifier: GPL-3.0-or-later
// Drive all eight physical address decoders with the same transaction.
// Only the select cone is observed. No peripheral's select masks another.
module test_decode (
    input wire clk, reset, valid, wr,
    input wire [31:0] addr, wdata,
    input wire [3:0] lanes,
    output wire [7:0] owners,
    output wire collision, changed_decode
);
    // Prove the compact latch preserves every address any device can
    // accept. The other addresses must still map outside both windows.
    // This holds for arbitrary register contents, including busy SMPC/CD.
    function automatic potential(input [31:0] a);
        potential = ({a[31:30],a[28:27]}==0) || a==32'hffff8888;
    endfunction
    wire [31:0] physical;
    fes_saturn_boot_window window (.logical(addr), .physical);
    assign changed_decode = (|owners && !potential(addr)) ||
                            (potential(addr) ? physical!=addr : potential(physical));
    fes_saturn_boot_memory memory (
        .clk, .reset, .valid, .wr, .addr, .wdata, .lanes, .selected(owners[7]));
    fes_saturn_boot_smpc controls (
        .clk, .reset, .valid, .wr, .addr, .wdata, .lanes, .selected(owners[6]));
    fes_saturn_boot_cd drive (
        .clk, .reset, .valid, .wr, .addr, .wdata, .lanes, .selected(owners[5]));
    fes_saturn_boot_vdp1 video (
        .clk, .reset, .valid, .wr, .addr, .wdata, .lanes, .selected(owners[4]));
    fes_saturn_boot_vdp2 display (
        .clk, .reset, .valid, .wr, .addr, .wdata, .lanes, .selected(owners[3]));
    fes_saturn_boot_sound scsp (
        .clk, .reset, .valid, .wr, .addr, .wdata, .lanes, .selected(owners[2]));
    fes_saturn_boot_irq interrupts (
        .clk, .reset, .valid, .wr, .addr, .wdata, .lanes, .selected(owners[1]));
    fes_saturn_boot_control control (
        .clk, .reset, .valid, .wr, .addr, .wdata, .lanes, .selected(owners[0]));
    assign collision = |(owners & (owners-8'd1));
endmodule
