// SPDX-License-Identifier: GPL-3.0-or-later
// Private BIOS file and the console share one word-addressed DE25 grant.
// Start the SH-2 only after the final file write and a cold RAM clear.
// A status reset keeps the BIOS and backup RAM.
module fes_saturn_board (
    input wire clk, reset, cpu_reset,
    input wire [12:0] pad1, pad2,
    input wire download, upload_write,
    input wire [26:0] upload_address,
    input wire [15:0] upload_data,
    output wire upload_wait, loaded, invalid_image,
    output wire read_word, write_word,
    output wire [28:0] address,
    output wire [63:0] write_data,
    output wire [7:0] mask, burst,
    input wire busy, returned,
    input wire [63:0] read_data,
    output wire [23:0] rgb,
    output wire signed [15:0] pcm_left, pcm_right,
    output wire audio_overrun,
    output wire hsync, vsync, de, ce_pix, missed, unclaimed
);
    wire ram_read, ram_write, ram_wait;
    wire [28:0] ram_address;
    wire [63:0] ram_wdata;
    wire [7:0] ram_mask;
    reg [19:0] cursor;
    reg clear_done, initialized;
    wire clearing = loaded && !clear_done && !reset;
    wire boot_wait;
    assign upload_wait = boot_wait || clearing;
    wire [63:0] ram_rdata;
    wire ram_return, wait_word;
    assign ram_wait = wait_word || clearing;
    fes_saturn_video_cache strips (
        .clk, .reset,
        .req_read(ram_read && !clearing), .req_write(ram_write || clearing),
        .req_address(clearing ? {9'h060,cursor} : ram_address),
        .stalled(wait_word), .response(ram_return), .data(ram_rdata),
        .read_word, .write_word, .address, .burst, .busy, .returned, .read_data
    );

    // RAM between BIOS and backup storage powers up blank. Odd bytes in
    // the final 64 KiB aperture are the unformatted internal backup RAM.
    assign write_data = clearing ? {64{cursor[19:13]==7'h58}} : ram_wdata;
    assign mask = clearing ? 8'hff : ram_mask;

    wire last_clear = cursor==20'hb1fff && !wait_word;
    always @(posedge clk) begin
        if (reset || !loaded) begin
            cursor <= 20'h10000;
            clear_done <= 0;
        end else if (clearing && !wait_word) begin
            if (cursor==20'hb1fff) clear_done <= 1;
            else cursor <= cursor+1'b1;
        end
    end

    // SMPC commands count microseconds on the 26.846591 MHz NTSC clock.
    reg [4:0] divider;
    wire smpc_tick = divider==26;
    always @(posedge clk) begin
        if (reset || smpc_tick) divider <= 0;
        else divider <= divider+1'b1;
    end

    // A status pulse may arrive while the DDRAM bridge is busy. Keep the
    // issuer live through the acceptance edge of a held transfer. Reads
    // already issued drain through the memory arbiters, which stay live.
    // One registered release drives the whole console. Only the local
    // clear engine remembers RAM readiness during a warm restart. Release
    // on the final accepted clear, unless the host is holding reset.
    reg reset_pending;
    wire waiting = (ram_read || ram_write) && ram_wait;
    always @(posedge clk) begin
        if (reset || !loaded) begin
            reset_pending <= 0;
            initialized <= 0;
        end else if (!initialized) begin
            reset_pending <= 0;
            initialized <= (clear_done || last_clear) && !cpu_reset;
        end else begin
            reset_pending <= (cpu_reset || reset_pending) && waiting;
            initialized <= !(cpu_reset || reset_pending) || waiting;
        end
    end

    fes_saturn_console console (
        .clk, .reset, .cpu_reset(!initialized), .tick(1'b1),
        .download, .upload_write, .upload_address, .upload_data,
        .upload_wait(boot_wait), .loaded, .invalid_image,
        .ram_read, .ram_write, .ram_address, .ram_wdata, .ram_mask,
        .ram_wait, .ram_return, .ram_rdata,
        .smpc_tick, .rtc_valid(1'b0), .dot_select(1'b0),
        .pad1, .pad2,
        .region(4'd1), .rtc_bcd(56'h19935c31235959),
        .cd_tick(1'b1), .nmi_pin(1'b1), .io_valid(unclaimed),
        .rgb, .hsync, .vsync, .de, .ce_pix, .missed,
        .wr(), .fetch(), .locked(), .addr(), .wdata(), .lanes(),
        .audio_reset(), .cd_reset(), .reset_disabled(), .status_irq(),
        .cd_complete(), .cd_request(), .cd_parameters(),
        .pc(), .insn(), .execute(), .sound(), .pcm_left, .pcm_right, .audio_overrun
    );
endmodule
