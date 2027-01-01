// SPDX-License-Identifier: GPL-3.0-or-later
// Drive the DE25 shell's actual capture block from the CPU boot harness.
// The simulation has one clock for both domains. Transport and HDMI output
// are board tests. The monitor reports geometry and non-black beats only.
module test_boot_capture (
    input wire clk, reset, cpu_reset, tick,
    input wire download, upload_write,
    input wire [26:0] upload_address,
    input wire [15:0] upload_data,
    output wire upload_wait, loaded, invalid_image,
    output wire ram_read, ram_write,
    output wire [28:0] ram_address,
    output wire [63:0] ram_wdata,
    output wire [7:0] ram_mask,
    input wire ram_wait, ram_return,
    input wire [63:0] ram_rdata,
    output wire io_valid, wr, fetch, locked,
    output wire [31:0] addr, wdata,
    output wire [3:0] lanes,
    input wire smpc_tick, rtc_valid, dot_select,
    input wire [12:0] pad1, pad2,
    output wire audio_reset, cd_reset,
    input wire [3:0] region,
    input wire [55:0] rtc_bcd,
    output wire reset_disabled, status_irq,
    input wire cd_tick,
    output wire cd_complete, cd_request,
    output wire [63:0] cd_parameters,
    input wire nmi_pin,
    output wire [31:0] pc,
    output wire [15:0] insn,
    output wire execute, sound,
    output wire [23:0] rgb,
    output wire hsync, vsync, de, ce_pix, missed,
    output reg [31:0] captured_frames, visible_frames,
    output wire line_we, frame_done,
    output wire [9:0] line_y, frame_width, frame_height,
    output wire [6:0] line_beat,
    output wire [127:0] line_data
);
    wire signed [15:0] pcm_left, pcm_right;
    wire audio_overrun;
    fes_saturn_console machine (.*);
    wire clear = reset || cpu_reset || !loaded;
    fes_mister_capture capture (
        .clk_vid(clk), .ce_pix, .vga_de(de), .vga_r(rgb[23:16]),
        .vga_g(rgb[15:8]), .vga_b(rgb[7:0]), .vga_f1(1'b0),
        .machine_clk(clk), .reset(clear), .line_we, .line_y, .line_beat,
        .line_data, .frame_done, .frame_width, .frame_height, .frame_beats(),
        .frame_interlaced(), .frame_field(), .picture_valid(),
        .picture_width(), .picture_height()
    );
    reg painted;
    always @(posedge clk) begin
        if (clear) begin
            captured_frames <= 0;
            visible_frames <= 0;
            painted <= 0;
        end else if (frame_done) begin
            captured_frames <= captured_frames + 1'b1;
            if (painted || (line_we && |line_data)) visible_frames <= visible_frames + 1'b1;
            painted <= 0;
        end else if (line_we && |line_data) painted <= 1;
    end
endmodule
