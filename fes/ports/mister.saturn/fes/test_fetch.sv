// SPDX-License-Identifier: GPL-3.0-or-later
// Independent client queues and a single outstanding DDR read.
module test_fetch (
    input wire clk,reset,
    input wire [2:0] offer,
    input wire wr,
    input wire [28:0] upstream, raster, pcm,
    input wire busy,done,
    output wire [7:0] witness
);
    reg [2:0] pending, owner;
    reg kind;
    reg [28:0] up, pg, au;
    wire [2:0] wait_bit, ack;
    wire [2:0] issued = pending & ~wait_bit;
    wire [2:0] requested = {pending[2:1],pending[0] && !kind};
    wire [2:0] reading = issued & requested;
    wire read,write;
    wire [28:0] location;
    wire return_data = done && |owner;
    fes_saturn_boot_fetch dut(
        .clk, .reset,
        .arb_read(requested[0]),.arb_write(pending[0] && kind),.arb_address(up),
        .arb_wait(wait_bit[0]),.arb_return(ack[0]),
        .raster_req(pending[1]),.raster_address(pg),.raster_wait(wait_bit[1]),.raster_return(ack[1]),
        .pcm_request(pending[2]),.pcm_address(au),.pcm_wait(wait_bit[2]),.pcm_return(ack[2]),
        .bus_read(read),.bus_write(write),.bus_address(location),.bus_wait(busy),.bus_return(return_data)
    );
    reg locked,held_write,held_pcm;
    reg [28:0] order;
    reg [2:0] finished;
    reg [1:0] defer;
    reg held_off;
`ifdef INDUCTIVE
    // Connected to observation points after flattening. These are only
    // assertions. No implementation state is constrained in the proof.
    (* anyseq, keep *) wire aa_locked, aa_held, aa_servicing, aa_outstanding;
    (* anyseq, keep *) wire rr_locked, rr_held, rr_servicing, rr_outstanding;
`endif
    // The top priority reader may have to wait for an older held
    // request. No second accepted operation can jump ahead of it.
    wire deferred_pcm = locked && pending[2] && issued[1];
    assign witness={&finished, held_off && issued[2], deferred_pcm, (pending==7 && busy && !locked && read),
                    return_data && owner[1] && pending[2], return_data && owner[0] && pending[1],
                    return_data && owner[2] && pending[0],locked && !busy && write};
    always @* if ($initstate) assume(reset);
    always @(posedge clk) begin
        if (reset) begin
            pending<=0;
            owner<=0;
            kind<=0;
            up<=0; pg<=0; au<=0; held_pcm<=0;
            locked<=0;
            finished<=0;
            defer<=0;
            held_off<=0;
        end else begin
            assert((owner & (owner-1'b1))==0);
            assert((issued & (issued-1'b1))==0);
            assert((owner & pending)==0);
            assert(ack==(return_data ? owner : 3'b000));
            assert(!(read && write));
            assert((|reading)==(read && !busy));
            assert((issued[0] && kind)==(write && !busy));
            if (owner!=0) assert(!read && !write);
            if (issued[0]) assert(location==up);
            if (issued[1]) assert(location==pg);
            if (issued[2]) assert(location==au);
            if (locked) begin
                assert({read,write,location}=={!held_write,held_write,order});
                if (!busy) assert(held_pcm==issued[2]);
            end
            if (pending[2] && !locked && !owner) begin
                assert(read && location==au);
                if (!busy) assert(issued[2]);
            end
            if (pending!=0 && !owner) assert(read || write);
            assert(defer<=1);
`ifdef INDUCTIVE
            assert(rr_outstanding==owner[0] && rr_servicing==owner[1]);
            assert(aa_outstanding==|owner[1:0] && aa_servicing==owner[2]);
            assert(!locked || owner==0);
            assert(aa_locked==(locked && held_pcm));
            assert(aa_held==(locked && !held_pcm));
            assert(!aa_locked || pending[2]);
            assert(!(rr_locked && rr_held));
            if (rr_locked || rr_held) assert(owner[1:0]==0);
            if (rr_locked) assert(pending[1]);
            if (rr_held) assert(pending[0]);
            if (aa_held) assert(defer==0 && (rr_locked || rr_held));
            if (defer!=0) assert(pending[2]);
`endif
            // Accepted requests leave the per-client queue. Reads cannot
            // enqueue a fresh command until the physical return cycle.
            for(integer i=0;i<3;i=i+1)begin
                if (!pending[i] && !owner[i]) begin
                    pending[i]<=offer[i];
                    if (i==0) begin kind<=wr; up<=upstream; end
                    if (i==1) pg<=raster;
                    if (i==2) au<=pcm;
                end else if (issued[i]) pending[i]<=0;
            end
            if (|reading) owner<=reading;
            else if (return_data) owner<=0;
            finished<=finished|ack;
            locked<=(read||write)&&busy;
            if (!locked) held_pcm<=pending[2];
            held_write<=write;
            order<=location;
            if (!pending[2] || issued[2]) begin defer<=0; held_off<=0; end
            else if (|issued) begin defer<=defer+1'b1; held_off<=1; end
        end
    end
endmodule
