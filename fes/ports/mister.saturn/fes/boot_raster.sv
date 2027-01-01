// SPDX-License-Identifier: GPL-3.0-or-later
// VDP2 TVMD normal NTSC, non-interlaced. Tick at the Saturn master
// clock (four clocks per dot). Start both coordinates at active origin.
// Sample geometry at frame wrap so TVMD changes cannot truncate a frame.
module fes_saturn_boot_raster (
    input wire clk, reset, tick,
    input wire [15:0] mode,
    output reg [8:0] x, y,
    output wire hsync, vsync, hblank, vblank, pixel, supported, ce_pix
);
    reg [1:0] phase;
    reg wide, tall, normal;
    wire [8:0] last = wide ? 9'd454 : 9'd426;
    assign hblank = x >= (wide ? 9'd352 : 9'd320);
    assign vblank = y >= (tall ? 9'd240 : 9'd224);
    // Separate active-high sync inside the porches, including during blank lines.
    wire [8:0] sync_start = wide ? 9'd370 : 9'd338;
    assign hsync = x >= sync_start && x < sync_start + 9'd32;
    assign vsync = y >= 9'd244 && y < 9'd247;
    assign supported = normal;
    assign ce_pix = tick && phase==3 && !reset;
    assign pixel = ce_pix && normal && !hblank && !vblank;

    always @(posedge clk) begin
        if (reset) begin
            x <= 0;
            y <= 0;
            phase <= 0;
            wide <= 0;
            tall <= 0;
            normal <= 1;
        end else if (tick) begin
            phase <= phase + 1'b1;
            if (phase==3) begin
                if (x != last) x <= x + 1'b1;
                else begin
                    x <= 0;
                    if (y != 262) y <= y + 1'b1;
                    else begin
                        y <= 0;
                        wide <= mode[0];
                        tall <= mode[4];
                        normal <= mode[7:6]==0 && !mode[5] && mode[2:1]==0;
                    end
                end
            end
        end
    end
endmodule
