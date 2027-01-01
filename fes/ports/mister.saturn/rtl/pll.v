// SPDX-License-Identifier: GPL-3.0-or-later
// MHz and divider specification for the DE25 shell's clock planner.
module pll (
    input wire refclk,
    input wire rst,
    output wire outclk_0,
    output wire locked
);
    pll_0002 clock_source (.refclk(refclk), .rst(rst), .outclk_0(outclk_0), .locked(locked));
endmodule
