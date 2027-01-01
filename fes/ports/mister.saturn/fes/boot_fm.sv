// SPDX-License-Identifier: GPL-3.0-or-later
// SCSP sound stack and address modulation. ST-077-R2 ch. 4, figs.
// 4.30-4.41. X and Y are signed slot results from the 64-word ring.
// Delay the visible write by four more slots so offsets 28..59 select
// the most recent available generation, including feedback to self.
module fes_saturn_boot_fm (
    input wire clk, reset,
    input wire [4:0] index,
    input wire [3:0] write,
    input wire [31:0] payload,
    output reg [31:0] result,
    input wire configure,
    input wire [4:0] number,
    input wire inhibit,
    input wire step,
    input wire [15:0] signal_in, modulation,
    output wire busy,
    output wire signed [10:0] displacement
);
    reg [31:0] preserve;
    reg [5:0] pointer;
    reg [63:0] known;
    reg [15:0] samples [0:63];
    // Each outstanding slot owns its sample until the stack pointer
    // revisits the same low bits four accepted steps later. On that
    // edge commit the old entry and reuse its space for the new slot.
    (* ramstyle = "logic" *) reg [15:0] delayed [0:3];
    reg [3:0] enabled;
    wire [1:0] slot = pointer[1:0];
    wire [5:0] destination = pointer-6'd4;
    wire [5:0] even = {index,1'b0};
    wire [5:0] odd = {index,1'b1};
    wire [15:0] first = known[even] ? samples[even] : 0;
    wire [15:0] second = known[odd] ? samples[odd] : 0;
    wire [5:0] x = pointer+modulation[11:6];
    wire [5:0] y = pointer+modulation[5:0];
    wire signed [15:0] sx = known[x] ? samples[x] : 16'd0;
    wire signed [15:0] sy = known[y] ? samples[y] : 16'd0;
    wire signed [16:0] total = {sx[15],sx}+{sy[15],sy};
    wire [3:0] depth = modulation[15:12];
    // Table 4.17. Levels 0..4 produce no shift. Each subsequent step
    // doubles the range. Only ten magnitude bits reach the phase adder.
    wire signed [15:0] scaled = $signed(total[16:1]) >>> ~depth;
    wire [9:0] remainder = scaled[9:0];
    assign displacement = depth<5 || remainder==0 ? 11'sd0 : {scaled[15],remainder};
    assign busy = |write;
    always @(posedge clk) begin
        result <= {first,second};
        if (reset) begin
            preserve <= 0;
            pointer <= 0;
            known <= 0;
            enabled <= 0;
        end else begin
            if (configure) preserve[number] <= inhibit;
            if (busy) begin
                if (|write[3:2]) begin
                    samples[even] <= {write[3] ? payload[31:24] : first[15:8],
                                      write[2] ? payload[23:16] : first[7:0]};
                    known[even] <= 1;
                end
                if (|write[1:0]) begin
                    samples[odd] <= {write[1] ? payload[15:8] : second[15:8],
                                     write[0] ? payload[7:0] : second[7:0]};
                    known[odd] <= 1;
                end
            end else if (step) begin
                if (enabled[slot]) begin
                    samples[destination] <= delayed[slot];
                    known[destination] <= 1;
                end
                pointer <= pointer+1'b1;
                enabled[slot] <= !preserve[pointer[4:0]];
                delayed[slot] <= signal_in;
            end
        end
    end
endmodule
