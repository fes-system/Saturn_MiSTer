// SPDX-License-Identifier: GPL-3.0-or-later
// Delay taps live in the regular SCSP RAM. Each 64-bit fetch can
// supply the next three samples as the ring pointer decrements. All
// stores are write-through. A collision can only evict a complete line.
module fes_saturn_boot_fx_port (
    input wire clk, reset, flush,
    input wire main_read, main_write,
    input wire [28:0] main_address,
    input wire [63:0] main_data,
    input wire [7:0] main_mask,
    output wire main_wait, main_return,
    input wire request, store,
    input wire [17:0] location,
    input wire [15:0] payload,
    output wire ready,
    output wire [15:0] returned,
    output wire read_word, write_word,
    output wire [28:0] address,
    output wire [63:0] data,
    output wire [7:0] mask,
    input wire wait_word, response,
    input wire [63:0] result
);
    function automatic [6:0] hash(input [15:0] word);
        hash = word[6:0] ^ word[13:7] ^ {2'd0,word[15:14],3'd0};
    endfunction
    localparam [1:0] IDLE=0, CHECK=1, ACCESS=2;
    reg [1:0] state;
    reg [127:0] valid;
    (* ramstyle = "MLAB" *) reg [79:0] lines [0:127];
    reg [79:0] buffer;
    reg [17:0] target;
    reg [15:0] word;
    reg [6:0] idx;
    reg wr, discard;
    wire done;
    wire [15:0] reply;
    wire snoop = write_word && !wait_word && address[28:16]==13'h60a;
    wire [6:0] dirty = hash(address[15:0]);
    wire hit = state==CHECK && valid[idx] && buffer[79:64]==target[17:2] && !(snoop && dirty==idx);
    wire [15:0] cached = buffer[target[1:0]*16+:16];
    assign ready = !reset && !flush && !discard && (hit || (state==ACCESS && done));
    assign returned = hit ? {cached[7:0],cached[15:8]} : reply;
    fes_saturn_sound_port arbiter (
        .clk, .reset, .main_read, .main_write, .main_address, .main_data, .main_mask, .main_wait, .main_return,
        .request(state==ACCESS), .wr, .addr(target), .wdata(word), .lanes(2'b11),
        .done, .rdata(reply), .read_word, .write_word, .address, .data, .mask, .wait_word, .response, .result
    );
    always @(posedge clk) begin
        buffer <= lines[hash(location[17:2])];
        if (state==ACCESS && done && !wr && ready) lines[idx] <= {target[17:2],result};
        if (reset) begin
            state <= IDLE;
            valid <= 0;
            discard <= 0;
        end else begin
            if (state==ACCESS && done && !wr && ready) valid[idx] <= 1;
            if (snoop) valid[dirty] <= 0;
            if (flush) valid <= 0;
            // Keep a stalled bus command until accepted, even when a
            // warm restart cancels the effect. Drain its response once.
            if (flush && state==ACCESS) discard <= 1;
            case (state)
                IDLE: if (request && !flush) begin
                    target <= location;
                    word <= payload;
                    idx <= hash(location[17:2]);
                    wr <= store;
                    discard <= 0;
                    state <= store ? ACCESS : CHECK;
                end
                CHECK: state <= hit || flush ? IDLE : ACCESS;
                ACCESS: if (done) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
