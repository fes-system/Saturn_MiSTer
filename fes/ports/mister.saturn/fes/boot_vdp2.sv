// SPDX-License-Identifier: GPL-3.0-or-later
// Independent FES CPU interface for the VDP2 video configuration aperture.
// Sega VDP2 User Manual, register map and 15.3. Storage is provided here;
// the timing generator supplies the live scan state. No fabricated retrace
// events and no acknowledgements for unimplemented status or counter reads.
module fes_saturn_boot_vdp2 (
    input wire clk, reset, valid, wr,
    input wire [31:0] addr, wdata,
    input wire [3:0] lanes,
    input wire pal, odd, hblank, vblank,
    output wire selected,
    output wire [31:0] rdata,
    input wire [8:1] video_index,
    output wire [15:0] video_setting,
    output wire [15:0] chctlb, pncn2, mpabn2, mpcdn2, plsz, prinb, spctl, craofb,
    output wire [23:0] sprite_priority,
    output wire rotation_enabled,
    output wire [4:0] rotation_plane,
    output wire [17:0] rpta,
    output wire [2:0] rotation_rank,
    output wire [15:0] pncn3, mpabn3, mpcdn3,
    output wire [9:0] scroll_x2, scroll_y2, scroll_x3, scroll_y3,
    output wire [6:0] clofen, clofsl,
    output wire [26:0] offset_a, offset_b,
    output wire [15:0] bgon, chctla, bmpna, mpofn, prina, craofa,
    output wire [8:0] scroll_x0, scroll_x1,
    output wire [7:0] scroll_y0, scroll_y1,
    output reg [31:0] bkta,
    output reg [15:0] mode, ram_control
);
    wire [8:0] offset = addr[8:0];
    wire addressed = !reset && valid && addr[31:30]==0 && addr[28:9]==20'h02fc00;
    wire halfword = !addr[0] && lanes==(addr[1] ? 4'b0011 : 4'b1100);
    wire pair = addr[1:0]==0 && lanes==15;
    wire [15:0] value = addr[1] ? wdata[15:0] : wdata[31:16];
    wire [15:0] status = {12'b0,vblank,hblank,odd,pal};
    wire bank = offset>=9'h010 && offset<=9'h11e;
    // TVSTAT, HCNT and VCNT ignore stores during register-bank clearing.
    wire read_only = offset==4 || offset==8 || offset==10;
    wire control = offset==0 || offset==2 || offset==6 || offset==12 || offset==14;
    wire readable = offset==0 || offset==4 || offset==14;
    assign selected = addressed && (wr ? (halfword && (control || bank || read_only)) ||
                             (pair && (bank || offset==0 || offset==4 || offset==8 || offset==12)) : halfword && readable);
    wire [15:0] word_out = offset==0 ? mode : offset==4 ? status : ram_control;
    assign rdata = addr[1] ? {16'b0,word_out} : {word_out,16'b0};

    // Split the configuration window by 16-bit bus position. The CPU
    // sees ascending big-endian addresses even on a paired store.
    reg [15:0] even_words [0:127];
    reg [15:0] odd_words [0:127];
    assign video_setting = video_index[1] ? odd_words[video_index[8:2]] :
                                           even_words[video_index[8:2]];
    assign chctlb = odd_words[10];
    assign pncn2 = even_words[13];
    assign mpabn2 = even_words[18];
    assign mpcdn2 = odd_words[18];
    assign pncn3 = odd_words[13];
    assign mpabn3 = even_words[19];
    assign mpcdn3 = odd_words[19];
    assign plsz = odd_words[14];
    assign prinb = odd_words[62];
    // RBG0 parameter A. Two-word names and 8x8 cells consume 16 KiB
    // per page, leaving five map bits in the 4-Mbit VRAM space.
    assign rotation_plane = even_words[20][4:0];
    assign rpta = {even_words[47][1:0],odd_words[47] & 16'hffbe};
    assign rotation_rank = even_words[63][2:0];
    wire [3:0] repeated;
    for (genvar n=0;n<4;n=n+1) begin: planes
        assign repeated[n] = even_words[20+n][4:0]==rotation_plane &&
                             even_words[20+n][12:8]==rotation_plane &&
                             odd_words[20+n][4:0]==rotation_plane &&
                             odd_words[20+n][12:8]==rotation_plane;
    end
    assign rotation_enabled = mode[15] && bgon[4] && |rotation_rank &&
        ram_control[9] && ram_control[7:4]==4'hb &&
        chctlb[14:8]==7'h10 && !even_words[14][15] &&
        plsz[11:8]==0 && even_words[44][1:0]==0 && !even_words[45][0] &&
        &repeated && rotation_plane[4:3]==3;
    assign sprite_priority = {odd_words[61][10:8],odd_words[61][2:0],
                              even_words[61][10:8],even_words[61][2:0],
                              odd_words[60][10:8],odd_words[60][2:0],
                              even_words[60][10:8],even_words[60][2:0]};
    assign craofb = odd_words[57];
    assign spctl = even_words[56];
    assign scroll_x2 = even_words[36][9:0];
    assign scroll_y2 = odd_words[36][9:0];
    assign scroll_x3 = even_words[37][9:0];
    assign scroll_y3 = odd_words[37][9:0];
    assign clofen = even_words[68][6:0];
    assign clofsl = odd_words[68][6:0];
    assign offset_a = {even_words[69][8:0],odd_words[69][8:0],even_words[70][8:0]};
    assign offset_b = {odd_words[70][8:0],even_words[71][8:0],odd_words[71][8:0]};
    assign bgon = even_words[8];
    assign chctla = even_words[10];
    assign bmpna = even_words[11];
    assign mpofn = even_words[15];
    assign prina = even_words[62];
    assign craofa = even_words[57];
    assign scroll_x0 = even_words[28][8:0];
    assign scroll_y0 = even_words[29][7:0];
    assign scroll_x1 = even_words[32][8:0];
    assign scroll_y1 = even_words[33][7:0];
    always @(posedge clk) begin
        if (reset) begin
            mode <= 0;
            bkta <= 0;
            ram_control <= 0;
        end else if (selected && wr) begin
            if (!addr[1] && !read_only) even_words[addr[8:2]] <= wdata[31:16];
            if ((addr[1] || pair) && offset!=8 && offset!=10) odd_words[addr[8:2]] <= wdata[15:0];
            if (offset==9'h0ac) bkta[31:16] <= wdata[31:16];
            if (offset==9'h0ae || (pair && offset==9'h0ac)) bkta[15:0] <= wdata[15:0];
            if (offset==0) mode <= value;
            if (offset==14 || (offset==12 && pair)) ram_control <= wdata[15:0];
        end
    end
endmodule
