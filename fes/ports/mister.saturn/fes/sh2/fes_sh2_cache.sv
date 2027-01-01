// SPDX-License-Identifier: GPL-3.0-or-later
// SH7604 unified 4 KiB cache. The requesting master holds all inputs until
// completion. The external port has the same contract, including on fills.
module fes_sh2_cache(
    input  wire clk, reset, purge,
    input  wire [1:0] tag_way,
    input  wire two_way, no_data_fill, no_code_fill, enable,
    input  wire valid, wr, fetch, tas_read,
    input  wire [31:0] addr, wdata,
    input  wire [3:0] lanes,
    output wire ready,
    output wire [31:0] rdata,
    output wire bus_valid, bus_wr,
    output wire [31:0] bus_addr, bus_wdata,
    output wire [3:0] bus_lanes,
    input  wire bus_ready,
    input  wire [31:0] bus_rdata
);
    localparam [1:0] IDLE = 0, LOOKUP = 1, FILL = 2;
    reg [1:0] phase, beat, replace_way;
    wire [5:0] row = addr[9:4];
    wire [18:0] tag = addr[28:10];
    wire [2:0] region = addr[31:29];
    // A cached semaphore can be stale. TAS.B takes its read straight
    // to the locked bus without touching the tags or allocating a line.
    // The following write still updates a matching entry (section 8.4.4).
    wire cacheable = region == 0 && enable && !tas_read;
    wire evict = region == 2;
    wire tags = region == 3;
    wire scratch = region == 6;
    wire local_access = scratch || tags || evict;
    wire lookup = local_access || cacheable;
    wire disabled = fetch ? no_code_fill : no_data_fill;
    wire [3:0] hits, present;
    wire [18:0] tag_read [0:3];
    wire [31:0] data_read [0:3];
    wire hit = |hits;
    wire [1:0] hit_way = {hits[3] || hits[2], hits[3] || hits[1]};
    wire [1:0] read_way = scratch ? addr[11:10] : tags ? tag_way : hit_way;
    wire needs_fill = cacheable && !wr && !hit && !disabled;
    wire downstream = (phase == IDLE && !lookup) ||
                      (phase == LOOKUP && cacheable && (wr || (!hit && disabled)));
    wire last = phase == FILL && beat == 0;
    wire local_done = phase == LOOKUP && (local_access || (hit && !wr));
    assign ready = valid && (local_done || ((last || downstream) && bus_ready));
    assign bus_valid = valid && (downstream || phase == FILL);
    assign bus_wr = wr;
    assign bus_wdata = wdata;
    assign bus_lanes = phase == FILL ? 4'b1111 : lanes;
    assign bus_addr = phase == FILL ? {addr[31:4], addr[3:2] + beat, 2'b00} : addr;

    // Each bit records the relative age of a pair of ways. Resetting the
    // history makes 3, 2, 1, 0 the initial victim order. In RAM mode the
    // comparison of ways 2 and 3 alone determines the victim.
    function automatic [5:0] touch(input [5:0] age, input [1:0] way);
        case (way)
            0: touch = age & 6'b000111;
            1: touch = (age & 6'b011001) | 6'b100000;
            2: touch = (age & 6'b101010) | 6'b010100;
            3: touch = age | 6'b001011;
        endcase
    endfunction
    // FES Saturn: use small memories for replacement state and tags.
    // Keep the 256-word data ways in dedicated block RAM.
    (* ramstyle = "MLAB" *) reg [5:0] ages [0:63];
    reg [63:0] initialized;
    reg [5:0] age_q;
    wire [5:0] age = initialized[row] ? age_q : 6'b0;
    wire [1:0] victim = two_way ? {1'b1, !age[0]} :
                        (&age[5:3]) ? 0 :
                        (!age[5] && (&age[2:1])) ? 1 :
                        (!age[4] && !age[2] && age[0]) ? 2 : 3;

    assign rdata = !local_done ? bus_rdata : tags ?
                   {3'b0, tag_read[tag_way], age, 1'b0, present[tag_way], 2'b0} :
                   evict ? 0 : data_read[read_way];

    wire commit_fill = last && valid && bus_ready;
    wire write_tag = tags && wr && ready;
    wire update = commit_fill || (ready && cacheable && hit) || write_tag;
    wire [1:0] use_way = commit_fill ? replace_way : hit_way;
    always @(posedge clk) begin
        age_q <= ages[row];
        if (reset || purge) initialized <= 0;
        else if (update) begin
            initialized[row] <= 1;
            ages[row] <= write_tag ? wdata[9:4] : touch(age, use_way);
        end
        if (reset) phase <= IDLE;
        else case (phase)
            IDLE: if (valid && lookup) phase <= LOOKUP;
            LOOKUP: if (needs_fill) begin
                replace_way <= victim;
                // Start after the requested longword. Return it on beat 4.
                beat <= 1;
                phase <= FILL;
            end else if (ready) phase <= IDLE;
            FILL: if (valid && bus_ready) begin
                beat <= beat + 1'd1;
                if (last) phase <= IDLE;
            end
            default: phase <= IDLE;
        endcase
    end

    wire [31:0] data_in = phase == FILL ? bus_rdata : wdata;
    wire [7:0] word_addr = bus_addr[9:2];
    wire [31:0] mask = {{8{lanes[3]}}, {8{lanes[2]}}, {8{lanes[1]}}, {8{lanes[0]}}};
    for (genvar bank = 0; bank < 4; bank = bank + 1) begin : way
        reg [63:0] live;
        (* ramstyle = "MLAB" *) reg [18:0] labels [0:63];
        reg [18:0] label_q;
        reg [31:0] words [0:255];
        reg [31:0] word_q;
        wire filling = phase == FILL && replace_way == bank && valid && bus_ready;
        wire writing = wr && ready && ((scratch && addr[11:10] == bank) ||
                                       (cacheable && hits[bank]));
        wire upload_tag = write_tag && tag_way == bank;
        wire install = commit_fill && replace_way == bank;
        always @(posedge clk) begin
            label_q <= labels[row];
            if (phase == IDLE) word_q <= words[word_addr];
            if (reset || purge) live <= 0;
            else if (evict && wr && ready && hits[bank]) live[row] <= 0;
            else if (upload_tag || install) live[row] <= install || addr[2];
            if (upload_tag || install) labels[row] <= tag;
            // Partial stores follow lookup, so the complete old word
            // remains stable through any external write stalls.
            if (writing || filling)
                words[word_addr] <= filling ? data_in : (data_in & mask) | (word_q & ~mask);
        end
        assign hits[bank] = live[row] && label_q == tag;
        assign present[bank] = live[row];
        assign tag_read[bank] = label_q;
        assign data_read[bank] = word_q;
    end
endmodule
