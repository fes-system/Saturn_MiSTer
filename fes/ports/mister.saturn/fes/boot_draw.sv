// SPDX-License-Identifier: GPL-3.0-or-later
// VDP1 User Manual chapters 4-6. Command RAM is big-endian and shared
// with SH2. Keep both visible 16-bit surfaces local to the renderer.
module fes_saturn_boot_draw (
    input wire clk, reset, start, abort_draw, swap,
    input wire [15:0] erase_data, erase_start, erase_end,
    input wire [8:0] x,y,
    output wire [15:0] sprite,
    output wire [15:0] pointer,
    output reg done, fault,
    output wire request,
    output wire [28:0] address,
    input wire stalled, returned,
    input wire [63:0] data
);
    localparam [3:0] IDLE=0, CLEAR=1, LOAD=2, DECODE=3, ROW=4, DRAW=5,
                     ADVANCE=6, NEXT=7, TEXEL=8, DDA_U=9, DDA_V=10,
                     PALETTE=11, HIDDEN=12, LIGHT=13, SHADE_X=14, SHADE_Y=15;
    reg [3:0] state;
    reg [1:0] part;
    reg [13:0] index, saved;
    reg [14:0] budget;
    reg pending, cancelling, have_link, front, primed, complete;
    reg [15:0] word [0:15];
    wire [15:0] control=word[0], attr=word[2], ink=word[3];
    wire [3:0] kind=control[3:0];
    wire textured=kind<=2;
    reg signed [12:0] ox,oy;
    function automatic signed [12:0] coord(input [15:0] v);
        coord={{2{v[10]}},v[10:0]};
    endfunction
    function automatic [12:0] dist1(input signed [12:0] a,b);
        dist1=a>b ? a-b : b-a;
    endfunction
    function automatic [12:0] maximum(input [12:0] a,b);
        maximum=a>b ? a:b;
    endfunction
    // ST-013-R3 figure 6.2. In zoom-point mode B contains the
    // inclusive extents, independent of the local drawing origin.
    // A centred odd extent puts its extra coordinate on the far side.
    function automatic signed [12:0] inset(input [1:0] anchor, input [9:0] extent);
        inset=anchor==3 ? $signed({3'd0,extent}) :
              anchor==2 ? $signed({4'd0,extent[9:1]}) : 13'sd0;
    endfunction
    wire zoom=kind==1 && control[9:8]!=0 && control[11:10]!=0;
    wire signed [12:0] ax=ox+coord(word[6])-(zoom ? inset(control[9:8],word[8][9:0]) : 13'sd0);
    wire signed [12:0] ay=oy+coord(word[7])-(zoom ? inset(control[11:10],word[9][9:0]) : 13'sd0);
    wire signed [12:0] bx=ox+coord(word[8]), by=oy+coord(word[9]);
    wire signed [12:0] cx=ox+coord(word[10]), cy=oy+coord(word[11]);
    wire signed [12:0] dx=ox+coord(word[12]), dy=oy+coord(word[13]);
    wire [12:0] width={4'd0,word[5][13:8],3'd0};
    wire [12:0] height={5'd0,word[5][7:0]};
    wire box=kind==0 || kind==1;
    wire signed [12:0] endx=kind==0 ? ax+$signed(width)-1'b1 :
                            zoom ? ax+$signed({3'b0,word[8][9:0]}) : cx;
    wire signed [12:0] endy=kind==0 ? ay+$signed(height)-1'b1 :
                            zoom ? ay+$signed({3'b0,word[9][9:0]}) : cy;
    reg signed [12:0] lx,ly,rx,ry,px,py;
    reg [12:0] lx_step,ly_step,rx_step,ry_step,rows,cols;
    reg [13:0] lx_err,ly_err,rx_err,ry_err,px_err,py_err;
    reg [12:0] sx,sy,remaining_y,remaining_x;
    reg [1:0] segment;
    reg [10:0] limit_x,limit_y,user_x0,user_y0,user_x1,user_y1;
    wire [12:0] left_x=box ? 0 : dist1(ax,dx);
    wire [12:0] left_y=dist1(ay,box ? endy : dy);
    wire [12:0] right_x=box ? 0 : dist1(bx,cx);
    wire [12:0] right_y=box ? left_y : dist1(by,cy);
    wire [12:0] span_y=maximum(maximum(left_x,left_y),maximum(right_x,right_y));
    wire [12:0] span_x=maximum(dist1(lx,rx),dist1(ly,ry));
    wire [13:0] le_x=lx_err+lx_step, le_y=ly_err+ly_step;
    wire [13:0] re_x=rx_err+rx_step, re_y=ry_err+ry_step;
    wire [13:0] pe_x=px_err+sx, pe_y=py_err+sy;
    wire inside_user=px[10:0]>=user_x0 && px[10:0]<=user_x1 &&
                     py[10:0]>=user_y0 && py[10:0]<=user_y1;
    wire clipped=px[12:9]!=0 || py[12:8]!=0 || px[10:0]>limit_x || py[10:0]>limit_y ||
                 (attr[10] && (inside_user==attr[9])) || (attr[8] && px[0]!=py[0]);

    // ST-013-R3, section 6. Modes 0 and 1 pack the left sample in
    // the high nibble. A lookup table starts on a 32-byte boundary
    // and holds complete VDP2 words, including palette and RGB flags.
    reg [15:0] lookup [0:15];
    wire [2:0] format=attr[5:3];
    wire packed4=format<=1;
    reg [8:0] tx;
    reg [7:0] ty;
    reg [13:0] err_u, err_v;
    wire [8:0] u=control[4] ? width[8:0]-tx-1'b1 : tx;
    wire [7:0] v=control[5] ? height[7:0]-ty-1'b1 : ty;
    wire [16:0] offset={8'b0,u}+v*word[5][13:8]*17'd8;
    wire [18:0] texaddr={word[4],3'b0}+(packed4 ? {3'b0,offset[16:1]} :
                       format==5 ? {1'b0,offset,1'b0} : {2'b0,offset});
    wire [7:0] byte_in=data[texaddr[2:0]*8+:8];
    wire [15:0] slot_in=data[texaddr[2:1]*16+:16];
    wire [3:0] nibble=offset[0] ? byte_in[3:0] : byte_in[7:4];
    wire [15:0] direct={slot_in[7:0],slot_in[15:8]};
    wire [15:0] texel=format==0 ? {ink[15:4],nibble} :
                      format==1 ? lookup[nibble] :
                      format==2 ? {ink[15:6],byte_in[5:0]} :
                      format==3 ? {ink[15:7],byte_in[6:0]} :
                      format==4 ? {ink[15:8],byte_in} : direct;
    // Transparent and end codes refer to the full input sample, before
    // masking bank bits or looking up the colour. Count a repeated
    // sample only once when an enlarged sprite covers several dots.
    wire zero=packed4 ? nibble==0 : format==5 ? direct==0 : byte_in==0;
    wire [13:0] columns={1'b0,cols}+14'd1;
    wire end_enabled=!attr[7] && !(attr[12] && {1'b0,width}>columns);
    wire marker=end_enabled && (packed4 ? &nibble : format==5 ? direct==16'h7fff : &byte_in);
    reg end_seen;
    reg [8:0] end_u;
    wire second_end=marker && end_seen && end_u!=tx;
    assign request = (state==LOAD || state==TEXEL || state==PALETTE || state==HIDDEN ||
                      state==LIGHT) && !pending;
    assign address = {13'h606,state==LOAD ? {index,part} :
                              state==LIGHT ? word[14] :
                              state==PALETTE ? {ink[15:2],part} : texaddr[18:3]};
    assign pointer={index,2'b0};

    // Interpolate the three unsigned lighting components down the
    // opposite edges, then across a span. Lines use their two endpoint
    // entries directly. Clip and mesh decisions do not pause a ramp.
    reg [14:0] vertex [0:3];
    wire [14:0] from_ram [0:3];
    for (genvar n=0;n<4;n=n+1) begin : light_table
        assign from_ram[n]={data[n*16+:7],data[n*16+8+:8]};
        always @(posedge clk)
            if (state==LIGHT && returned) vertex[n] <= from_ram[n];
    end
    wire [14:0] edge_a, edge_b, shade;
    wire [14:0] start_level=kind==5 || kind==6 ? vertex[segment] : edge_a;
    wire [14:0] end_level=kind==5 || kind==6 ? vertex[segment+2'd1] : edge_b;
    wire step_x=state==DRAW && (!textured || (returned && !second_end)) && remaining_x!=0;
    wire step_y=state==ADVANCE && remaining_y!=0;
    wire [2:0] left_busy, right_busy, shade_busy;
    for (genvar n=0;n<3;n=n+1) begin : shading
        fes_saturn_light_ramp left (
            .clk, .load(state==LIGHT && returned), .advance(step_y), .length(rows),
            .a(from_ram[0][5*n+:5]), .b(from_ram[3][5*n+:5]),
            .level(edge_a[n*5+:5]), .busy(left_busy[n])
        );
        fes_saturn_light_ramp right (
            .clk, .load(state==LIGHT && returned), .advance(step_y), .length(rows),
            .a(from_ram[1][5*n+:5]), .b(from_ram[2][5*n+:5]),
            .level(edge_b[n*5+:5]), .busy(right_busy[n])
        );
        fes_saturn_light_ramp across (
            .clk, .load(state==ROW), .advance(step_x), .length(span_x),
            .a(start_level[5*n+:5]), .b(end_level[5*n+:5]),
            .level(shade[n*5+:5]), .busy(shade_busy[n])
        );
    end
    function automatic [4:0] adjust(input [4:0] sample_value, amount);
        reg [5:0] total;
        begin
            total={1'b0,sample_value}+{1'b0,amount};
            adjust=total<16 ? 5'd0 : total>=48 ? 5'd31 : {~total[4],total[3:0]};
        end
    endfunction
    wire [15:0] pigment=textured ? texel : ink;
    wire [15:0] lit={pigment[15],adjust(pigment[14:10],shade[14:10]),
                     adjust(pigment[9:5],shade[9:5]),adjust(pigment[4:0],shade[4:0])};

    reg [8:0] ex;
    reg [7:0] ey;
    wire [8:0] x_start={erase_start[14:9],3'b0};
    wire [8:0] x_end={erase_end[14:9],3'b0}-1'b1;
    wire [7:0] y_end=erase_end[7:0];
    wire plot=state==DRAW && !clipped && !abort_draw &&
              (!textured || (returned && pending && !marker && (!zero || attr[6])));
    wire [16:0] location=state==CLEAR ? {ey,ex} : {py[7:0],px[8:0]};
    // The BIOS target exposes a 320/352-dot scanout and no framebuffer
    // aperture. Keep the native 512-dot command coordinates, clipping
    // only the final store to the columns the raster can actually read.
    // Each surface has an independent synchronous read. The visible page
    // feeds the raster while the hidden page supplies the old colour for
    // a pending write. An entire erase or draw drains before page swap.
    reg store, page, set_msb;
    reg [16:0] destination;
    reg [15:0] source;
    reg [1:0] operation;
    wire [15:0] readback [0:1];
    wire [15:0] old_colour=readback[page];
    function automatic [15:0] half(input [15:0] colour);
        half={colour[15],1'b0,colour[14:11],1'b0,colour[9:6],1'b0,colour[4:1]};
    endfunction
    function automatic [4:0] average(input [4:0] a,b);
        reg [5:0] sum;
        begin
            sum={1'b0,a}+{1'b0,b};
            average=sum[5:1];
        end
    endfunction
    wire [15:0] blended={1'b1,average(source[14:10],old_colour[14:10]),
                         average(source[9:5],old_colour[9:5]),
                         average(source[4:0],old_colour[4:0])};
    wire [15:0] value=set_msb ? {1'b1,old_colour[14:0]} :
                      operation==1 ? (old_colour[15] ? half(old_colour) : old_colour) :
                      operation==2 ? half(source) :
                      operation==3 && old_colour[15] ? blended : source;
    always @(posedge clk) begin
        store <= !reset && (state==CLEAR || plot) && location[8:0]<352;
        page <= !front;
        destination <= location;
        source <= state==CLEAR ? erase_data : attr[2] ? lit : pigment;
        operation <= state==CLEAR ? 2'b0 : attr[1:0];
        set_msb <= state!=CLEAR && attr[15];
    end
    for (genvar n=0;n<2;n=n+1) begin : surface
        wire [16:0] pick=front==n ? {y[7:0],x} : location;
        reg [15:0] left [0:65535];
        reg [15:0] middle [0:16383];
        reg [15:0] right [0:8191];
        reg [15:0] a,b,c;
        reg [2:0] select;
        always @(posedge clk) begin
            select <= pick[8:6];
            a <= left[{pick[16:9],pick[7:0]}];
            b <= middle[{pick[16:9],pick[5:0]}];
            c <= right[{pick[16:9],pick[4:0]}];
            if (!reset && store && page==n) begin
                if (!destination[8]) left[{destination[16:9],destination[7:0]}] <= value;
                else if (!destination[6]) middle[{destination[16:9],destination[5:0]}] <= value;
                else right[{destination[16:9],destination[4:0]}] <= value;
            end
        end
        assign readback[n]=!select[2] ? a : !select[0] ? b : c;
    end
    assign sprite=primed ? readback[front] : 16'd0;

    always @(posedge clk) begin
        done <= 0;
        if (reset) begin
            state <= IDLE;
            pending <= 0;
            cancelling <= 0;
            complete <= 0;
            front <= 0;
            primed <= 0;
            index <= 0;
            fault <= 0;
            ox <= 0;
            oy <= 0;
            limit_x <= 511;
            limit_y <= 255;
            user_x0 <= 0; user_y0 <= 0;
            user_x1 <= 511; user_y1 <= 255;
        end else begin
            if (swap && complete) begin
                front <= !front;
                primed <= 1;
                complete <= 0;
            end
            if (request && !stalled) pending <= 1;
            if (returned) pending <= 0;
            if (abort_draw || cancelling) begin
                cancelling <= (request || pending) && !returned;
                state <= request && stalled ? state : IDLE;
            end else case (state)
                IDLE: if (start) begin
                    state <= |erase_end ? CLEAR : LOAD;
                    ex <= x_start;
                    ey <= erase_start[7:0];
                    part <= 0;
                    index <= 0;
                    budget <= 0;
                    have_link <= 0;
                    fault <= 0;
                    complete <= 0;
                end
                CLEAR: begin
                    if (ex==x_end) begin
                        ex <= x_start;
                        ey <= ey+1'b1;
                        if (ey==y_end) state <= LOAD;
                    end else ex <= ex+1'b1;
                end
                LOAD: if (returned) begin
                    for (integer j=0;j<4;j=j+1)
                        word[{part,j[1:0]}] <= {data[j*16+:8],data[j*16+8+:8]};
                    part <= part+1'b1;
                    if (part==3) state <= DECODE;
                end
                DECODE: begin
                    state <= NEXT;
                    if (control[15]) begin
                        done <= 1;
                        complete <= 1;
                        state <= IDLE;
                    end else if (!control[14]) case (kind)
                        10: begin ox <= coord(word[6]); oy <= coord(word[7]); end
                        9: begin limit_x <= word[10][10:0]; limit_y <= word[11][10:0]; end
                        8: begin
                            user_x0 <= word[6][10:0]; user_y0 <= word[7][10:0];
                            user_x1 <= word[10][10:0]; user_y1 <= word[11][10:0];
                        end
                        0,1,2,4,5,6: begin
                            lx <= ax; ly <= ay;
                            rx <= box ? endx : bx; ry <= box ? ay : by;
                            lx_step <= left_x; ly_step <= left_y;
                            rx_step <= right_x; ry_step <= right_y;
                            lx_err <= {2'b0,span_y[12:1]}; ly_err <= {2'b0,span_y[12:1]};
                            rx_err <= {2'b0,span_y[12:1]}; ry_err <= {2'b0,span_y[12:1]};
                            rows <= span_y;
                            remaining_y <= kind==5 || kind==6 ? 0 : span_y;
                            segment <= 0;
                            ty <= 0; err_v <= 0;
                            if (textured && (width==0 || height==0 || format>5)) fault <= 1;
                            else if (attr[2]) state <= LIGHT;
                            else state <= textured && format==1 ? PALETTE : ROW;
                        end
                        default: fault <= 1;
                    endcase
                end
                LIGHT: if (returned) state <= textured && format==1 ? PALETTE : ROW;
                PALETTE: if (returned) begin
                    for (integer j=0;j<4;j=j+1)
                        lookup[{part,j[1:0]}] <= {data[j*16+:8],data[j*16+8+:8]};
                    part <= part+1'b1;
                    if (part==3) state <= ROW;
                end
                ROW: begin
                    px <= lx; py <= ly;
                    sx <= dist1(lx,rx); sy <= dist1(ly,ry);
                    cols <= span_x; remaining_x <= span_x;
                    px_err <= {2'b0,span_x[12:1]}; py_err <= {2'b0,span_x[12:1]};
                    tx <= 0; err_u <= 0;
                    end_seen <= 0;
                    state <= textured ? TEXEL : DRAW;
                end
                TEXEL: if (!stalled) state <= DRAW;
                DRAW: if (!textured || returned) begin
                    state <= ADVANCE;
                    if (textured && marker) begin
                        end_seen <= 1;
                        end_u <= tx;
                    end
                    if (remaining_x!=0 && !(textured && second_end)) begin
                        remaining_x <= remaining_x-1'b1;
                        if (pe_x>={1'b0,cols}) px <= px+(rx<lx ? -13'sd1 : 13'sd1);
                        if (pe_y>={1'b0,cols}) py <= py+(ry<ly ? -13'sd1 : 13'sd1);
                        px_err <= pe_x>={1'b0,cols} ? pe_x-{1'b0,cols} : pe_x;
                        py_err <= pe_y>={1'b0,cols} ? pe_y-{1'b0,cols} : pe_y;
                        if (textured) begin
                            err_u <= err_u+width;
                            state <= attr[2] ? SHADE_X : DDA_U;
                        end else state <= attr[2] ? SHADE_X : DRAW;
                    end
                end
                SHADE_X: if (!(|shade_busy)) state <= textured ? DDA_U : DRAW;
                DDA_U: if (err_u>=columns) begin
                    err_u <= err_u-columns;
                    tx <= tx+1'b1;
                    if (end_enabled && err_u-columns>=columns) state <= HIDDEN;
                end else state <= TEXEL;
                // In normal reduction, omitted samples can still end a
                // line. Consume them without advancing the destination.
                HIDDEN: if (returned) begin
                    if (marker) begin
                        end_seen <= 1;
                        end_u <= tx;
                    end
                    state <= second_end ? ADVANCE : DDA_U;
                end
                ADVANCE: begin
                    if (kind==5 && segment!=3) begin
                        lx <= rx; ly <= ry;
                        rx <= segment==0 ? cx : segment==1 ? dx : ax;
                        ry <= segment==0 ? cy : segment==1 ? dy : ay;
                        segment <= segment+1'b1;
                        state <= ROW;
                    end else if (remaining_y==0) state <= NEXT;
                    else begin
                        remaining_y <= remaining_y-1'b1;
                        if (le_x>={1'b0,rows}) lx <= lx+(dx<ax ? -13'sd1 : 13'sd1);
                        if (le_y>={1'b0,rows}) ly <= ly+((box ? endy : dy)<ay ? -13'sd1 : 13'sd1);
                        if (re_x>={1'b0,rows}) rx <= rx+(cx<bx ? -13'sd1 : 13'sd1);
                        if (re_y>={1'b0,rows}) ry <= ry+((box ? endy : cy)<(box ? ay : by) ? -13'sd1 : 13'sd1);
                        lx_err <= le_x>={1'b0,rows} ? le_x-{1'b0,rows} : le_x;
                        ly_err <= le_y>={1'b0,rows} ? le_y-{1'b0,rows} : le_y;
                        rx_err <= re_x>={1'b0,rows} ? re_x-{1'b0,rows} : re_x;
                        ry_err <= re_y>={1'b0,rows} ? re_y-{1'b0,rows} : re_y;
                        err_v <= err_v+height;
                        state <= attr[2] ? SHADE_Y : textured ? DDA_V : ROW;
                    end
                end
                SHADE_Y: if (!(|left_busy) && !(|right_busy)) state <= textured ? DDA_V : ROW;
                DDA_V: if (err_v>={1'b0,rows}+1'b1) begin
                    err_v <= err_v-{1'b0,rows}-1'b1;
                    ty <= ty+1'b1;
                end else state <= ROW;
                NEXT: begin
                    budget <= budget+1'b1;
                    if (&budget || (control[13:12]==3 && !have_link)) begin
                        fault <= 1;
                        state <= IDLE;
                    end else begin
                        case (control[13:12])
                            0: index <= index+1'b1;
                            1: index <= word[1][15:2];
                            2: begin
                                index <= word[1][15:2];
                                if (!have_link) saved <= index+1'b1;
                                have_link <= 1;
                            end
                            3: begin index <= saved; have_link <= 0; end
                        endcase
                        state <= LOAD;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

// Half-step initial error rounds to the nearest component, including
// short edges where a single pixel may cross multiple levels.
module fes_saturn_light_ramp (
    input wire clk, load, advance,
    input wire [12:0] length,
    input wire [4:0] a,b,
    output reg [4:0] level,
    output wire busy
);
    reg down;
    reg [4:0] delta;
    reg [12:0] divisor;
    reg [13:0] residual;
    assign busy=divisor!=0 && residual>={1'b0,divisor};
    always @(posedge clk) begin
        if (load) begin
            level <= a;
            down <= a>b;
            delta <= a>b ? a-b : b-a;
            divisor <= length;
            residual <= {2'b0,length[12:1]};
        end else if (advance) begin
            residual <= residual+{9'b0,delta};
        end else if (busy) begin
            level <= down ? level-1'b1 : level+1'b1;
            residual <= residual-{1'b0,divisor};
        end
    end
endmodule
