// SPDX-License-Identifier: GPL-3.0-or-later
// SCU manual 3.5: blanking and system manager sources, IMS and IST. Preserve other mask
// bits for software. A zero in IST clears a latched request.
module fes_saturn_boot_irq (
    input wire clk, reset, hblank, vblank, status_irq, sound_irq, draw_done, accepted,
    input wire [2:0] dma_done,
    input wire dsp_end,
    input wire valid, wr,
    input wire [31:0] addr, wdata,
    input wire [3:0] lanes,
    output wire selected,
    output wire [31:0] rdata,
    output wire [3:0] level,
    output wire [6:0] vector
);
    reg prior_h, prior_v, prior_sound;
    reg [31:0] mask;
    // ST-097-R5 section 3.5. Sound request uses IMS/IST bit 6 and
    // precedes the SMPC. A held request has one edge until acknowledged
    // at its source or masked there and subsequently reasserted.
    // Table 2.1 assigns DMA level 2, 1, 0 to bits 9, 10, 11 respectively.
    reg [9:0] pending;
    wire [9:0] events = {draw_done,dma_done[0],dma_done[1],dma_done[2],status_irq,sound_irq && !prior_sound,dsp_end,
                         hblank && !prior_h, !vblank && prior_v, vblank && !prior_v};
    wire [9:0] enabled = pending & ~{mask[13],mask[11:9],mask[7:5],mask[2:0]};
    wire [9:0] winner = enabled & (~enabled+1'b1);
    assign level = winner[0] ? 15 : winner[1] ? 14 : winner[2] ? 13 :
                   winner[3] ? 10 : winner[4] ? 9 : winner[5] ? 8 : winner[6] || winner[7] ? 6 :
                   winner[8] ? 5 : winner[9] ? 2 : 0;
    assign vector = winner[0] ? 7'h40 : winner[1] ? 7'h41 : winner[2] ? 7'h42 :
                    winner[3] ? 7'h45 : winner[4] ? 7'h46 : winner[5] ? 7'h47 :
                    winner[6] ? 7'h49 : winner[7] ? 7'h4a : winner[8] ? 7'h4b : winner[9] ? 7'h4d : 0;
    assign selected = valid && !reset && addr[31:30]==0 && addr[28:3]==26'h0bfc014 &&
                      addr[1:0]==0 && lanes==15;
    assign rdata = addr[2] ? {18'd0,pending[9],1'b0,pending[8:6],1'b0,pending[5:3],2'b0,pending[2:0]} : mask;
    wire [9:0] keep = selected && wr && addr[2] ? {wdata[13],wdata[11:9],wdata[7:5],wdata[2:0]} : 10'h3ff;
    reg [9:0] prior_winner;
    always @(posedge clk) begin
        if (reset) begin
            prior_h <= 0;
            prior_v <= 0;
            prior_sound <= 0;
            prior_winner <= 0;
            mask <= 32'h0000bfff;
            pending <= 0;
        end else begin
            prior_h <= hblank;
            prior_v <= vblank;
            prior_sound <= sound_irq;
            prior_winner <= winner;
            if (selected && wr && !addr[2]) mask <= wdata;
            pending <= events | (pending & keep & ~(accepted ? prior_winner : 10'd0));
        end
    end
endmodule
