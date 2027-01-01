// SPDX-License-Identifier: GPL-3.0-or-later
module test_capture (
    input wire clk, machine_clk, reset,
    input wire [15:0] mode,
    input wire [31:0] bkta,
    input wire ram_wait, ram_return, cpu_read, cpu_write,
    input wire [63:0] ram_rdata,
    output wire [28:0] ram_address,
    output wire ram_read, ram_write, cpu_wait, cpu_return, missed,
    output wire line_we, frame_done,
    output wire [9:0] line_y, frame_width, frame_height,
    output wire [6:0] line_beat,
    output wire [127:0] line_data
);
    wire [8:0] y;
    wire hblank, pixel, supported, ce_pix, de;
    wire [23:0] rgb;
    fes_saturn_boot_raster timing (
        .clk, .reset, .tick(1'b1), .mode, .x(), .y, .hblank, .vblank(), .hsync(), .vsync(),
        .pixel, .supported, .ce_pix
    );
    fes_saturn_boot_backdrop scan (
        .clk, .reset, .stopped(reset), .bkta, .mode, .y, .hblank, .pixel,
        .supported, .cpu_read, .cpu_write, .cpu_address(29'h06000001),
        .cpu_wait, .cpu_return, .ram_read, .ram_write, .ram_address,
        .ram_wait, .ram_return, .ram_rdata, .rgb, .de, .missed
    );
    fes_mister_capture capture (
        .clk_vid(clk), .ce_pix, .vga_de(de), .vga_r(rgb[23:16]),
        .vga_g(rgb[15:8]), .vga_b(rgb[7:0]), .vga_f1(1'b0),
        .machine_clk, .reset, .line_we, .line_y, .line_beat, .line_data,
        .frame_done, .frame_width, .frame_height, .frame_beats(),
        .frame_interlaced(), .frame_field(), .picture_valid(),
        .picture_width(), .picture_height()
    );
endmodule
