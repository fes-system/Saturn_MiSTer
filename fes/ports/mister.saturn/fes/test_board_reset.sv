// SPDX-License-Identifier: GPL-3.0-or-later
// Expose the cache and console ports. The reference counts remaining
// accepted writes, independently of the RTL's ascending clear address.
module warm_formal(input wire clk,reset,status,loaded,reading,writing,busy,upload,
                   input wire [28:0] address, input wire [63:0] data,
                   input wire [7:0] lanes, output wire [7:0] witness);
    wire pending,cpu,wait_out,rd,wr,upload_wait,cleared;
    wire [19:0] cursor;
    wire [63:0] store;
    wire [28:0] location;
    wire [7:0] mask;
    fes_saturn_board board(
        .clk,.reset,.cpu_reset(status),.console_loaded(loaded),
        .console_ram_read(reading),.console_ram_write(writing),
        .console_ram_address(address),.console_ram_wdata(data),.console_ram_mask(lanes),
        .console_upload_wait(upload),.upload_wait,.write_data(store),.mask,
        .strips_stalled(busy),.console_ram_wait(wait_out),
        .strips_req_read(rd),.strips_req_write(wr),.strips_req_address(location),
        .console_cpu_reset(cpu),.reset_pending(pending),.cursor,.clear_done(cleared));

    localparam [1:0] RUN=0,DRAIN=1,HOLD=2;
    reg [1:0] spec;
    reg [19:0] remaining;
    wire sweep = loaded && !reset && remaining!=0;
    wire waiting = busy && (reading || writing);
    reg past=0,ended,heard;
    reg [1:0] stalled;
    always @(posedge clk) begin
        past<=1;
        if(reset || !loaded) begin
            spec<=HOLD;
            remaining<=20'ha2000;
            stalled<=0;
            ended<=0;
            heard<=0;
        end else begin
            if (sweep && !busy) remaining<=remaining-1'b1;
            if (remaining!=0 && (remaining!=1 || busy)) spec<=HOLD;
            else if (spec==HOLD) spec<=status ? HOLD : RUN;
            else if (status || spec==DRAIN) spec<=waiting ? DRAIN : HOLD;
            else spec<=RUN;
            if (spec==DRAIN && waiting) stalled<=stalled==3 ? 3 : stalled+1;
            else stalled<=0;
            ended<=spec==DRAIN && !status && !busy;
            heard<=heard || (spec==HOLD && remaining==0);
        end
    end
    always @* if(past)begin
        assert(remaining<=20'ha2000);
        assert(cursor==(remaining==0 ? 20'hb1fff : 20'hb2000-remaining));
        assert(cleared==(remaining==0));
        assert(spec!=3 && (remaining==0 || spec==HOLD));
        assert(cpu==(spec==HOLD));
        assert(pending==(spec==DRAIN));
        assert(upload_wait==(upload || sweep));
        assert(wait_out==(busy || sweep));
        assert(rd==(reading && !sweep));
        assert(wr==(writing || sweep));
        assert(location==(sweep ? 29'h060b2000-remaining : address));
        assert(mask==(sweep ? 8'hff : lanes));
        assert(store==(sweep ? {64{remaining<=20'h2000}} : data));
        if(ended) assert(cpu);
    end

    // Cover traces begin at the very last clear word. The induction
    // above starts at reset and includes all preceding clear writes.
    wire final_word = !reset && loaded && !cleared && cursor==20'hb1fff &&
                      cpu && !pending && !busy && spec==HOLD && remaining==1 &&
                      !heard && !ended && stalled==0;
    reg boundary;
    always @(posedge clk) if (!past) boundary<=final_word;
    assign witness={8{past && boundary}} & {
        pending && !status && stalled==3,
        pending && !busy && reading && !writing,
        pending && !busy && writing && !reading,
        cpu && ended && !status,
        !status && cpu && busy && cleared,
        pending && reset,
        heard && pending && cleared,
        cleared && status && busy && !reading && !writing && !cpu};
endmodule
