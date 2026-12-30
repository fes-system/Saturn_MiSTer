// SPDX-License-Identifier: GPL-3.0-or-later
// FES Saturn controller regression. Timing signoff is separate.
`timescale 1ps/1ps
module sdr_tb;
    logic clk=0, capture_clock=0, init=1;
    int half_period, high_count_ps;
    initial begin
        if (!$value$plusargs("half=%d",half_period)) $fatal(1,"need half");
        if (!$value$plusargs("high=%d",high_count_ps)) $fatal(1,"need high");
        fork
            forever #(half_period) clk=~clk;
            begin
                #(high_count_ps);
                forever #(half_period) capture_clock=~capture_clock;
            end
        join
    end
    wire [15:0] dq;
    bit [15:0] word;
    bit oe;
    assign dq=oe ? word : 'z;
    wire ncs,nras,ncas,nwe;
    wire [1:0] bank;
    wire [12:0] addr;
    wire [31:0] a0,a1,b0,b1;
    wire [15:0] q;
    wire ready;
    bit rd;
    bit [7:0] line_address;
    bit [7:0] pending_sound;
    bit [7:0] vdp_epoch;
    int checked, sound_checks;
    bit selected_sync;
    sdram1 dut (.clk(clk), .capture_clock(capture_clock), .init(init), .sync(selected_sync),
        .SDRAM_DQ(dq), .SDRAM_A(addr), .SDRAM_BA(bank),
        .SDRAM_nCS(ncs), .SDRAM_nRAS(nras), .SDRAM_nCAS(ncas), .SDRAM_nWE(nwe),
        .addr_a0({9'b0,line_address}),
        .addr_a1({8'b0,line_address+8'd2}),
        .addr_b0({9'b0,line_address+8'd4}),
        .addr_b1({8'b0,line_address+8'd6}),
        .rd_a(1),.rd_b(1),.wr_a(0),.wr_b(0),.din_a(0),.din_b(0),
        .dout_a0(a0),.dout_a1(a1),.dout_b0(b0),.dout_b1(b1),
        .ch2addr({11'd0,pending_sound}),.ch2rd(rd),.ch2wr(0),.ch2din(0),.ch2rdy(ready),.ch2dout(q));
    // The chip latches the command half a cycle after launch. Drive the
    // requested data at CAS 3 plus 5 ns and tri-state between reads.
    bit [16:0] pipeline[3];
    always @(negedge clk) begin
        pipeline[2]=pipeline[1];
        pipeline[1]=pipeline[0];
        pipeline[0]={!ncs && {nras,ncas,nwe}==3'b101, 6'h35,bank,addr[7:0]};
        #5000;
        oe=pipeline[2][16];
        word=pipeline[2][15:0];
    end
    initial begin
        repeat(10) @(negedge clk);
        init=0;
        repeat(1200) @(negedge clk);
        // Put a dot boundary every sixteen memory clocks; the controller
        // samples the request vector on the last tick of the old dot.
        repeat(120) begin
            while(dut.st_num!=14) @(negedge clk);
            line_address += 8;
            // Ready acknowledges acceptance, not data. Check the word
            // separately at the next request, sixteen controller ticks later.
            if (checked && (!ready || q !== {8'hd6,pending_sound}))
                $fatal(1,"SCSP request missed the next dot %d %h %d",checked,q,pending_sound);
            if(checked) sound_checks++;
            pending_sound = line_address + 8'd1;
            rd=1;
            @(negedge clk);
            rd=0;
            while(dut.st_num!=7) @(negedge clk);
            if(checked && {a0,a1,b0,b1} !== {
                  8'hd4,vdp_epoch,8'hd4,vdp_epoch+8'd1,
                  8'hd4,vdp_epoch+8'd2,8'hd4,vdp_epoch+8'd3,
                  8'hd5,vdp_epoch+8'd4,8'hd5,vdp_epoch+8'd5,
                  8'hd5,vdp_epoch+8'd6,8'hd5,vdp_epoch+8'd7})
                $fatal(1,"failed VDP burst %d A=%h/%h B=%h/%h",checked,a0,a1,b0,b1);
            checked++;
            vdp_epoch=line_address;
            selected_sync=1;
            repeat(2) @(negedge clk);
            selected_sync=0;
            repeat(4) @(negedge clk);
        end
        if(checked!=120 || sound_checks!=119) $fatal(1,"stalled request");
        $display("PASS changing addresses including wrap: %0d dots, %0d sound reads", checked,sound_checks);
        $finish;
    end
endmodule
