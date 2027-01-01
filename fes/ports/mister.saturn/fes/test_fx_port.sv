// SPDX-License-Identifier: GPL-3.0-or-later
// Follow an arbitrary sound RAM byte through the shared physical bus.
// Both masters can touch any address. Only the watched byte is modelled.
module test_fx_port (
    input wire clk,reset,flush,request,store,wait_word,deliver,
    input wire [17:0] location,
    input wire [15:0] payload,
    input wire main_read,main_write,
    input wire [28:0] main_address,
    input wire [63:0] main_data,other,
    input wire [7:0] main_mask
);
    (* anyconst *) reg [18:0] watched;
    wire [28:0] watched_word = {13'h60a,watched[18:3]};
    wire [2:0] byte_no = watched[2:0];
    reg [7:0] shadow;
    reg pending, selected, stalled;
    reg [28:0] held_address;
    reg [63:0] held_data;
    reg [7:0] held_mask;
    reg held_store;
    wire [63:0] keep = 64'hff << {byte_no,3'b000};
    wire [63:0] result = selected ? (other & ~keep) | ({8{shadow}} & keep) : other;
    wire response = pending && deliver;
    wire read_word, write_word, ready, main_wait, main_return;
    wire [28:0] address;
    wire [63:0] data;
    wire [7:0] mask;
    wire [15:0] returned;
    fes_saturn_boot_fx_port dut(.*);
    wire touch = address==watched_word;
    wire write = write_word && !wait_word;
    wire read = read_word && !wait_word;
    wire effect_read = read && (main_wait || !main_read);
    wire committed = main_write && !main_wait;
    wire updating = touch && write && mask[byte_no];
    wire observed = location==watched[18:1];
    wire [7:0] value = watched[0] ? returned[7:0] : returned[15:8];
    wire accessed = ready && !store && observed;
    reg mutated, fetching, cancelled;
    reg filled, invalidated;
    initial assume(reset);
    always @(posedge clk) begin
        if (reset) begin
            pending <= 0;
            stalled <= 0;
            fetching <= 0;
            cancelled <= 0;
            mutated <= 0;
            filled <= 0;
            invalidated <= 0;
        end else begin
            assume(!(main_read && main_write));
            if (!$past(reset)) begin
                if ($past((main_read || main_write) && main_wait))
                    assume({main_read,main_write,main_address,main_mask,main_data}==
                        $past({main_read,main_write,main_address,main_mask,main_data}));
                if ($past(request && !flush && !ready))
                    assume({request,store,location,payload}==$past({request,store,location,payload}));
            end
            if (read) begin
                pending <= 1;
                selected <= touch;
            end
            if (response) pending <= 0;
            if (stalled) begin
                assert((read_word || write_word) && address==held_address && write_word==held_store);
                if (write_word) assert(mask==held_mask && data==held_data);
            end
            assert(!(read_word && write_word));
            if (pending) assert(!read_word && !write_word);
            stalled <= (read_word || write_word) && wait_word;
            held_address <= address;
            held_store <= write_word;
            held_data <= data;
            held_mask <= mask;
            if (committed) assert(write && address==main_address && mask==main_mask && data==main_data);
            if (updating) begin
                shadow <= data[byte_no*8+:8];
                mutated <= 1;
            end
            if (ready) begin
                assert(request && !flush);
                if (store) begin
                    assert(write && !committed && address=={13'h60a,location[17:2]});
                    assert(mask==(8'h03 << {location[1:0],1'b0}));
                    assert(data=={4{payload[7:0],payload[15:8]}});
                end else if (observed) begin
                    assert(!updating);
                    assert(value==shadow);
                end
            end
            if (effect_read) fetching <= 1;
            if (flush && (fetching || effect_read) && !response) cancelled <= 1;
            if (response) begin
                fetching <= 0;
                cancelled <= 0;
            end
            if (cancelled) assert(!ready);
            if (accessed && response && fetching) filled <= 1;
            if (filled && updating && committed) invalidated <= 1;
            if (flush) begin
                filled <= 0;
                invalidated <= 0;
            end
            cover(accessed && !response && filled);
            cover(accessed && mutated && response && fetching && invalidated);
            cover(ready && store && observed && stalled);
            cover(cancelled && response && request && !flush);
            cover(accessed && main_return);
            cover(accessed && !response && committed && !touch);
        end
    end
endmodule
