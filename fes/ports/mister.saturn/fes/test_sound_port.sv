// SPDX-License-Identifier: GPL-3.0-or-later
// Independent transaction scoreboard. Allow either master to request at
// any time except when it must keep its own current command stable.
module test_sound_port (
    input wire clk, reset, main_read, main_write,
    input wire [28:0] main_address,
    input wire [63:0] main_data,
    input wire [7:0] main_mask,
    input wire request, wr,
    input wire [18:1] addr,
    input wire [15:0] wdata,
    input wire [1:0] lanes,
    input wire wait_word, response,
    input wire [63:0] result,
    output wire [5:0] witness
);
    wire main_wait, main_return, done;
    wire [15:0] rdata;
    wire read_word, write_word;
    wire [28:0] address;
    wire [63:0] data;
    wire [7:0] mask;
    fes_saturn_sound_port arbiter (.*);
    reg past_valid, primary, busy;
    reg owe_main, owe_sound;
    wire main = main_read || main_write;
    wire offered = read_word || write_word;
    wire accepted = offered && !wait_word;
    wire awarded = main && !main_wait;
    assign witness = reset ? 6'd0 :
        {owe_main && accepted && request,owe_sound && accepted && main,
         main_return,done && response,write_word && done,main && request && wait_word && offered};

    always @(posedge clk) begin
        past_valid <= !reset;
        if (reset) begin
            primary <= 0;
            busy <= 0;
            owe_main <= 0;
            owe_sound <= 0;
        end else begin
            // If a request loses an arbitration, it must win the next
            // accepted command, even across a stall or a read response.
            if (accepted) begin
                assert(!owe_main || awarded);
                assert(!owe_sound || !awarded);
                owe_main <= main && !awarded;
                owe_sound <= request && awarded;
            end
            if (read_word && !wait_word) begin
                primary <= awarded;
                busy <= 1;
            end
            if (response) busy <= 0;
        end
        if (!reset) begin
            assume(!(main_read && main_write));
            assume(!response || busy);
            if (busy && primary) assume(!main);
            if (past_valid && $past(main && main_wait))
                assume({main_read,main_write,main_address,main_data,main_mask} ==
                    $past({main_read,main_write,main_address,main_data,main_mask}));
            if (past_valid && $past(request && !done))
                assume({request,wr,addr,wdata,lanes}==$past({request,wr,addr,wdata,lanes}));
            assert(!(read_word && write_word));
            assert(offered == (!busy && (request || main)));
            assert(!awarded || accepted);
            assert(main_return == (response && primary));
            assert(done == ((accepted && !awarded && write_word) || (response && !primary)));
            if (past_valid && $past(offered && wait_word))
                assert({read_word,write_word,address,data,mask}==$past({read_word,write_word,address,data,mask}));
            if (accepted && awarded)
                assert({read_word,write_word,address,data,mask}==
                       {main_read,main_write,main_address,main_data,main_mask});
            if (response && !primary) begin
                assert(request && !wr);
                for (integer n=0;n<4;n=n+1) if (addr[2:1]==n)
                    assert(rdata=={result[n*16+:8],result[n*16+8+:8]});
            end
            if (accepted && !awarded) begin
                assert(request && (wr==write_word));
                assert(address==29'h60a0000+{13'd0,addr[18:3]});
                for (integer n=0;n<4;n=n+1) begin
                    assert(mask[n*2+:2]==(addr[2:1]==n ? {lanes[0],lanes[1]} : 2'b00));
                    assert(data[n*16+:16]=={wdata[7:0],wdata[15:8]});
                end
            end
        end
    end
endmodule
