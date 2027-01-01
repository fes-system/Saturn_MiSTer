// SPDX-License-Identifier: GPL-3.0-or-later
// FES Saturn: read-only target for the 512 KiB boot device. The SH7604
// holds its request until ready. The 16-bit memory accepts a one-cycle
// strobe and returns the halfword once busy is low on a subsequent edge.
module fes_saturn_boot_rom (
    input wire clk, reset,
    input wire valid, wr,
    input wire [31:0] addr,
    input wire [3:0] lanes,
    output wire selected, ready,
    output wire [31:0] rdata,
    output wire [18:1] word_address,
    output wire read_word,
    input wire busy,
    input wire [15:0] word_data
);
    // Strip the SH-2 segment bits. The fabric must arbitrate this target
    // against work RAM before the selected processor sees ready.
    assign selected = valid && !wr && addr[28:19] == 0 && |lanes;
    typedef enum logic [2:0] {IDLE, UPPER, REQUEST_LOWER, LOWER, RESPONSE} state_t;
    state_t state = IDLE;
    logic [31:0] result;
    wire start = selected && state == IDLE;
    wire low_half = state == LOWER || state == REQUEST_LOWER || (start && !(|lanes[3:2]));
    assign word_address = {addr[18:2], low_half};
    assign read_word = !reset && !busy && (start || state == REQUEST_LOWER);
    assign ready = !reset && state == RESPONSE;
    assign rdata = result;

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            result <= 0;
        end else case (state)
            IDLE: if (read_word) begin
                result <= 0;
                state <= low_half ? LOWER : UPPER;
            end
            UPPER: if (!busy) begin
                result[31:16] <= word_data;
                state <= |lanes[1:0] ? REQUEST_LOWER : RESPONSE;
            end
            REQUEST_LOWER: if (read_word) state <= LOWER;
            LOWER: if (!busy) begin
                result[15:0] <= word_data;
                state <= RESPONSE;
            end
            RESPONSE: state <= IDLE;
            default: state <= IDLE;
        endcase
    end
endmodule
