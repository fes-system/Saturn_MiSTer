// SPDX-License-Identifier: GPL-3.0-or-later
// VDP2 manual 15.3, BKTA. Fetch the next line's RGB555 backdrop in
// horizontal blank. Master owns any request already presented to DDR.
// Single outstanding read, with response routing retained across CPU reset.
module fes_saturn_boot_backdrop (
    input wire clk, reset, stopped,
    input wire [31:0] bkta,
    input wire [15:0] mode,
    input wire [8:0] y,
    input wire hblank, pixel, supported,
    input wire cpu_read, cpu_write,
    input wire [28:0] cpu_address,
    output wire cpu_wait, cpu_return,
    output wire ram_read, ram_write,
    output wire [28:0] ram_address,
    input wire ram_wait, ram_return,
    input wire [63:0] ram_rdata,
    output wire [23:0] rgb,
    output wire de,
    output reg missed
);
    reg previous_blank, pending, granted, returning, cpu_pending, held;
    reg [17:0] word_index;
    reg [14:0] colour;
    reg [8:0] target;
    reg valid_line, primed;
    wire [8:0] next_line = y==262 ? 9'd0 : y+1'b1;
    wire prepare = !stopped && hblank && !previous_blank &&
                   (next_line < (mode[4] ? 9'd240 : 9'd224));
    wire issue = granted || (pending && !cpu_pending && !held);
    assign ram_read = issue || (cpu_read && !returning);
    assign ram_write = !issue && !returning && cpu_write;
    assign ram_address = issue ? {13'h608,word_index[17:2]} : cpu_address;
    assign cpu_wait = ram_wait || issue || returning;
    assign cpu_return = ram_return && !returning;
    wire [15:0] raw = ram_rdata[word_index[1:0]*16+:16];
    wire [14:0] bgr = {raw[6:0],raw[15:8]};
    wire ready = valid_line && target==y;
    assign de = pixel && supported && !stopped && primed;
    assign rgb = mode[15] && ready ?
        {colour[4:0],colour[4:2],colour[9:5],colour[9:7],colour[14:10],colour[14:12]} : 24'd0;

    always @(posedge clk) begin
        if (reset) begin
            primed <= 0;
            previous_blank <= 0;
            pending <= 0;
            granted <= 0;
            returning <= 0;
            cpu_pending <= 0;
            held <= 0;
            valid_line <= 0;
            missed <= 0;
            colour <= 0;
            target <= 0;
            word_index <= 0;
        end else begin
            previous_blank <= hblank;
            held <= !issue && !returning && (cpu_read || cpu_write) && ram_wait;
            if (cpu_read && !cpu_wait) cpu_pending <= 1;
            if (cpu_return) cpu_pending <= 0;
            if (prepare && next_line==0) primed <= 1;
            if (prepare && !pending && !returning) begin
                pending <= 1;
                target <= next_line;
                valid_line <= 0;
                word_index <= bkta[17:0] + (bkta[31] ? {9'd0,next_line} : 18'd0);
            end
            if (issue) begin
                granted <= ram_wait;
                if (!ram_wait) begin
                    pending <= 0;
                    returning <= 1;
                end
            end
            if (returning && ram_return) begin
                returning <= 0;
                colour <= bgr;
                valid_line <= !stopped && hblank;
            end
            if (de && mode[15] && !ready) missed <= 1;
            if (stopped) begin
                primed <= 0;
                valid_line <= 0;
                missed <= 0;
                if (!issue) pending <= 0;
            end
        end
    end
endmodule
