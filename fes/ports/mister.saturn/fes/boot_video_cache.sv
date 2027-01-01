// SPDX-License-Identifier: GPL-3.0-or-later
// VDP1 texture and VDP2 plane reads share DDRAM with the SH-2. Retain
// aligned strips to amortise the HPS bridge latency over adjacent dots and
// tile rows. Keep independent 32-byte lines for SH-2 refills and SCU
// copies. Four beats match the DDRAM bridge's own read-ahead width.
// Every write goes through this port, including the cold clear.
// Invalidate on an accepted store, independent of byte enables.
module fes_saturn_video_cache (
    input wire clk, reset,
    input wire req_read, req_write,
    input wire [28:0] req_address,
    output wire stalled, response,
    output wire [63:0] data,
    output wire read_word, write_word,
    output wire [28:0] address,
    output wire [7:0] burst,
    input wire busy, returned,
    input wire [63:0] read_data
);
    wire video = req_address[28:16]==13'h608 || req_address[28:16]==13'h606;
    wire [5:0] tag = {req_address[17],req_address[15:11]};
    wire [7:0] slot = req_address[10:3] ^ {1'b0,tag,1'b0};
    // BIOS and low/high work RAM have no writers outside this port.
    // Sound, backup and video storage never select a processor line.
    wire work = req_address[28:16]==13'h600 || req_address[28:17]==12'h301 ||
                req_address[28:17]==12'h302;
    wire [9:0] work_tag = req_address[18:9];
    wire [6:0] index = req_address[8:2] ^ work_tag[6:0] ^ {4'd0,work_tag[9:7]};
    reg [127:0] present;
    (* ramstyle = "MLAB" *) reg [9:0] work_tags [0:127];
    reg [63:0] work_words [0:511];
    reg [255:0] valid;
    (* ramstyle = "MLAB" *) reg [5:0] tags [0:255];
    reg [63:0] words [0:2047];
    reg [63:0] cached, requested, work_data;
    reg filling, local_return, short_line, local_work;
    reg [7:0] fill_slot;
    reg [9:0] fill_tag;
    reg [2:0] beat, wanted;
    wire video_hit = video && valid[slot] && tags[slot]==tag;
    wire work_hit = work && present[index] && work_tags[index]==work_tag;
    wire hit = req_read && (video_hit || work_hit);
    // Both refills end at beat seven. Starting a work line at beat four
    // keeps the line size out of the response path back to every client.
    // Its RAM uses the low two beat bits, so the first word is still zero.
    wire last = beat==3'd7;
    wire blocked = filling || local_return;
    assign stalled = blocked || (!hit && busy);
    assign read_word = req_read && !blocked && !hit;
    assign write_word = req_write && !blocked;
    assign burst = read_word && video ? 8'd8 : read_word && work ? 8'd4 : 8'd1;
    assign address = read_word && video ? {req_address[28:3],3'b0} :
                     read_word && work ? {req_address[28:2],2'b0} : req_address;
    // Do not release the internal read port until the last beat. In
    // particular, a gap in DOUT_READY cannot expose a partially filled line.
    assign response = local_return || (returned && (!filling || last));
    assign data = local_return ? (local_work ? work_data : cached) :
                  filling && wanted!=beat ? requested : read_data;

    always @(posedge clk) begin
        cached <= words[{slot,req_address[2:0]}];
        work_data <= work_words[{index,req_address[1:0]}];
        if (filling && returned && !short_line) words[{fill_slot,beat}] <= read_data;
        if (filling && returned && short_line) work_words[{fill_slot[6:0],beat[1:0]}] <= read_data;
    end
    always @(posedge clk) begin
        if (reset) begin
            valid <= 0;
            present <= 0;
            short_line <= 0;
            local_work <= 0;
            filling <= 0;
            local_return <= 0;
            beat <= 0;
            wanted <= 0;
            fill_slot <= 0;
            fill_tag <= 0;
            requested <= 0;
        end else begin
            local_return <= hit && !blocked;
            local_work <= work;
            if (write_word && !busy && video && tags[slot]==tag) valid[slot] <= 0;
            if (write_word && !busy && work && work_tags[index]==work_tag) present[index] <= 0;
            if (read_word && !busy && (video || work)) begin
                // Invalidate on acceptance. Keep the uncommitted tag beside
                // the fill slot so the request path need not write either
                // directory. The request address may change between beats.
                if (work) present[index] <= 0;
                else valid[slot] <= 0;
                filling <= 1;
                short_line <= work;
                fill_slot <= work ? {1'b0,index} : slot;
                fill_tag <= work ? work_tag : {4'd0,tag};
                wanted <= {work || req_address[2],req_address[1:0]};
                beat <= {work,2'b00};
            end
            if (filling && returned) begin
                if (beat==wanted) requested <= read_data;
                beat <= beat+1'b1;
                if (last) begin
                    // Publish the tag and validity with the last word.
                    if (short_line) begin
                        work_tags[fill_slot[6:0]] <= fill_tag;
                        present[fill_slot[6:0]] <= 1;
                    end else begin
                        tags[fill_slot] <= fill_tag[5:0];
                        valid[fill_slot] <= 1;
                    end
                    filling <= 0;
                end
            end
        end
    end
endmodule
