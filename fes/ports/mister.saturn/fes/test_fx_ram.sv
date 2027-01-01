// SPDX-License-Identifier: GPL-3.0-or-later
// Track two independently chosen words through stores, zeroing and
// consecutive writes. The reference has no physical write delay.
module test_fx_ram #(
    parameter integer WIDTH=7, BITS=32
) (
    input wire clk, reset, store,
    input wire [WIDTH-1:0] address,
    input wire [BITS-1:0] value
);
    (* anyconst *) reg [WIDTH-1:0] row, index;
    wire [BITS-1:0] q, host;
    fes_saturn_fx_ram #(.WIDTH(WIDTH),.BITS(BITS)) dut (.*);
    reg [BITS-1:0] dsp, cpu;
    reg checked = 0;
    reg wrote, again;
    initial assume(reset);
    always @(posedge clk) begin
        checked <= 1;
        if (checked) begin
            assert(q==dsp);
            assert(host==cpu);
        end
        if (reset) begin
            dsp <= 0;
            cpu <= 0;
            wrote <= 0;
            again <= 0;
        end else begin
            wrote <= store && address==row;
            again <= wrote && store && address==row && value!=dsp;
            if (store && address==row) dsp <= value;
            if (store && address==index) cpu <= value;
        end
        cover(checked && wrote && row!=index && q!=0 && host!=0 && host!=q);
        cover(checked && again && row==index && host!=0 && q==host);
        cover(checked && again && reset && q!=0);
    end
endmodule

// Both addresses change freely here. Merge a partial store into a
// logical word, independent of the write buffer used by the DUT.
module test_fx_lanes #(
    parameter integer WIDTH=7
) (
    input wire clk, reset,
    input wire [WIDTH-1:0] destination, row,
    input wire [3:0] enable,
    input wire [31:0] data
);
    (* anyconst *) reg [WIDTH-1:0] watched;
    wire [31:0] q, host;
    fes_saturn_fx_bank #(.WIDTH(WIDTH)) dut (.*);
    reg [31:0] reference;
    reg checked = 0;
    reg [3:0] written;
    initial assume(reset);
    always @(posedge clk) begin
        checked <= 1;
        if (checked && watched==row) assert(q==reference);
        if (checked && watched==destination) assert(host==reference);
        if (reset) begin
            reference <= 0;
            written <= 0;
        end else if (watched==destination) begin
            for (integer n=0;n<4;n=n+1)
                if (enable[n]) reference[n*8+:8] <= data[n*8+:8];
            written <= written | enable;
        end
        cover(checked && written==4'b1010 && watched==destination &&
              watched==row && enable==4'b0101 && q!=0);
    end
endmodule
