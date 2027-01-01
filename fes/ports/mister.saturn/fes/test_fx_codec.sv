// SPDX-License-Identifier: GPL-3.0-or-later
// Independent quantisation bins for every signed 24-bit input and
// every 16-bit delay word, including negative values and zero.
module test_fx_codec (
    input wire [23:0] amplitude,
    input wire [15:0] cell_value,
    input wire linear
);
    wire [15:0] packed_value, roundtrip;
    wire signed [23:0] unpacked_value, quantized;
    fes_saturn_boot_fx_codec encode (
        .linear, .source(amplitude), .stored(packed_value),
        .fetched(cell_value), .decoded(unpacked_value)
    );
    fes_saturn_boot_fx_codec decode (
        .linear, .source(unpacked_value), .stored(roundtrip),
        .fetched(packed_value), .decoded(quantized)
    );
    wire [22:0] magnitude=amplitude[23] ? ~amplitude[22:0] : amplitude[22:0];
    reg [23:0] dropped;
    always @* begin
        dropped=0;
        for (integer n=0;n<11;n=n+1)
            if (magnitude>=(23'd4096<<n)) dropped=(24'd2<<n)-1;
        if (linear) dropped=255;
        assert(quantized==(amplitude&~dropped));
        assert(packed_value[15]==amplitude[23]);
        if (linear) begin
            assert(packed_value==amplitude[23:8]);
            assert(unpacked_value=={cell_value,8'b0});
        end else begin
            assert(packed_value[14:11]<=12);
            if (magnitude<2048) assert(packed_value[14:11]==12);
            if (magnitude>=4194304) assert(packed_value[14:11]==0);
        end
        if (linear || cell_value[14:11]<=12) assert(roundtrip==cell_value);
    end
endmodule
