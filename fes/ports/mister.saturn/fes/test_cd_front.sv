// SPDX-License-Identifier: GPL-3.0-or-later
// Independent mailbox model. Shorten only the interval used by this proof.
// Every drive tick, CPU address, access type, drive event and reply is free.
module test_cd_front(
    input wire clk, reset, tick, valid, wr,
    input wire [31:0] addr, wdata,
    input wire [3:0] lanes,
    input wire complete,
    input wire [63:0] result, report,
    input wire [15:0] events,
    output wire [5:0] witness
);
    wire selected, irq, request;
    wire [31:0] rdata;
    wire [63:0] parameters;
    fes_saturn_boot_cd #(.CLOCK_HZ(180)) target (.*);
    localparam [1:0] READY=0, STAGE=1, WAITING=2, RESPONSE=3;
    reg [1:0] mode, remaining;
    reg [63:0] bank, args;
    reg [15:0] status, mask;
    wire [15:0] store=wdata[31:16];
    wire [31:0] offset=(addr & ~32'h20000000) - 32'h05890000;
    wire regs = (offset==8 || offset==12);
    wire words = (offset==24 || offset==28 || offset==32 || offset==36);
    wire fire = !reset && valid && lanes==12 && (regs || (words && (!wr || mode!=WAITING)));
    wire send = fire && wr && words;
    wire refresh = tick && remaining==1 && mode==READY && !send;
    wire [15:0] expected = offset==8 ? status : offset==12 ? mask :
         offset==24 ? bank[63:48] : offset==28 ? bank[47:32] :
         offset==32 ? bank[31:16] : bank[15:0];
    wire [15:0] with_event = (fire && wr && offset==8 ? store & status : status) | events;
    assign witness = reset ? 0 :
       {refresh && fire && wr && offset==8 && !store[10],
        send && tick && remaining==1,
        mode==WAITING && !tick && complete,
        mode==RESPONSE && fire && !wr && offset==36,
        mode==STAGE && tick && remaining==1,
        mode==WAITING && tick && remaining==1 && complete};
    always @(posedge clk) begin
        if (reset) begin
            mode <= RESPONSE;
            remaining <= 3;
            bank <= 64'h004344424c4f434b;
            args <= 0;
            status <= 16'h03c1;
            mask <= 0;
        end else begin
            if (tick) remaining <= remaining==1 ? 3 : remaining-1;
            if (fire && wr && offset==12) mask <= store;
            if (send) begin
                mode <= offset==36 ? WAITING : STAGE;
                case (offset)
                    24: args[63:48] <= store;
                    28: args[47:32] <= store;
                    32: args[31:16] <= store;
                    36: args[15:0]  <= store;
                endcase
            end
            if (mode==RESPONSE && fire && !wr && offset==36) mode <= READY;
            if (send && offset==36) status <= with_event & 16'hfffe;
            else if (mode==WAITING && tick && complete) begin
                bank <= result;
                mode <= RESPONSE;
                status <= with_event | 1;
            end else if (refresh) begin
                bank <= {report[63:62],1'b1,report[60:0]};
                status <= with_event | 16'h400;
            end else status <= with_event;
        end
    end
    always @* begin
        assert(selected==fire);
        if (!reset) begin
            assert(irq==|(status & mask));
            assert(request==(mode==WAITING));
            assert(parameters==args);
            if (fire && !wr) assert(rdata=={expected,16'h0});
        end
    end
endmodule
