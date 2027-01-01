// SPDX-License-Identifier: GPL-3.0-or-later
// Check the four inferred RAM interfaces in the real design. Model
// arbitrary contents at the read ports so neither stored data nor the
// choice of an initial tag can restrict the proof.
module test_publish(
    input wire clk,reset,issue,store,busy,returned,
    input wire [7:0] pick,
    input wire [28:0] a,
    input wire [9:0] work_lookup,
    input wire [5:0] video_lookup,
    input wire [63:0] data,
    output wire [7:0] witness);
    wire [7:0] va,vr,slot;
    wire [6:0] wa,wr;
    wire [10:0] video_word;
    wire [8:0] work_word;
    wire [5:0] vt,ve;
    wire [9:0] wt,we,tag;
    wire [63:0] work_we,video_we,work_data,video_data;
    wire [255:0] valid;
    wire [127:0] present;
    wire [2:0] beat;
    wire filling,local_return,short_line,read_word,write_word,wait_req;
    fes_saturn_video_cache dut (
        .clk,.reset,.req_read(issue && !store),.req_write(issue && store),
        .req_address(a),.busy,.returned,.read_data(data),
        .read_word,.write_word,.stalled(wait_req),
        .work_tags_RD_ADDR(wr),.work_tags_RD_DATA(work_lookup),
        .tags_RD_ADDR(vr),.tags_RD_DATA(video_lookup),
        .tags_WR_ADDR(va),.tags_WR_DATA(vt),.tags_WR_EN(ve),
        .work_tags_WR_ADDR(wa),.work_tags_WR_DATA(wt),.work_tags_WR_EN(we),
        .words_WR_ADDR(video_word),.words_WR_DATA(video_data),.words_WR_EN(video_we),
        .work_words_WR_ADDR(work_word),.work_words_WR_DATA(work_data),.work_words_WR_EN(work_we),
        .valid,.present,.fill_tag(tag),.fill_slot(slot),.filling,.short_line,.local_return,.beat);
    function automatic isvideo(input [28:0] b);
        isvideo=b[28:16]==13'h608 || b[28:16]==13'h606;
    endfunction
    function automatic iswork(input [28:0] b);
        iswork=b[28:16]==13'h600 || b[28:16]>=13'h602 && b[28:16]<=13'h605;
    endfunction
    function automatic [7:0] line(input [28:0] b);
        if (iswork(b)) line={1'b0,b[8:2]^b[15:9]^{4'd0,b[18:16]}};
        else line=b[10:3]^{1'b0,b[17],b[15:11],1'b0};
    endfunction
    function automatic [9:0] identity(input [28:0] b);
        identity=iswork(b) ? b[18:9] : {4'd0,b[17],b[15:11]};
    endfunction
    reg past=0,local_hit;
    reg [3:0] remaining;
    reg [28:0] source;
    reg [7:0] watch;
    reg vv,ww;
    wire [7:0] target=line(a);
    wire [7:0] filling_line=line(source);
    wire work=iswork(source);
    wire [3:0] span=work ? 4 : 8;
    wire [3:0] offset=span-remaining;
    wire active=remaining!=0;
    wire last=remaining==1 && returned && !reset;
    wire drop_v=isvideo(a) && {4'd0,video_lookup}==identity(a);
    wire drop_w=iswork(a) && work_lookup==identity(a);
    wire hit=issue && !store && ((drop_v && valid[target]) ||
                                 (drop_w && present[target[6:0]]));
    wire free=!active && !local_hit;
    wire start=free && issue && !busy && !store && !hit && (iswork(a)||isvideo(a));
    wire replace_line=free && issue && store && !busy;
    always @(posedge clk) begin
        past<=1;
        if(reset) begin
            watch<=pick;
            vv<=0;
            ww<=0;
            remaining<=0;
            local_hit<=0;
        end else begin
            local_hit<=free && hit;
            if(start) begin
                source<=a;
                remaining<=iswork(a) ? 4 : 8;
            end else if(active && returned) remaining<=remaining-1'b1;
            if((start && isvideo(a) || replace_line && drop_v) && target==watch) vv<=0;
            if((start && iswork(a) || replace_line && drop_w) && target[6:0]==watch[6:0]) ww<=0;
            if(last && !work && filling_line==watch) vv<=1;
            if(last && work && filling_line[6:0]==watch[6:0]) ww<=1;
        end
    end
    always @* if(past)begin
        // A reset must drive defined state independently of the power-on bits.
        assert((^{valid,present,watch,ww,vv,local_hit,local_return,filling,
                  remaining,slot,tag,short_line,beat}) !== 1'bx);
        if (active) assert((^source) !== 1'bx);
        assert(local_return==local_hit);
        assert(filling==active);
        assert(valid[watch]==vv && present[watch[6:0]]==ww);
        if(isvideo(a))assert(vr==target);
        if(iswork(a))assert(wr==target[6:0]);
        assert(read_word==(free && issue && !store && !hit));
        assert(write_word==(free && issue && store));
        assert(wait_req==(!free || busy && !hit));
        if(active)begin
            assert((work || isvideo(source)) && span>=remaining && !local_hit);
            assert(short_line==work && tag==identity(source) && slot==filling_line);
            assert(beat==offset[2:0]+(work ? 3'd4 : 3'd0));
            if(!work && filling_line==watch)assert(!vv);
            if(work && filling_line[6:0]==watch[6:0])assert(!ww);
        end
        assert(we=={10{last && work}});
        assert(ve=={6{last && !work}});
        if(|we)assert(wa==filling_line[6:0] && wt==identity(source));
        if(|ve)assert(va==filling_line && {4'd0,vt}==identity(source));
        assert(work_we=={64{active && returned && work}});
        assert(video_we=={64{active && returned && !work}});
        if(|work_we)assert(work_word=={filling_line[6:0],offset[1:0]} && work_data==data);
        if(|video_we)assert(video_word=={filling_line,offset[2:0]} && video_data==data);
    end
    assign witness={8{past}} & {
        last && work && target!=filling_line,
        last && !work && target!=filling_line,
        remaining==1 && !returned && issue && wait_req,
        active && returned && reset && remaining==1,
        local_return && vv,
        local_return && ww,
        replace_line && drop_v && target==watch && vv,
        replace_line && drop_w && target[6:0]==watch[6:0] && ww};
endmodule
