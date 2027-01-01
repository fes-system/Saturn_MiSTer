// SPDX-License-Identifier: GPL-3.0-or-later
// SCU DMA, Sega ST-097-R5 sections 2.1 and 3.2. The host can program
// three levels. A software trigger starts one job at a time. Descriptors
// and data share the console bus, including the video write snoops.
module fes_saturn_boot_dma (
    input wire clk, reset, valid, wr, dsp_active, dsp_wait, dsp_b,
    input wire [7:0] offset,
    input wire [31:0] wdata,
    output wire selected,
    output reg [31:0] rdata,
    output reg [2:0] done,
    output wire fault,
    output wire request, store,
    output wire [26:0] location,
    output wire [3:0] lanes,
    output wire [31:0] payload,
    input wire reply,
    input wire [31:0] result
);
    localparam [2:0] IDLE=0, LENGTH=1, DESTINATION=2, SOURCE=3, READ=4, WRITE=5;
    reg [2:0] state;
    reg [1:0] level;
    reg [26:0] origin [0:2];
    reg [26:0] target [0:2];
    reg [19:0] count [0:2];
    reg [2:0] increment [0:2];
    reg [2:0] trigger [0:2];
    reg [2:0] indirect, save_read, save_write;
    reg [26:0] pointer, src, dst;
    reg [20:0] remaining;
    reg [7:0] spacing;
    reg final_item;
    reg [31:0] buffer;

    wire [1:0] channel = offset[6:5];
    wire [2:0] index = offset[4:2];
    wire active = state!=IDLE;
    wire start = index==4 && (wdata[8] || wdata[0]);
    wire permitted = !start || (!active && wdata[8] && wdata[0] && trigger[channel]==7);
    wire channel_access = offset[7:5]<3 && index<=5 &&
                          (!wr || (permitted && !(active && level==channel)));
    wire status = !wr && offset==8'h7c;
    wire stop = wr && offset==8'h60;
    assign selected = valid && !reset && (channel_access || status || stop);
    wire write_register = selected && wr && !stop;

    function automatic [20:0] byte_count(input [19:0] n, input [1:0] which);
        byte_count = which==0 ? (n==0 ? 21'h100000 : {1'b0,n}) :
                    (n[11:0]==0 ? 21'd4096 : {9'b0,n[11:0]});
    endfunction
    function automatic is_high(input [26:0] a);
        is_high = a[26:20]==7'h60;
    endfunction
    function automatic is_video_memory(input [26:0] a);
        is_video_memory = a[26:19]==8'hb8 || a[26:18]==9'h172 ||
                          a[26:19]==8'hbc || a[26:12]==15'h5f00;
    endfunction
    function automatic is_b(input [26:0] a);
        is_b = a[26:19]==8'hb4 || is_video_memory(a);
    endfunction
    // DxWA is the distance between B-bus halfwords. A fully aligned
    // pair of adjacent halfwords can retire as one console bus write.
    wire descriptor = state==LENGTH || state==DESTINATION || state==SOURCE;
    wire linear = is_high(dst) || spacing==2;
    wire four = linear && {src[1:0],dst[1:0]}==0 && remaining>=4;
    wire two = !src[0] && !dst[0] && remaining>=2;
    wire [2:0] width = four ? 3'd4 : two ? 3'd2 : 3'd1;
    wire [26:0] next_src = src+{24'd0,width};
    wire [26:0] next_dst = linear ? dst+{24'd0,width} :
                          two ? dst+{19'd0,spacing} :
                          dst[0] ? dst+{19'd0,spacing}-1'b1 : dst+1'b1;
    wire [15:0] pair = src[1] ? result[15:0] : result[31:16];
    wire [7:0] octet = src[0] ? pair[7:0] : pair[15:8];
    wire last = remaining=={18'd0,width};
    // Unsupported spaces must never alias low work RAM. Leave the
    // operation outstanding and surface it to the board monitor.
    wire combination = (is_high(src) && is_b(dst)) || (is_b(src) && is_high(dst));
    wire mapped = descriptor ? is_high(pointer) && pointer[1:0]==0 : combination;
    assign fault = active && !reset && !mapped;
    assign request = active && !reset && mapped;
    assign store = state==WRITE;
    assign location = descriptor ? pointer : store ? dst : src;
    assign lanes = descriptor || four ? 4'b1111 :
                   two ? (location[1] ? 4'b0011 : 4'b1100) : 4'b1000 >> location[1:0];
    assign payload = buffer;

    // DSTA DnMV and DACSB. A write-only set register reads as zero.
    wire [31:0] flags = (active ? (32'h10 << {level,2'b00}) : 32'd0) |
                        (dsp_wait ? 32'd2 : dsp_active ? 32'h00400001 : 32'd0) |
                        (dsp_b || (request && is_b(location)) ? 32'h00200000 : 32'd0);
    integer i;
    always @(posedge clk) begin
        if (status) rdata <= flags;
        else case (index)
            0: rdata <= {5'd0,origin[channel]};
            1: rdata <= {5'd0,target[channel]};
            2: rdata <= {12'd0,count[channel]};
            default: rdata <= 0;
        endcase
        done <= 0;
        if (reset) begin
            state <= IDLE;
            level <= 0;
            indirect <= 0;
            save_read <= 3'b111;
            save_write <= 3'b111;
            for (i=0;i<3;i=i+1) begin
                increment[i] <= 1;
                trigger[i] <= 7;
                origin[i] <= 0;
                target[i] <= 0;
                count[i] <= 0;
            end
        end else begin
            if (write_register) case (index)
                0: origin[channel] <= wdata[26:0];
                1: target[channel] <= wdata[26:0];
                2: count[channel] <= channel==0 ? wdata[19:0] : {8'd0,wdata[11:0]};
                3: increment[channel] <= wdata[2:0];
                4: if (start) begin
                    level <= channel;
                    pointer <= target[channel];
                    src <= origin[channel];
                    dst <= target[channel];
                    remaining <= byte_count(count[channel],channel);
                    spacing <= increment[channel]==0 ? 0 : 8'd1 << increment[channel];
                    final_item <= !indirect[channel];
                    state <= indirect[channel] ? LENGTH : READ;
                end
                5: begin
                    trigger[channel] <= wdata[2:0];
                    indirect[channel] <= wdata[24];
                    save_read[channel] <= !wdata[16];
                    save_write[channel] <= !wdata[8];
                end
                default: ;
            endcase
            if (selected && stop && wdata[0]) state <= IDLE;
            else if (request && reply) begin
                if (descriptor) pointer <= pointer+27'd4;
                case (state)
                    LENGTH: begin
                        remaining <= byte_count(result[19:0],level);
                        state <= DESTINATION;
                    end
                    DESTINATION: begin
                        dst <= result[26:0];
                        state <= SOURCE;
                    end
                    SOURCE: begin
                        src <= result[26:0];
                        final_item <= result[31];
                        state <= READ;
                    end
                    READ: begin
                        buffer <= four ? result : two ? {2{pair}} : {4{octet}};
                        state <= WRITE;
                    end
                    WRITE: begin
                        src <= next_src;
                        dst <= next_dst;
                        remaining <= remaining-{18'd0,width};
                        if (!last) state <= READ;
                        else if (!final_item) state <= LENGTH;
                        else begin
                            done[level] <= 1;
                            state <= IDLE;
                            if (!save_read[level] && !indirect[level]) origin[level] <= next_src;
                            if (!save_write[level]) target[level] <= indirect[level] ? pointer : next_dst;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
