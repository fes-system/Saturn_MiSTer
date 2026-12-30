// SPDX-License-Identifier: GPL-3.0-or-later
// FES Saturn: smooth horizontal colour transitions with a 1:2:1 FIR.
// Blank pixels extend the nearest active sample. Pixel enables advance all
// sidebands and the bypass path by the same amount as the filtered data.
module fes_saturn_pixels (
    input wire clk, pixel, blend,
    input wire hs, vs, hb, vb, field,
    input wire [23:0] rgb,
    output logic [23:0] colour = 0,
    output logic [4:0] control = 5'b00110
);
    logic [23:0] centre = 0, prior = 0;
    logic [4:0] flags = 5'b00110;
    logic mix = 0;
    wire active = !(hb || vb);
    wire visible = !(flags[2] || flags[1]);

    function automatic [7:0] smooth(input [7:0] a, b, c);
        logic [9:0] sum;
        begin
            sum = {2'b0,a} + {1'b0,b,1'b0} + {2'b0,c} + 10'd2;
            smooth = sum[9:2];
        end
    endfunction

    always @(posedge clk) if (pixel) begin
        flags <= {hs, vs, hb, vb, field};
        control <= flags;
        mix <= blend;
        prior <= visible ? centre : rgb;
        centre <= rgb;
        for (int i = 0; i < 24; i += 8) begin
            colour[i+:8] <= (visible && mix) ?
                smooth(prior[i+:8], centre[i+:8], active ? rgb[i+:8] : centre[i+:8]) :
                centre[i+:8];
        end
    end
endmodule
