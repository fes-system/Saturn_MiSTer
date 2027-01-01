// SPDX-License-Identifier: GPL-3.0-or-later
// Check the memory client boundary. No raster, request,
// latency, data or stop scheduling assumptions after cold reset.
module raster_check (
    input wire clk,reset,stopped,wait_in,returned,
    input wire [63:0] data,
    input wire [8:0] x,y,
    input wire ce_pix,pixel,
    input wire [15:0] mode,bgon,control,mpofn,prina,map0,map1,pattern_size,
    input wire [9:0] scroll_x,scroll_y,
    input wire [8:0] other_x,
    input wire [7:0] other_y,
    output wire [7:0] reached
);
    wire request, pending, discard, busy, missed;
    wire [28:0] address;
    wire [15:0] ready;
`ifdef BITMAP
    assign ready[15:4]=12'd0;
    fes_saturn_boot_bitmap display(
        .clk,.reset,.stopped,.x,.y,.pixel,.ce_pix,.mode,.bgon,.chctla(control),.prina,.mpofn,
        .scroll_x0(scroll_x[8:0]),.scroll_y0(scroll_y[7:0]),
        .scroll_x1(other_x),.scroll_y1(other_y),
        .mem_read(request),.mem_address(address),.mem_wait(wait_in),
        .mem_return(returned),.mem_rdata(data),.missed,
        .discard,.busy,.accepted(pending),.valid0(ready[1:0]),.valid1(ready[3:2]));
`else
    // The top-level NBG3 parameter is fixed before exposing state.
    fes_saturn_boot_cells display(
        .clk,.reset,.stopped,.x,.y,.pixel,.ce_pix,.mode,.bgon,.chctlb(control),
        .mpofn,.mpabn(map0),.mpcdn(map1),.plsz(pattern_size),.pncn(prina),
        .scroll_x,.scroll_y,.req(request),.address,.wait_req(wait_in),.returned,.data,
        .missed,.discard,.ready,.active(busy),.pending);
`endif
    reg known=0;
    reg inflight,held,cancelling,after_stop,post,sticky,resumed;
    reg [28:0] previous;
    wire grant=request && !wait_in;
    always @(posedge clk) begin
        known <= 1;
        if(reset) begin
            inflight<=0;
            held<=0;
            after_stop<=1;
            cancelling<=0;
            sticky<=0;
            post<=0;
            resumed<=0;
        end else begin
            held<=request && wait_in;
            previous<=address;
            inflight<=grant || (inflight && !returned);
            after_stop<=stopped;
            sticky<=missed && !stopped;
            cancelling<=(stopped || cancelling) && (request || (inflight && !returned));
            post<=inflight && returned && (stopped || cancelling);
            if(post)resumed<=1;
        end
    end
    always @* if(known)begin
        assert(inflight==pending);
        assert(discard==cancelling);
        assert(!inflight || !request);
        assert(busy==(inflight || request));
        if(held)assert(request && address==previous);
        if(cancelling)assert((request || inflight) && !ready);
        if(after_stop)assert(!missed && !ready);
        if(post)assert(!busy && !ready && !discard);
        if(sticky)assert(missed);
    end
    assign reached[0]=known && stopped && request && wait_in;
    assign reached[1]=known && !stopped && cancelling && held && grant;
    assign reached[2]=known && !stopped && cancelling && inflight && !returned;
    assign reached[3]=known && stopped && !cancelling && inflight && returned;
    assign reached[4]=known && post;
    assign reached[5]=known && resumed && grant && !stopped;
    assign reached[6]=known && inflight && !stopped && !cancelling && returned;
    assign reached[7]=known && stopped && grant && !held;
endmodule
