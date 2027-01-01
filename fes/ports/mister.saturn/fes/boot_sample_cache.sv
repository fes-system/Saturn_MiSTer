// SPDX-License-Identifier: GPL-3.0-or-later
// PCM fetches use the very same backing store as both CPUs. A cache
// line is one complete DDR word, with the first sample in its low lanes.
// Snoop accepted writes anywhere in the sound RAM window, from either
// processor or either DMA engine. A tag collision can only evict a line.
module fes_saturn_boot_sample_cache (
    input wire clk, reset, flush,
    input wire fetch,
    input wire [18:0] byte_address,
    output wire ready,
    output wire [15:0] value,
    input wire write,
    input wire [28:0] write_address,
    output wire request,
    output wire [28:0] address,
    input wire stalled, returned,
    input wire [63:0] data
);
    function automatic [5:0] hash(input [15:0] word);
        hash = word[5:0] ^ word[11:6] ^ {word[15:12],2'd0};
    endfunction
    localparam [2:0] IDLE=0, CHECK=1, ISSUE=2, WAIT_DATA=3;
    reg [2:0] state;
    reg [63:0] valid;
    reg [79:0] lines [0:63];
    reg [79:0] line;
    reg [15:0] tag;
    reg [5:0] index;
    reg [1:0] lane;
    reg discard;
    wire snoop = write && write_address[28:16]==13'h60a;
    wire [5:0] target = hash(write_address[15:0]);
    wire hit = state==CHECK && valid[index] && line[79:64]==tag && !(snoop && target==index);
    wire response = state==WAIT_DATA && returned;
    assign request = state==ISSUE;
    assign address = {13'h60a,tag};
    assign ready = !reset && !flush && !discard && (hit || response);
    wire [63:0] word = hit ? line[63:0] : data;
    wire [15:0] pair = word[lane*16+:16];
    assign value = {pair[7:0],pair[15:8]};
    always @(posedge clk) begin
        line <= lines[hash(byte_address[18:3])];
        if (response && ready) lines[index] <= {tag,data};
        if (reset) begin
            state <= IDLE;
            valid <= 0;
            discard <= 0;
        end else begin
            if (response && ready) valid[index] <= 1;
            if (snoop) valid[target] <= 0;
            if (flush) valid <= 0;
            // A front-panel restart invalidates the client's request, but
            // must drain a granted DDR read before a new client can use it.
            if (flush && (state==ISSUE || state==WAIT_DATA)) discard <= 1;
            case (state)
                IDLE: if (fetch && !flush) begin
                    tag <= byte_address[18:3];
                    index <= hash(byte_address[18:3]);
                    lane <= byte_address[2:1];
                    discard <= 0;
                    state <= CHECK;
                end
                CHECK: state <= hit || flush ? IDLE : ISSUE;
                ISSUE: if (!stalled) state <= WAIT_DATA;
                WAIT_DATA: if (returned) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
