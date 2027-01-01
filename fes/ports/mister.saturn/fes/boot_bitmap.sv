// SPDX-License-Identifier: GPL-3.0-or-later
// VDP2 manual 15.3: normal 512x256, 8-bit palette bitmaps for NBG0/1.
// Fetch packed words one line ahead. Alternate banks only after a complete
// line. The raster port owns arbitration. Snoop only accepted palette
// writes and discard interrupted reads before changing the line address.
module fes_saturn_boot_bitmap (
    input wire clk, reset, stopped,
    input wire [8:0] x,y,
    input wire pixel, ce_pix,
    input wire [15:0] mode, bgon, chctla, bmpna, mpofn, prina, craofa,
    input wire [8:0] scroll_x0, scroll_x1,
    input wire [7:0] scroll_y0, scroll_y1,
    input wire [7:0] cell_dot,
    input wire [2:0] cell_bank, cell_rank,
    input wire cell_opaque,
    input wire [7:0] lower_dot,
    input wire [2:0] lower_bank, lower_rank,
    input wire lower_opaque,
    input wire [7:0] rotation_dot,
    input wire [2:0] rotation_bank, rotation_rank,
    input wire rotation_opaque,
    input wire [6:0] clofen, clofsl,
    input wire [26:0] offset_a, offset_b,
    input wire [15:0] sprite,
    input wire [23:0] sprite_priority,
    input wire [15:0] spctl, craofb,
    input wire [1:0] cram_mode,
    input wire [23:0] background,
    output wire [23:0] rgb,
    input wire cpu_write,
    input wire [28:0] cpu_address,
    input wire [63:0] cpu_wdata,
    input wire [7:0] cpu_mask,
    output wire mem_read,
    output wire [28:0] mem_address,
    input wire mem_wait, mem_return,
    input wire [63:0] mem_rdata,
    output reg missed
);
    wire [1:0] enabled = {bgon[1] && chctla[14:9]==6'h09 && |prina[10:8],
                          bgon[0] && chctla[6:1]==6'h09 && |prina[2:0]};
    wire [8:0] next_y = y==262 ? 9'd0 : y+1'b1;
    wire start = ce_pix && x==0 && !stopped &&
                 next_y < (mode[4] ? 9'd240 : 9'd224);
    reg busy, accepted, discard, layer;
    reg [5:0] beat;
    reg [5:0] first0, first1;
    reg [5:0] last;
    // Cover a whole visible line plus one word for fine scroll. The
    // low bits can change in blank after the fetch has completed.
    wire [5:0] index = beat+(layer ? first1 : first0);
    reg [8:0] target;
    reg [1:0] todo;
    reg [15:0] base0, base1;
    reg [1:0] valid [0:1];
    reg [1:0] expected [0:1];
    reg [8:0] tag [0:1];
    assign mem_read = busy && !accepted;
    assign mem_address = {13'h608,layer ? {base1[15:6],index} : {base0[15:6],index}};

    // CPU words are big endian, but the grant stores bytes in ascending order.
    reg [63:0] line0 [0:127];
    reg [63:0] line1 [0:127];
    wire [6:0] slot = {target[0],index};
    always @(posedge clk) begin
        if (accepted && mem_return && !discard && !stopped) begin
            if (layer) line1[slot] <= mem_rdata;
            else line0[slot] <= mem_rdata;
        end
    end
    wire [8:0] u0=x+scroll_x0, u1=x+scroll_x1;
    reg [63:0] group0, group1;
    always @(posedge clk) begin
        group0 <= line0[{y[0],u0[8:3]}];
        group1 <= line1[{y[0],u1[8:3]}];
    end
    wire [7:0] dot0 = group0[u0[2:0]*8+:8];
    wire [7:0] dot1 = group1[u1[2:0]*8+:8];
    wire [1:0] live = tag[y[0]]==y ? valid[y[0]] & enabled : 2'd0;
    wire show0 = live[0] && (bgon[8] || dot0!=0);
    wire show1 = live[1] && (bgon[9] || dot1!=0);
    wire top0 = show0 && (!show1 || prina[2:0]>=prina[10:8]);
    wire [2:0] bank0 = bmpna[2:0] + craofa[2:0];
    wire [2:0] bank1 = bmpna[10:8] + craofa[6:4];
    wire [2:0] base_rank = top0 ? prina[2:0] : show1 ? prina[10:8] : 3'b0;
    wire top2 = cell_opaque && cell_rank>base_rank;
    wire [2:0] normal_rank = top2 ? cell_rank : base_rank;
    wire top3 = lower_opaque && lower_rank>normal_rank;
    wire [2:0] top_normal = top3 ? lower_rank : normal_rank;
    wire top_rotation = rotation_opaque && rotation_rank!=0 && rotation_rank>=top_normal;
    wire [2:0] best = top_rotation ? rotation_rank : top_normal;
    // VDP2 chapter 9, sixteen-bit framebuffer types 0 through 7.
    // Mixed-mode RGB always selects PRISA's low register. Palette
    // words select their own priority before the colour RAM lookup.
    wire [2:0] layout_code = spctl[2:0];
    wire rgb_word = spctl[5] && sprite[15];
    wire [2:0] priority_index = rgb_word ? 3'd0 :
        layout_code==0 ? {1'b0,sprite[15:14]} :
        layout_code==1 ? sprite[15:13] :
        layout_code==2 ? {2'd0,sprite[14]} :
        layout_code<=4 ? {1'b0,sprite[14:13]} : sprite[14:12];
    wire [2:0] sprite_rank = sprite_priority[priority_index*3+:3];
    wire [2:0] sprite_page = layout_code==7 ? {2'd0,sprite[8]} :
        layout_code==4 || layout_code==6 ? {1'b0,sprite[9:8]} : sprite[10:8];
    wire sprite_visible = !spctl[3] && sprite!=0 && sprite_rank!=0 && sprite_rank>=best;
    wire direct = sprite_visible && rgb_word;
    wire [10:0] entry = sprite_visible ? {sprite_page+craofb[6:4],sprite[7:0]} :
                        top_rotation ? {rotation_bank+craofb[2:0],rotation_dot} :
                        top3 ? {lower_bank+craofa[14:12],lower_dot} :
                        top2 ? {cell_bank+craofa[10:8],cell_dot} :
                        top0 ? {bank0,dot0} : {bank1,dot1};

    // VDP2 section 3.4. Modes 0 and 2 have 1024 entries. Mode 2
    // uses two adjacent halfwords per colour, so read both in parallel.
    // Split the write port by halfword with independent byte enables.
    wire full_colour = cram_mode==2;
    wire [8:0] palette_row = full_colour ? entry[9:1] :
                             {cram_mode==1 && entry[10],entry[9:2]};
    wire update = cpu_write && cpu_address[28:9]==20'h30480;
    wire [15:0] colour;
    for (genvar n=0;n<4;n=n+1) begin : colours
        reg [15:0] ram [0:511];
        reg [15:0] q;
        always @(posedge clk) begin
            if (update && cpu_mask[n*2]) ram[cpu_address[8:0]][15:8] <= cpu_wdata[n*16+:8];
            if (update && cpu_mask[n*2+1]) ram[cpu_address[8:0]][7:0] <= cpu_wdata[n*16+8+:8];
            q <= ram[palette_row];
        end
    end
    assign colour = direct ? sprite : entry[1] ? (entry[0] ? colours[3].q : colours[2].q) :
                               (entry[0] ? colours[1].q : colours[0].q);
    wire [15:0] gr = entry[0] ? colours[3].q : colours[1].q;
    wire [7:0] blue = entry[0] ? colours[2].q[7:0] : colours[0].q[7:0];
    // VDP2 chapter 14. Apply a signed offset after priority selection.
    // The back screen and the sprites have their own enable and bank bits.
    wire [2:0] which = sprite_visible ? 3'd6 : top_rotation ? 3'd4 : top3 ? 3'd3 : top2 ? 3'd2 :
                       top0 ? 3'd0 : show1 ? 3'd1 : 3'd5;
    wire [26:0] delta = !clofen[which] ? 27'd0 : clofsl[which] ? offset_b : offset_a;
    wire [23:0] raw = which==5 ? background :
        full_colour && !direct ? {gr[7:0],gr[15:8],blue} :
        {colour[4:0],colour[4:2],colour[9:5],colour[9:7],colour[14:10],colour[14:12]};
    function automatic [7:0] adjust(input [7:0] channel, input [8:0] amount);
        reg [9:0] sum;
        begin
            sum = {2'd0,channel}+{amount[8],amount};
            adjust = sum[9] ? 8'h00 : sum[8] ? 8'hff : sum[7:0];
        end
    endfunction
    assign rgb = !mode[15] ? background : {adjust(raw[23:16],delta[26:18]),
                                            adjust(raw[15:8],delta[17:9]),
                                            adjust(raw[7:0],delta[8:0])};

    always @(posedge clk) begin
        if (reset) begin
            busy <= 0;
            accepted <= 0;
            discard <= 0;
            layer <= 0;
            beat <= 0;
            target <= 0;
            todo <= 0;
            expected[0] <= 0;
            expected[1] <= 0;
            valid[0] <= 0;
            valid[1] <= 0;
            tag[0] <= 0;
            tag[1] <= 0;
            missed <= 0;
            first0 <= 0;
            first1 <= 0;
            last <= 0;
            base0 <= 0;
            base1 <= 0;
        end else begin
            // DISP may turn on halfway through a line. Prefetch even
            // during forced blank and sample BGON at the fetch boundary.
            if (start) expected[next_y[0]] <= enabled;
            if (start && !busy && |enabled) begin
                target <= next_y;
                valid[next_y[0]] <= 0;
                tag[next_y[0]] <= next_y;
                layer <= !enabled[0];
                todo <= enabled;
                beat <= 0;
                busy <= 1;
                first0 <= scroll_x0[8:3];
                first1 <= scroll_x1[8:3];
                last <= mode[0] ? 6'd44 : 6'd40;
                base0 <= {mpofn[1:0],next_y[7:0]+scroll_y0,6'd0};
                base1 <= {mpofn[5:4],next_y[7:0]+scroll_y1,6'd0};
            end
            if (mem_read && !mem_wait) accepted <= 1;
            // A stop pulse may finish before either waitrequest drops
            // or the outstanding word arrives. Drain it exactly once.
            if (busy && stopped) discard <= 1;
            if (accepted && mem_return && (discard || stopped)) begin
                busy <= 0;
                accepted <= 0;
                discard <= 0;
            end else if (accepted && mem_return) begin
                accepted <= 0;
                beat <= beat+1'b1;
                if (beat==last) begin
                    beat <= 0;
                    valid[target[0]][layer] <= target!=y;
                    if (!layer && todo[1]) layer <= 1;
                    else busy <= 0;
                end
            end
            if (pixel && mode[15] && ((live & expected[y[0]])!=(enabled & expected[y[0]]))) missed <= 1;
            if (stopped) begin
                expected[0] <= 0;
                expected[1] <= 0;
                valid[0] <= 0;
                valid[1] <= 0;
                missed <= 0;
            end
        end
    end
endmodule
