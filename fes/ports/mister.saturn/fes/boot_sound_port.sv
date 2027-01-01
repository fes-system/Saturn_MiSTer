// SPDX-License-Identifier: GPL-3.0-or-later
// Sound CPU and SH-2 share the same 512 KiB backing store. One request
// at a time reaches the existing video arbiter. The owner cannot change
// during a stall or until the reply to its read arrives.
module fes_saturn_sound_port (
    input wire clk, reset,
    input wire main_read, main_write,
    input wire [28:0] main_address,
    input wire [63:0] main_data,
    input wire [7:0] main_mask,
    output wire main_wait, main_return,
    input wire request, wr,
    input wire [18:1] addr,
    input wire [15:0] wdata,
    input wire [1:0] lanes,
    output wire done,
    output wire [15:0] rdata,
    output wire read_word, write_word,
    output wire [28:0] address,
    output wire [63:0] data,
    output wire [7:0] mask,
    input wire wait_word, response,
    input wire [63:0] result
);
    reg held, other, pending, prefer;
    wire primary = main_read || main_write;
    wire audio = held ? other : request && (prefer || !primary);
    wire issue = !pending && !reset;
    wire active = issue && (primary || request);
    assign main_wait = !issue || audio || wait_word;
    assign main_return = pending && !other && response;
    assign done = (pending && other && response) || (issue && audio && wr && !wait_word);

    assign read_word = issue && (audio ? !wr : main_read);
    assign write_word = issue && (audio ? wr : main_write);
    assign address = audio ? {13'h60a,addr[18:3]} : main_address;
    // Lowest address first in DDR. The 68000 uses big-endian lane order.
    assign data = audio ? {4{wdata[7:0],wdata[15:8]}} : main_data;
    assign mask = audio ? ( {6'b0,lanes[0],lanes[1]} << {addr[2:1],1'b0} ) : main_mask;
    wire [15:0] pair = result[addr[2:1]*16+:16];
    assign rdata = {pair[7:0],pair[15:8]};

    always @(posedge clk) begin
        if (reset) begin
            held <= 0;
            other <= 0;
            pending <= 0;
            prefer <= 0;
        end else begin
            if (active) begin
                held <= wait_word;
                other <= audio;
                if (!wait_word) begin
                    prefer <= !audio;
                    pending <= read_word;
                end
            end
            if (pending && response) pending <= 0;
        end
    end
endmodule
