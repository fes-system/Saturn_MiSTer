// SPDX-License-Identifier: GPL-3.0-or-later
// Independent shift queue for pending modulation samples.
module test_slots(
    input wire clk,reset,step,configure,inhibit,
    input wire [4:0] number,
    input wire [3:0] write,
    input wire [15:0] sample,
    output wire [7:0] reached
);
    wire [5:0] cursor,dest;
    wire [1:0] slot;
    wire [3:0] valid;
    wire [31:0] inhibit_map;
    wire [15:0] entry [0:3];
    wire blocked;
    fes_saturn_boot_fm dut(
        .clk,.reset,.step,.configure,.number,.inhibit,.write,
        .signal_in(sample),.index(5'd0),.modulation(16'd0),.payload(32'd0),
        .busy(blocked),.pointer(cursor),.slot,.enabled(valid),
        .preserve(inhibit_map),.destination(dest),
        .entry0(entry[0]),.entry1(entry[1]),.entry2(entry[2]),.entry3(entry[3]));
    reg started=0;
    reg [5:0] emitted;
    reg [31:0] mask;
    reg [3:0] use_word;
    reg [63:0] words;
    reg [3:0] count;
    reg delayed;
    wire advance=step && !reset && write==0;
    always @(posedge clk) begin
        started <= 1;
        if(reset) begin
            emitted<=0;
            mask<=0;
            count<=0;
            use_word<=0;
            words<=0;
            delayed<=0;
        end else begin
            if (configure) mask[number] <= inhibit;
            if(advance)begin
                emitted <= emitted+1'b1;
                count <= {count[2:0],1'b1};
                use_word <= {use_word[2:0],!mask[emitted[4:0]]};
                words <= {words[47:0],sample};
            end
            delayed <= step && write!=0;
        end
    end
    always @* begin
        assert(blocked==(write!=0));
        if(started)begin
            assert(cursor==emitted && slot==emitted[1:0]);
            assert(dest==emitted-6'd4);
            assert(mask==inhibit_map);
            assert(use_word[3]==valid[slot]);
            if(use_word[3])assert(words[63:48]==entry[slot]);
        end
    end
    for (genvar n=0;n<4;n=n+1) begin: checked
        wire [1:0] at=emitted[1:0]-2'(n+1);
        always @* if(started)begin
            assert(valid[at]==use_word[n]);
            if(use_word[n])assert(words[n*16+:16]==entry[at]);
        end
    end
    assign reached[0]=started && advance && &use_word;
    assign reached[1]=started && advance && count[3] && !use_word[3];
    assign reached[2]=started && advance && delayed && use_word[3];
    assign reached[3]=started && advance && configure && mask[number]!=inhibit && number==emitted[4:0];
    assign reached[4]=started && reset && count[3];
    assign reached[5]=started && &valid && step && &write;
    assign reached[6]=started && advance && &count && slot==3;
    assign reached[7]=started && advance && use_word[3] && words[63:48]==16'h8000 && sample==16'h7fff;
endmodule
