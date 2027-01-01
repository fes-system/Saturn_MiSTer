// SPDX-License-Identifier: GPL-3.0-or-later
// SH7604 user-break observation point at the CPU and DMA interfaces.
module fes_sh2_break (
    input  wire clk, reset, accepted, execute,
    input  wire reg_write,
    input  wire [3:0] index,
    input  wire [3:0] lanes,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    input  wire transfer, dma, fetch, wr,
    input  wire [31:0] addr, data,
    input  wire [3:0] mask,
    output reg request
);
    reg [31:0] location [0:1], ignore_addr [0:1];
    reg [7:0] select_cycle [0:1];
    reg [31:0] expected, ignore_data;
    reg [15:0] control_reg;
    reg delayed;
    wire [15:0] half_data = addr[1] ? data[15:0] : data[31:16];
    wire [1:0] width_code = &mask ? 3 : (&mask[3:2] || &mask[1:0]) ? 2 : 1;
    wire [31:0] operand = width_code == 3 ? data : {16'b0, half_data};
    wire [31:0] compare_mask = width_code == 3 ? 32'hffffffff :
                               width_code == 2 ? 32'h0000ffff :
                               addr[0] ? 32'h000000ff : 32'h0000ff00;
    wire equal_data = ((expected ^ operand) & ~ignore_data & compare_mask) == 0;
    wire [1:0] match_channel;
    for (genvar i = 0; i < 2; i = i + 1) begin : conditions
        wire [7:0] mode = select_cycle[i];
        assign match_channel[i] = transfer && mode[dma ? 7 : 6] &&
            mode[fetch ? 4 : 5] && mode[wr ? 3 : 2] &&
            (mode[1:0] == 0 || mode[1:0] == width_code) &&
            ((location[i] ^ addr) & ~ignore_addr[i]) == 0;
    end
    wire first = match_channel[0] && !control_reg[4];
    wire second = match_channel[1] && (!control_reg[4] || |control_reg[15:14]) &&
                  (!control_reg[3] || equal_data);
    wire [31:0] enables = {{8{lanes[3]}}, {8{lanes[2]}}, {8{lanes[1]}}, {8{lanes[0]}}};
    wire [31:0] merged = (rdata & ~enables) | (wdata & enables);
    always @* case (index)
        0, 8: rdata = location[index[3]];
        1, 9: rdata = ignore_addr[index[3]];
        2, 10: rdata = {8'b0, select_cycle[index[3]], 16'b0};
        12: rdata = expected;
        13: rdata = ignore_data;
        14: rdata = {control_reg, 16'b0};
        default: rdata = 0;
    endcase
    always @(posedge clk) begin
        if (reset) begin
            control_reg <= 0;
            request <= 0;
            delayed <= 0;
            expected <= 0;
            ignore_data <= 0;
            for (integer ch = 0; ch < 2; ch = ch + 1) begin
                location[ch] <= 0;
                ignore_addr[ch] <= 0;
                select_cycle[ch] <= 0;
            end
        end else begin
            if (reg_write) case (index)
                0, 8: location[index[3]] <= merged;
                1, 9: ignore_addr[index[3]] <= merged;
                2, 10: select_cycle[index[3]] <= merged[23:16];
                12: expected <= merged;
                13: ignore_data <= merged;
                14: control_reg <= (merged[31:16] & 16'h341c) |
                                   (merged[31:16] & control_reg & 16'hc0c0);
                default: ;
            endcase
            if (accepted) request <= 0;
            if (execute && delayed) begin request <= 1; delayed <= 0; end
            if (match_channel[0]) control_reg[dma ? 14 : 15] <= 1;
            if (second) control_reg[dma ? 6 : 7] <= 1;
            if (first || second) begin
                if (fetch && ((first && control_reg[10]) || (second && control_reg[2])))
                    delayed <= 1;
                else request <= 1;
            end
        end
    end
endmodule
