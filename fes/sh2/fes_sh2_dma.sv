// SPDX-License-Identifier: GPL-3.0-or-later
// Two-channel SH7604 DMA for memory-mapped devices. The controller does not
// snoop the CPU's cache. Admission happens only between unlocked accesses.
module fes_sh2_dma (
    input  wire clk, reset, admit, standby, nmi,
    input  wire [1:0] dreq,
    input  wire rx_full, tx_empty,
    output wire [1:0] irq,
    output wire [6:0] vector0, vector1,
    output reg error,
    input  wire access, write,
    input  wire [6:0] index, // addr[8:2]
    input  wire [2:1] lanes,
    input  wire [31:0] wdata,
    output reg [31:0] rdata,
    output wire valid, wr,
    output wire [31:0] addr, data,
    output wire [3:0] mask,
    input  wire ready,
    input  wire [31:0] result
);
    localparam [1:0] IDLE = 0, READ = 1, WRITE = 2;
    reg [1:0] phase;
    reg [31:0] source [0:1], destination [0:1];
    reg [23:0] count [0:1];
    reg [15:0] ctrl [0:1];
    reg [1:0] request_type [0:1];
    reg [6:0] vectors [0:1];
    reg [3:0] control;
    reg channel, prefer_one, continuing;
    reg [1:0] seen_done, seen_fault;
    reg [1:0] previous, latched;
    reg [1:0] word_no;
    reg [31:0] buffer [0:3];
    wire [1:0] requests, edge_detect, pins, asserted;
    wire running = !standby && !nmi && control[2:0] == 3'b001;
    wire choose = requests[1] && (!requests[0] || (control[3] && prefer_one));
    wire next_ch = continuing ? channel : choose;
    wire [1:0] size = ctrl[channel][11:10];
    wire block = size == 3;
    wire [31:0] amount = block ? 16 : 32'd1 << size;
    wire [31:0] offset = block ? {28'b0, word_no, 2'b00} : 0;
    wire [31:0] src = source[channel], dst = destination[channel];
    wire [23:0] remaining = count[channel] - (block ? 24'd4 : 24'd1);
    wire final_word = !block || &word_no;
    wire [31:0] rd = buffer[word_no];
    wire [15:0] half_data = addr[1] ? result[15:0] : result[31:16];
    wire [7:0] byte_data = addr[0] ? half_data[7:0] : half_data[15:8];
    wire start = running && admit && phase == IDLE && requests[next_ch] &&
                 !(access && write);
    wire [1:0] new_size = ctrl[next_ch][11:10];
    wire [1:0] both = source[next_ch][1:0] | destination[next_ch][1:0];
    wire misaligned = (new_size != 0 && both[0]) || (new_size[1] && both[1]);
    assign valid = phase != IDLE;
    assign wr = phase == WRITE;
    assign addr = (wr ? dst : src) + offset;
    assign mask = size == 0 ? 4'b1000 >> addr[1:0] :
                  size == 1 ? (addr[1] ? 4'b0011 : 4'b1100) : 4'b1111;
    assign data = rd;
    assign vector0 = vectors[0];
    assign vector1 = vectors[1];
    for (genvar i = 0; i < 2; i = i + 1) begin : channel_state
        wire active = ctrl[i][1:0] == 1;
        wire [1:0] kind = request_type[i];
        wire automatic_request = ctrl[i][9];
        assign pins[i] = kind == 1 ? rx_full : kind == 2 ? tx_empty :
                         dreq[i];
        // Sample the pin before polarity selection. Configuring an active
        // high edge while DREQ is low must not swallow the first pulse.
        assign asserted[i] = kind == 0 ? pins[i] == ctrl[i][5] :
                             kind != 3 && pins[i];
        assign edge_detect[i] = !automatic_request && ctrl[i][6];
        assign requests[i] = active && (automatic_request ||
            (edge_detect[i] ? (latched[i] || (asserted[i] && pins[i] != previous[i]) ||
                               (continuing && channel == i)) : asserted[i]));
        assign irq[i] = ctrl[i][2] && ctrl[i][1];
    end

    wire selected = index[2];
    always @* case (index)
        7'h1c: rdata = {14'b0, request_type[0], 6'b0, request_type[1], 8'b0};
        7'h60, 7'h64: rdata = source[selected];
        7'h61, 7'h65: rdata = destination[selected];
        7'h62, 7'h66: rdata = {8'b0, count[selected]};
        7'h63, 7'h67: rdata = {16'b0, ctrl[selected]};
        7'h68, 7'h6a: rdata = {25'b0, vectors[index[1]]};
        7'h6c: rdata = {28'b0, control};
        default: rdata = 0;
    endcase
    function automatic [31:0] advance(input [31:0] base, input [1:0] operation,
                                      input [31:0] stride);
        case (operation)
            1: advance = base + stride;
            2: advance = base - stride;
            default: advance = base;
        endcase
    endfunction

    always @(posedge clk) begin
        error <= 0;
        if (reset) begin
            phase <= IDLE;
            channel <= 0;
            continuing <= 0;
            prefer_one <= 1;
            control <= 0;
            previous <= 0;
            latched <= 0;
            seen_done <= 0;
            seen_fault <= 0;
            word_no <= 0;
            for (integer ch = 0; ch < 2; ch = ch + 1) begin
                ctrl[ch] <= 0;
                vectors[ch] <= 0;
                request_type[ch] <= 0;
                count[ch] <= 0;
            end
        end else begin
            previous <= pins;
            latched <= (latched | (asserted & (pins ^ previous))) & edge_detect &
                       {ctrl[1][0], ctrl[0][0]};
            if (nmi) control[1] <= 1;
            if (access && !write) case (index)
                7'h63, 7'h67: seen_done[selected] <= ctrl[selected][1];
                7'h6c: seen_fault <= control[2:1];
                default: ;
            endcase
            if (access && write) case (index)
                7'h1c: begin
                    if (lanes[2]) request_type[0] <= wdata[17:16];
                    if (lanes[1]) request_type[1] <= wdata[9:8];
                end
                7'h60, 7'h64: source[selected] <= wdata;
                7'h61, 7'h65: destination[selected] <= wdata;
                7'h62, 7'h66: count[selected] <= wdata[23:0];
                7'h63, 7'h67: begin
                    ctrl[selected][15:2] <= wdata[15:2];
                    ctrl[selected][0] <= wdata[0];
                    if (seen_done[selected] && !wdata[1]) ctrl[selected][1] <= 0;
                    seen_done[selected] <= 0;
                end
                7'h68, 7'h6a: vectors[index[1]] <= wdata[6:0];
                7'h6c: begin
                    control[3] <= wdata[3];
                    control[0] <= wdata[0];
                    if (seen_fault[1] && !wdata[2]) control[2] <= 0;
                    if (seen_fault[0] && !wdata[1] && !nmi) control[1] <= 0;
                    seen_fault <= 0;
                end
                default: ;
            endcase
            case (phase)
                IDLE: begin
                    if (!running || !requests[next_ch]) continuing <= 0;
                    if (start) begin
                        if (misaligned) begin
                            control[2] <= 1;
                            error <= 1;
                        end else begin
                            channel <= next_ch;
                            phase <= READ;
                            word_no <= 0;
                            latched[next_ch] <= 0;
                        end
                    end
                end
                READ: if (ready) begin
                    buffer[word_no] <= size == 0 ? {4{byte_data}} :
                                       size == 1 ? {2{half_data}} : result;
                    word_no <= final_word ? 0 : word_no + 1'd1;
                    if (final_word) phase <= WRITE;
                end
                WRITE: if (ready) begin
                    word_no <= word_no + 1'd1;
                    if (final_word) begin
                        source[channel] <= advance(src, block ? 2'b01 : ctrl[channel][13:12], amount);
                        destination[channel] <= advance(dst, ctrl[channel][15:14], amount);
                        count[channel] <= remaining;
                        prefer_one <= !channel;
                        ctrl[channel][1] <= remaining == 0;
                        continuing <= ctrl[channel][4] && remaining != 0;
                        phase <= IDLE;
                    end
                end
                default: phase <= IDLE;
            endcase
        end
    end
endmodule
