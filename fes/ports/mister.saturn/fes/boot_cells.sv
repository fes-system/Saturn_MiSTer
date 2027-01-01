// SPDX-License-Identifier: GPL-3.0-or-later
// VDP2 manual, chapter 4. One 512-dot page per plane. A 256-colour
// character is either one cell or a 2x2 group. Pattern names are one
// word with flip bits, or two words with independent attributes.
// Preparing nine rows ahead lets the first cold tile row span
// several line times while bitmap reads and audio share the bus.
module fes_saturn_boot_cells #(
    parameter bit NBG3 = 0
) (
    input wire clk, reset, stopped,
    input wire [8:0] x,y,
    input wire ce_pix, pixel,
    input wire [15:0] mode, bgon, chctlb, pncn, mpofn, mpabn, mpcdn, plsz,
    input wire [9:0] scroll_x, scroll_y,
    output wire [7:0] dot,
    output wire [2:0] palette,
    output wire opaque,
    output reg missed,
    output wire req,
    output wire [28:0] address,
    input wire wait_req, returned,
    input wire [63:0] data
);
    wire enabled = (NBG3 ? (bgon[3] && chctlb[5] && plsz[7:6]==0) :
                           (bgon[2] && chctlb[1] && plsz[5:4]==0)) && pncn[15:14]!=2'b11;
    wire solid = NBG3 ? bgon[11] : bgon[10];
    wire [8:0] following = y>=254 ? y-9'd254 : y+9'd9;
    wire prepare = ce_pix && x==0 && !stopped && following < (mode[4] ? 9'd240 : 9'd224);
    // At most 16 pending row numbers. If the read and write indices
    // coincide the queue is empty or full, so only one port can fire.
    (* ramstyle = "MLAB" *) reg [8:0] queue [0:15];
    reg [4:0] head, tail;
    reg [8:0] target;
    reg [9:0] sx, sy;
    reg [5:0] column, last;
    reg [15:0] ready, expected;
    reg [8:0] tag [0:15];
    reg [2:0] shift [0:15];
    reg [15:0] upper, lower, names_ab, names_cd;
    reg [1:0] map_offset;
    reg [3:0] supplement;
    reg double_size, short_name;
    reg [63:0] names;
    reg active, pattern, pending, discard;
    wire [9:0] u = {sx[9:3]+{1'b0,column},3'b0};
    wire [15:0] maps = sy[9] ? names_cd : names_ab;
    wire [5:0] number = u[9] ? maps[13:8] : maps[5:0];
    wire [18:0] page16 = short_name ? {map_offset,number,sy[8:4],u[8:4],1'b0} :
                                      {map_offset[0],number,sy[8:4],u[8:4],2'b0};
    wire [18:0] page8 = short_name ? {number,sy[8:3],u[8:3],1'b0} :
                                     {number[4:0],sy[8:3],u[8:3],2'b0};
    wire [18:0] page = double_size ? page16 : page8;
    wire [1:0] flip = short_name ? upper[11:10] : upper[15:14];
    wire [2:0] bank = short_name ? upper[14:12] : upper[6:4];
    wire [3:0] row = sy[3:0] ^ {4{flip[1]}};
    wire right = u[3] ^ flip[0];
    // Character numbers count 32-byte blocks. A 256-colour cell takes
    // two such blocks. Aligned 2x2 groups use eight contiguous blocks.
    wire [13:0] small_number = {supplement,upper[9:0]};
    wire [13:0] large_number = {supplement[3:2],upper[9:0],supplement[1:0]};
    wire [13:0] tile = short_name ? (double_size ? large_number : small_number) : lower[13:0];
    wire [15:0] cell_word = double_size ? {tile[13:3],row[3],right,row[2:0]} :
                                          {tile[13:1],row[2:0]};
    assign address = {13'h608,pattern ? cell_word : page[18:3]};
    assign req = active && !pending;
    wire [15:0] raw_name = data[page[2:1]*16+:16];
    wire [15:0] raw_index = data[page[2]*32+16+:16];
    // At a strip boundary the next name often belongs to the same DDR
    // word. Select it while the strip returns. A bubble here would let a
    // long CPU read start between successive dots of the same tile row.
    wire advance = !double_size || u[3];
    wire reuse = !advance || (short_name ? page[2:1]!=3 : !page[2]);
    wire [1:0] next_slot = page[2:1]+(advance ? (short_name ? 2'd1 : 2'd2) : 2'd0);
    wire [15:0] next_attr = names[next_slot*16+:16];
    wire [15:0] next_index = names[next_slot[1]*32+16+:16];

    // Word-addressed scanline store. Use the scroll phase captured for
    // the displayed line, independent of the current prefetch address.
    // Each line takes at most 45 words including fine scroll at
    // 352 dots. A 48-word stride leaves room for the displayed row
    // and nine more in the same 512-word RAM. Wrap at the word level.
    function automatic [8:0] slot(input [8:0] row, input [5:0] word_at);
        slot = {row[3:0],5'b0}+{row[4:0],4'b0}+{3'b0,word_at};
    endfunction
    reg [71:0] lines [0:511];
    reg [71:0] group;
    wire [8:0] local_x = x+{6'b0,shift[y[3:0]]};
    wire [63:0] flipped;
    for (genvar n=0;n<8;n=n+1) begin : reverse
        assign flipped[n*8+:8]=data[(7-n)*8+:8];
    end
    always @(posedge clk) begin
        if (pending && returned && pattern && !discard && !stopped)
            lines[slot(target,column)] <= {5'd0,bank,flip[0] ? flipped : data};
        group <= lines[slot(y,local_x[8:3])];
    end
    assign dot = group[local_x[2:0]*8+:8];
    assign palette = group[66:64];
    wire complete = ready[y[3:0]] && tag[y[3:0]]==y;
    assign opaque = enabled && complete && (solid || dot!=0);

    always @(posedge clk) begin
        if (reset) begin
            head <= 0;
            tail <= 0;
            active <= 0;
            pending <= 0;
            pattern <= 0;
            discard <= 0;
            target <= 0;
            ready <= 0;
            expected <= 0;
            missed <= 0;
            sx <= 0;
            sy <= 0;
            column <= 0;
            last <= 0;
        end else begin
            if (prepare) begin
                expected[following[3:0]] <= enabled;
                ready[following[3:0]] <= 0;
                if (enabled) begin
                    if (tail=={~head[4],head[3:0]}) missed <= 1;
                    else begin
                        queue[tail[3:0]] <= following;
                        tail <= tail+1'b1;
                    end
                end
            end
            if (!active && head!=tail && !stopped) begin
                head <= head+1'b1;
                active <= 1;
                target <= queue[head[3:0]];
                sx <= scroll_x;
                sy <= scroll_y+{1'b0,queue[head[3:0]]};
                names_ab <= mpabn;
                names_cd <= mpcdn;
                map_offset <= NBG3 ? mpofn[13:12] : mpofn[9:8];
                double_size <= NBG3 ? chctlb[4] : chctlb[0];
                short_name <= pncn[15];
                supplement <= pncn[3:0];
                column <= 0;
                last <= (mode[0] ? 6'd43 : 6'd39)+{5'd0,|scroll_x[2:0]};
                pattern <= 0;
            end
            if (req && !wait_req) pending <= 1;
            // A short stop may end before a held address is accepted.
            // Drain just that word before using the new queue.
            if (stopped && active) discard <= 1;
            if (pending && returned && (discard || stopped)) begin
                active <= 0;
                pending <= 0;
                discard <= 0;
            end else if (pending && returned) begin
                pending <= 0;
                pattern <= !pattern;
                if (!pattern) begin
                    upper <= {raw_name[7:0],raw_name[15:8]};
                    lower <= {raw_index[7:0],raw_index[15:8]};
                    names <= data;
                end else if (column==last) begin
                    active <= 0;
                    ready[target[3:0]] <= y!=target;
                    tag[target[3:0]] <= target;
                    shift[target[3:0]] <= sx[2:0];
                end else begin
                    column <= column+1'b1;
                    pattern <= reuse;
                    upper <= {next_attr[7:0],next_attr[15:8]};
                    lower <= {next_index[7:0],next_index[15:8]};
                end
            end
            if (pixel && mode[15] && enabled && expected[y[3:0]] && !complete) missed <= 1;
            if (stopped) begin
                ready <= 0;
                expected <= 0;
                missed <= 0;
                head <= 0;
                tail <= 0;
            end
        end
    end
endmodule
