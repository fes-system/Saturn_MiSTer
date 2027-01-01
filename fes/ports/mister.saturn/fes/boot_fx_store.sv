// SPDX-License-Identifier: GPL-3.0-or-later
// The CPU and the DSP have independent read addresses. A store enters
// the forwarding register on its logical write edge. On the next edge
// both copies absorb it. Neither reader ever observes a physical RAM
// collision, including back-to-back writes to the same address.
module fes_saturn_fx_ram #(
    parameter integer WIDTH=7, BITS=32
) (
    input wire clk, reset, store,
    input wire [WIDTH-1:0] address, row, index,
    input wire [BITS-1:0] value,
    output wire [BITS-1:0] q, host
);
    localparam integer ROWS = 1<<WIDTH;
    reg [ROWS-1:0] present;
    reg pending;
    reg [WIDTH-1:0] target;
    reg [BITS-1:0] word;
    always @(posedge clk) begin
        if (reset) begin
            present <= 0;
            pending <= 0;
        end else begin
            pending <= store;
            if (store) begin
                present[address] <= 1;
                target <= address;
                word <= value;
            end
        end
    end
    (* ramstyle = "MLAB, no_rw_check" *) reg [BITS-1:0] dsp_view [0:ROWS-1];
    (* ramstyle = "MLAB, no_rw_check" *) reg [BITS-1:0] cpu_view [0:ROWS-1];
    always @(posedge clk) begin
        if (pending) begin
            dsp_view[target] <= word;
            cpu_view[target] <= word;
        end
    end
    assign q = pending && target==row ? word : present[row] ? dsp_view[row] : {BITS{1'b0}};
    assign host = pending && target==index ? word : present[index] ? cpu_view[index] : {BITS{1'b0}};
endmodule

// Even and odd 32-bit registers form one DSP instruction. Byte stores
// to an uninitialised word clear its other lanes.
module fes_saturn_fx_bank #(
    parameter integer WIDTH=7
) (
    input wire clk, reset,
    input wire [WIDTH-1:0] row, destination,
    input wire [3:0] enable,
    input wire [31:0] data,
    output wire [31:0] q,
    output wire [31:0] host
);
    wire [31:0] merged;
    for (genvar n=0;n<4;n++) begin : octet
        assign merged[n*8+:8] = enable[n] ? data[n*8+:8] : host[n*8+:8];
    end
    fes_saturn_fx_ram #(.WIDTH(WIDTH)) words (
        .clk, .reset, .store(|enable), .address(destination), .row, .index(destination),
        .value(merged), .q, .host
    );
endmodule

module fes_saturn_boot_fx_store (
    input wire clk, reset,
    input wire [9:0] index,
    input wire [3:0] enable,
    input wire [31:0] data,
    input wire [6:0] pc,
    output wire [31:0] host,
    output wire [63:0] op,
    output wire [12:0] coefficient,
    output wire [15:0] base,
    input wire [3:0] effect,
    output wire [7:0] output_level
);
    wire [31:0] host_gains, host_offsets;
    wire [63:0] echo;
    for (genvar part=0;part<2;part++) begin : mprog
        localparam bit BANK=part!=0;
        localparam integer LSB=(1-part)*32;
        wire [3:0] strobes = index[9:8]==2 && index[0]==BANK ? enable : 4'd0;
        fes_saturn_fx_bank #(.WIDTH(7)) half (
            .clk, .reset, .row(pc), .destination(index[7:1]),
            .enable(strobes), .data, .q(op[LSB+:32]), .host(echo[LSB+:32])
        );
    end
    wire [31:0] gains, offsets;
    fes_saturn_fx_bank #(.WIDTH(5)) coef (
        .clk, .reset, .row(op[14:10]), .destination(index[4:0]),
        .enable(index[9:5]==5'h0e ? enable : 4'd0), .data, .q(gains), .host(host_gains)
    );
    fes_saturn_fx_bank #(.WIDTH(4)) madrs (
        .clk, .reset, .row(op[6:3]), .destination(index[3:0]),
        .enable(index[9:4]==6'h1e ? enable : 4'd0), .data, .q(offsets), .host(host_offsets)
    );
    assign host = index[9:8]==2 ? (index[0] ? echo[31:0] : echo[63:32]) :
                  index[9:5]==5'h0e ? host_gains : host_offsets;
    assign coefficient = op[9] ? gains[15:3] : gains[31:19];
    assign base = op[2] ? offsets[15:0] : offsets[31:16];

    // Slots 0..15 control the mix level and pan of EFREG 0..15.
    (* ramstyle = "MLAB" *) reg [7:0] volume [0:15];
    reg [15:0] valid;
    always @(posedge clk) begin
        if (reset) valid <= 0;
        else if (index[9:7]==0 && index[2:0]==5 && enable[0]) begin
            volume[index[6:3]] <= data[7:0];
            valid[index[6:3]] <= 1;
        end
    end
    assign output_level = valid[effect] ? volume[effect] : 8'd0;
endmodule
