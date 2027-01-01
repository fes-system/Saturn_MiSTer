// SPDX-License-Identifier: GPL-3.0-or-later
// Delay memory format for the SCSP effects processor. Normal values
// omit the first bit different from the sign bit. The smallest bin
// uses all eleven explicit bits and no implicit magnitude bit.
module fes_saturn_boot_fx_codec (
    input wire linear,
    input wire [23:0] source,
    output wire [15:0] stored,
    input wire [15:0] fetched,
    output wire signed [23:0] decoded
);
    function automatic [3:0] leading(input [11:0] significant);
        casez (significant)
            12'b1???????????: leading=0;
            12'b01??????????: leading=1;
            12'b001?????????: leading=2;
            12'b0001????????: leading=3;
            12'b00001???????: leading=4;
            12'b000001??????: leading=5;
            12'b0000001?????: leading=6;
            12'b00000001????: leading=7;
            12'b000000001???: leading=8;
            12'b0000000001??: leading=9;
            12'b00000000001?: leading=10;
            12'b000000000001: leading=11;
            default: leading=12;
        endcase
    endfunction
    wire [3:0] scale = leading(source[22:11] ^ {12{source[23]}});
    wire [22:0] norm = source[22:0] << (scale>11 ? 4'd11 : scale);
    assign stored = linear ? source[23:8] : {source[23],scale,norm[21:11]};
    wire sign = fetched[15];
    wire [3:0] exponent = fetched[14:11];
    wire signed [23:0] full = {sign,sign ^ (exponent<12),fetched[10:0],11'd0};
    wire signed [23:0] raw = {fetched,8'd0};
    assign decoded = linear ? raw : full >>> (exponent>11 ? 4'd11 : exponent);
endmodule
