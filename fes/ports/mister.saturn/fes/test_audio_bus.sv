// SPDX-License-Identifier: GPL-3.0-or-later
// Drive every CPU bus pin independently. No CPU timing assumptions are
// needed for address partitioning or to hold a RAM command until done.
module test_audio_bus (
    input wire clk, reset, stopped,
    input wire [23:1] ab,
    input wire [15:0] out, memory, device,
    input wire as_n, uds_n, lds_n, rw, pins, drive, done,
    input wire [2:0] fc,
    output wire [7:0] reached
);
    wire request, wr, ram_request, ram_write;
    wire ack, discard;
    wire [23:1] addr;
    wire [18:1] ram_address;
    wire [1:0] lanes;
    wire [15:0] wdata, data;
    wire [15:0] rdata = ram_request ? memory : device;
    fes_saturn_boot_audio bus (.sample(),.level(3'b0),.halted(),.*);
    wire ram = addr < 23'h40000;
    wire strobes = pins && !as_n && !(uds_n && lds_n);
    wire issue = !request && !stopped && !ack && strobes && fc!=7 && (rw || drive);
    wire accept = request && done && !stopped && !discard && strobes;
    wire [42:0] held = {addr,wr,lanes,wdata,discard};
    reg observed = 0;
    always @(posedge clk) begin
        observed <= 1;
        if (observed) begin
            assert(!(ack && request));
            assert(ram_request==(request && ram));
            if (ram_request) begin
                assert(ram_address==addr[18:1]);
                assert(ram_write==wr);
            end
            if ($past(reset)) begin
                assert(!request && !ack && !discard);
                assert(!ram_write && ram_address==0);
                assert(data==0);
            end else begin
                assert(ack==($past(accept) || $past(ack && !stopped && strobes)));
                assert(data==($past(accept) ? $past(ram ? memory : device) : $past(data)));
                if ($past(issue)) begin
                    assert(request && !discard);
                    assert({addr,wr,lanes,wdata}==$past({ab,!rw,!uds_n,!lds_n,out}));
                end else if ($past(request)) begin
                    assert(request==$past(!done && (!stopped || ram)));
                    assert(discard==$past(discard || stopped));
                    assert(held[42:1]==$past(held[42:1]));
                end else assert(!request);
                if (!$past(issue && ab[23:19]==0))
                    assert({ram_address,ram_write}==$past({ram_address,ram_write}));
            end
        end
    end
    assign reached = {
        request && ram_request && ram_write && !done && &ram_address,
        ram_request && !ram_write && !done && ram_address==0,
        ram_request && stopped && !done,
        ram_request && discard && !stopped && done,
        request && !ram_request && addr[23:12]==12'h100 && wr,
        request && !ram_request && addr[23:12]==12'h100 && !wr && done,
        request && !ram_request && addr[23:19]==1 && stopped,
        ack && data!=0
    };
endmodule
