// SPDX-License-Identifier: GPL-3.0-or-later
// Host programming protocol with no execute or step command. Hold a
// multi-cycle request through ready exactly as the board interface does.
module test_dsp_front (
    input wire clk, reset, store, present, alias_bit,
    input wire [1:0] port,
    input wire [31:0] value,
    input wire [7:0] watched,
    output wire [5:0] witness
);
    reg [7:0] watch;
    reg waiting;
    reg [1:0] held;
    reg bank_alias;
    wire [1:0] op=waiting ? held : port;
    wire wr=store && !waiting;
    wire [31:0] addr={2'd0,waiting ? bank_alias : alias_bit,25'h05fe008,op,2'b00};
    wire [31:0] wdata=op==0 ? value & 32'h000080ff : value;
    wire valid=present || waiting;
    wire selected,ready;
    wire [31:0] rdata;
    fes_saturn_boot_control dut (.clk,.reset,.valid,.wr,.addr,.wdata,
                                 .lanes(4'd15),.selected,.ready,.rdata);
    reg [7:0] pc,dp;
    reg seen;
    reg [31:0] tracked;
    wire access=valid && !reset && (wr || op==0 || op==3);
    wire commit=access && (waiting || wr);
    wire readback=commit && !wr && op==3 && seen && dp==watch;
    reg wrapped,other;
    assign witness={readback && wrapped,readback && other,readback,
                    commit && wr && op==1 && pc==255,
                    commit && !wr && op==0,valid && !reset && !access};
    always @* begin
        if ($initstate) assume(reset);
    end
    for (genvar n=0;n<6;n=n+1) begin: reachable
        always @(posedge clk) cover (witness[n]);
    end
    always @(posedge clk) begin
        if (reset) begin
            waiting<=0;
            watch<=watched;
            seen<=0;
            pc<=0;
            dp<=0;
            wrapped<=0;
            other<=0;
        end else begin
            if (access && !wr && !waiting) begin
                held<=op;
                bank_alias<=alias_bit;
            end
            waiting<=access && !wr && !waiting;
            if (commit) case(op)
                0: if (wr && value[15]) pc<=value[7:0];
                1: pc<=pc+8'd1;
                2: dp<=value[7:0];
                3: begin
                    dp<=dp[5:0]==63 ? {dp[7:6],6'd0} : dp+8'd1;
                    if (dp[5:0]==63) wrapped<=1;
                    if (wr && dp==watch) begin
                        seen<=1;
                        tracked<=value;
                        other<=0;
                    end else if (wr && seen && dp[5:0]==watch[5:0]) other<=1;
                end
            endcase
        end
        if (!$initstate) begin
            assert(selected==access);
            assert(ready==commit);
            if (commit && !wr && op==0) assert(rdata==pc);
            if (readback) assert(rdata==tracked);
        end
    end
endmodule
