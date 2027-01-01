// SPDX-License-Identifier: GPL-3.0-or-later
// NTSC 320-dot timing. One clock for the master, video and DDRAM port.
// The DE25 shell generates the IOPLL from these parameters.
module pll_0002 (
    input wire refclk,
    input wire rst,
    output wire outclk_0,
    output wire locked
);
    altera_pll #(
        .reference_clock_frequency("50.0 MHz"),
        .number_of_clocks(1),
        .output_clock_frequency0("26.846591 MHz"),
        .phase_shift0("0 ps"),
        .duty_cycle0(50)
    ) clock_source (
        .refclk(refclk), .rst(rst), .outclk(outclk_0), .locked(locked),
        .fboutclk(), .fbclk(1'b0)
    );
endmodule
