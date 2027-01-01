// SPDX-License-Identifier: GPL-3.0-or-later
// Model the mixer as a strictly ordered producer. A request occupies
// at least one full busy cycle. On any such cycle it can finish. The
// clock enable and resets are otherwise unrestricted.
module test_queue (
    input wire clk, reset, tick, finish,
    input wire [31:0] salt,
    output wire [5:0] witness
);
    reg working, completed, underrun;
    reg [5:0] requested, started, ready, presented;
    reg [31:0] key;
    function automatic [31:0] encode(input [31:0] mask, input [5:0] n);
        encode=mask ^ {n,~n,n,~n,n,2'b01};
    endfunction
    wire [31:0] pair=encode(key,ready);
    wire [31:0] expected=presented==0 ? 32'd0 : encode(key,presented);
    wire [15:0] left,right;
    wire start,late;
    fes_saturn_boot_audio_queue dut (
        .clk,.reset,.tick,.busy(working),.start,.late,.left,.right,
        .mixed_left(pair[31:16]),.mixed_right(pair[15:0])
    );
    wire launch=!reset && !working && (tick || started<requested);
    wire deliver=tick && requested>=3;
    wire starved=deliver && ready==presented;
    wire valid=!$initstate && !reset && !underrun;
    assign witness={valid && presented>=5,valid && completed && deliver && presented+1==ready,
                    valid && launch && completed && !tick,valid && launch && deliver && completed,
                    valid && starved,!$initstate && reset && late};
    always @* if ($initstate) assume(reset);
    for (genvar n=0;n<6;n=n+1) begin: reachable
        always @(posedge clk) cover (witness[n]);
    end
    always @(posedge clk) begin
        if (!$initstate) begin
            assert(late==underrun);
            if (!underrun) begin
                assert(start==launch);
                assert({left,right}==expected);
                assert(ready<=started && started<=requested);
            end
        end
        if (reset) begin
            key<=salt;
            requested<=0;
            started<=0;
            ready<=0;
            presented<=0;
            underrun<=0;
            completed<=0;
            working<=0;
        end else begin
            if (tick) requested<=requested+1'b1;
            if (launch) started<=started+1'b1;
            working<=launch || (working && !finish);
            completed<=working && finish;
            if (working && finish) ready<=started;
            if (starved) underrun<=1;
            else if (deliver) presented<=presented+1'b1;
        end
    end
endmodule

// Independent specification. A tick reserves one position in a three
// element delay, not necessarily a completed result. Completions fill
// the oldest reservation. After priming, a tick must find the first
// element ready or signal a sticky underrun until reset.
module test_order (
    input wire clk,reset,tick,finish,
    input wire [31:0] sample_data,other
);
    reg working, completing, fault;
    reg [1:0] reserved, complete;
    reg [31:0] first, second, third, latest, output_data;
    wire start, late;
    wire [15:0] left,right;
    wire [31:0] mixed=completing ? latest : other;
    fes_saturn_boot_audio_queue dut(
        .clk,.reset,.tick,.busy(working),.start,.late,.left,.right,
        .mixed_left(mixed[31:16]),.mixed_right(mixed[15:0])
    );
    wire launch=!reset && !working && (tick || complete<reserved);
    wire finished=working && finish;
    wire consume=tick && reserved==3;
    wire [1:0] remaining=complete-{1'b0,consume};
    always @(posedge clk) begin
        if (reset) begin
            working<=0;
            completing<=0;
            fault<=0;
            reserved<=0;
            complete<=0;
            output_data<=0;
        end else begin
            working<=launch || (working && !finish);
            completing<=finished;
            if (tick && !consume) reserved<=reserved+1'b1;
            if (consume) begin
                if (complete==0) fault<=1;
                output_data<=first;
                first<=second;
                second<=third;
            end
            complete<=remaining+{1'b0,finished};
            if (finished) begin
                latest<=sample_data;
                case (remaining)
                    0: first<=sample_data;
                    1: second<=sample_data;
                    2: third<=sample_data;
                    default: ;
                endcase
            end
        end
    end

    // Attach these observation points after flattening. They supply
    // induction invariants only. No DUT state is assumed.
    (* anyseq, keep *) wire [2:0] probe_due,probe_used;
    (* anyseq, keep *) wire [1:0] probe_head,probe_tail,probe_primed;
    (* anyseq, keep *) wire probe_previous;
    (* anyseq, keep *) wire [31:0] probe_0,probe_1,probe_2,probe_3;
    wire [127:0] storage={probe_3,probe_2,probe_1,probe_0};
    wire [1:0] next=probe_head+1'b1;
    wire [1:0] last=probe_head+2'd2;
    wire [1:0] tail_index=probe_head+probe_used[1:0];
    always @(posedge clk) if (!$initstate) begin
        assert(late==fault);
        if (!fault) begin
            assert(complete<=reserved);
            assert(!working || complete<reserved);
            assert(!completing || (!working && complete!=0));
            if (completing) assert(latest==(complete==1 ? first : complete==2 ? second : third));
            assert(start==launch);
            assert({left,right}==output_data);
            assert(probe_primed==reserved);
            assert(probe_used=={1'b0,complete}-{2'b00,completing});
            assert(probe_due=={1'b0,reserved}-{1'b0,complete}-{2'b00,working});
            assert(probe_tail==tail_index);
            assert((probe_previous && !working)==completing);
            if (probe_used>0) assert(storage[probe_head*32+:32]==first);
            if (probe_used>1) assert(storage[next*32+:32]==second);
            if (probe_used>2) assert(storage[last*32+:32]==third);
        end
    end
endmodule
