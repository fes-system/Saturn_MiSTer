// SPDX-License-Identifier: GPL-3.0-or-later
module fes_sh2_intc (
    input  wire clk, reset, write,
    input  wire [6:0] index,
    input  wire [3:0] lanes,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    input  wire nmi_pin, nmi_ack,
    input  wire [3:0] external_level,
    input  wire [6:0] external_vector,
    input  wire div_irq, watchdog_irq, refresh_irq,
    input  wire [1:0] dma_irq,
    input  wire [2:0] frt_irq,
    input  wire [3:0] sci_irq,
    input  wire [6:0] div_vector, dma_vector0, dma_vector1,
    output reg nmi,
    output reg [3:0] level,
    output reg [6:0] irq_vector
);
    reg [15:0] ipra, iprb;
    reg [15:0] vcra, vcrb, vcrc, vcrd, vcrwdt;
    reg nmi_rising, vector_mode, last_nmi;
    wire [31:0] mask = {{8{lanes[3]}}, {8{lanes[2]}}, {8{lanes[1]}}, {8{lanes[0]}}};
    wire [31:0] merged = (rdata & ~mask) | (wdata & mask);
    always @* case (index)
        7'h18: rdata = {iprb, vcra};
        7'h19: rdata = {vcrb, vcrc};
        7'h1a: rdata = {vcrd, 16'b0};
        7'h38: rdata = {nmi_pin, 6'b0, nmi_rising, 7'b0, vector_mode, ipra};
        7'h39: rdata = {vcrwdt, 16'b0};
        default: rdata = 0;
    endcase
    always @(posedge clk) begin
        last_nmi <= nmi_pin;
        if (reset) begin
            ipra <= 0; iprb <= 0;
            vcra <= 0; vcrb <= 0; vcrc <= 0; vcrd <= 0; vcrwdt <= 0;
            nmi_rising <= 0; vector_mode <= 0; nmi <= 0;
        end else begin
            if (nmi_ack) nmi <= 0;
            if (last_nmi != nmi_pin && nmi_pin == nmi_rising) nmi <= 1;
            if (write) case (index)
                7'h18: {iprb, vcra} <= merged & 32'hff007f7f;
                7'h19: {vcrb, vcrc} <= merged & 32'h7f7f7f7f;
                7'h1a: vcrd <= merged[31:16] & 16'h7f00;
                7'h38: begin
                    nmi_rising <= merged[24];
                    vector_mode <= merged[16];
                    ipra <= merged[15:0] & 16'hfff0;
                end
                7'h39: vcrwdt <= merged[31:16] & 16'h7f7f;
                default: ;
            endcase
        end
    end

    // Resolve equal levels in the order of SH7604 table 5.4. A source
    // stays asserted until its own status is cleared by software.
    task automatic consider(input pending, input [3:0] priority_level, input [6:0] vec);
        if (pending && priority_level > level) begin
            level = priority_level;
            irq_vector = vec;
        end
    endtask
    always @* begin
        level = external_level;
        irq_vector = vector_mode ? external_vector : {4'b1000, external_level[3:1]};
        consider(div_irq, ipra[15:12], div_vector);
        consider(|dma_irq, ipra[11:8], dma_irq[0] ? dma_vector0 : dma_vector1);
        consider(watchdog_irq || refresh_irq, ipra[7:4],
                 watchdog_irq ? vcrwdt[14:8] : vcrwdt[6:0]);
        consider(|sci_irq, iprb[15:12], sci_irq[3] ? vcra[14:8] :
                 sci_irq[2] ? vcra[6:0] : sci_irq[1] ? vcrb[14:8] : vcrb[6:0]);
        consider(|frt_irq, iprb[11:8], frt_irq[2] ? vcrc[14:8] :
                 frt_irq[1] ? vcrc[6:0] : vcrd[14:8]);
    end
endmodule
