// SPDX-License-Identifier: GPL-3.0-or-later
// VDP2 User's Manual, ch. 4 and 6. RBG0 parameter A, 256-colour cells,
// two-word pattern names, one repeating page, character data in VRAM B0.
// Fetch the page during vertical blank. Take the transformation parameters
// near the end of blank, after the CPU has had time to update them.
module fes_saturn_boot_rotation (
    input wire clk, reset, loaded, stopped,
    input wire [8:0] x, y,
    input wire ce_pix, enabled, solid,
    input wire [4:0] plane,
    input wire [17:0] rpta,
    input wire cpu_write, cpu_wait,
    input wire [28:0] cpu_address,
    input wire [63:0] cpu_wdata,
    input wire [7:0] cpu_mask,
    output wire [7:0] dot,
    output wire [2:0] palette,
    output wire opaque,
    output reg missed,
    output wire request,
    output wire [28:0] address,
    input wire stalled, returned,
    input wire [63:0] data
);
    localparam [2:0] IDLE=0, PAGE=1, WAIT_PARAMS=2, PARAMS=3, CALC=4, READY=5;
    reg [2:0] state;
    reg pending, discard, visible, unit_x, unit_y;
    reg [10:0] index;
    reg [4:0] map;
    reg [17:0] base;
    wire start = ce_pix && x==0 && y==241;
    wire finish_line = ce_pix && x==360;
    wire deadline = finish_line && y==262;
    wire fetching = state==PAGE || state==PARAMS;
    wire match = enabled && !stopped && plane==map && base==rpta;
    wire expired = stopped || !loaded || deadline;
    wire [16:0] entry = base[17:1]+{12'd0,index[4:0]};
    assign address = {13'h608,state==PAGE ? {map,index} : entry[16:1]};
    assign request = fetching && !pending;
    wire [31:0] raw = entry[0] ? data[63:32] : data[31:0];
    wire [31:0] field = {raw[7:0],raw[15:8],raw[23:16],raw[31:24]};

    // Xst, Yst, Zst, the four deltas and A..F have ten fractional bits.
    // With unit scale the pivot cancels from the two manual equations.
    // Evaluate the origin and the per-dot and per-line vectors using
    // two multipliers over seven clocks. Accumulate in Q20 modulo 512.
    reg signed [22:0] xs, ys, zs;
    reg signed [12:0] dxs, dys, dx, dy;
    reg signed [13:0] a, b, c, d, e, f, cx, cy, cz;
    reg signed [23:0] mx, my;
    reg [28:0] ox, oy, ux, uy, vx, vy;
    reg [2:0] step;
    reg signed [24:0] delta;
    reg signed [13:0] left_x, left_y;
    always @* begin
        case (step)
            1: delta = $signed({{2{xs[22]}},xs}) - $signed({cx[13],cx,10'd0});
            2: delta = $signed({{2{ys[22]}},ys}) - $signed({cy[13],cy,10'd0});
            3: delta = $signed({{2{zs[22]}},zs}) - $signed({cz[13],cz,10'd0});
            4: delta = {{12{dx[12]}},dx};
            5: delta = {{12{dy[12]}},dy};
            6: delta = {{12{dxs[12]}},dxs};
            default: delta = {{12{dys[12]}},dys};
        endcase
        case (step)
            1,4,6: begin left_x=a; left_y=d; end
            3:     begin left_x=c; left_y=f; end
            default: begin left_x=b; left_y=e; end
        endcase
    end
    wire signed [38:0] px = delta*left_x;
    wire signed [38:0] py = delta*left_y;
    always @(posedge clk) begin
        if (state==PARAMS && pending && returned) case (index[4:0])
            0: xs <= field[28:6];
            1: ys <= field[28:6];
            2: zs <= field[28:6];
            3: dxs <= field[18:6];
            4: dys <= field[18:6];
            5: dx <= field[18:6];
            6: dy <= field[18:6];
            7: a <= field[19:6];
            8: b <= field[19:6];
            9: c <= field[19:6];
            10: d <= field[19:6];
            11: e <= field[19:6];
            12: f <= field[19:6];
            15: begin cx <= field[29:16]; cy <= field[13:0]; end
            16: cz <= field[29:16];
            17: mx <= field[29:6];
            18: my <= field[29:6];
            19: unit_x <= field[23:0]==24'h010000;
            20: unit_y <= field[23:0]==24'h010000;
            default: ;
        endcase
        if (state==CALC) case (step)
            1: begin
                ox <= px[28:0]+{cx[8:0],20'd0}+{mx[18:0],10'd0};
                oy <= py[28:0]+{cy[8:0],20'd0}+{my[18:0],10'd0};
            end
            2,3: begin ox <= ox+px[28:0]; oy <= oy+py[28:0]; end
            4: begin ux <= px[28:0]; uy <= py[28:0]; end
            5: begin ux <= ux+px[28:0]; uy <= uy+py[28:0]; end
            6: begin vx <= px[28:0]; vy <= py[28:0]; end
            7: begin vx <= vx+px[28:0]; vy <= vy+py[28:0]; end
            default: ;
        endcase
    end

    // A grant can span a deadline or a warm reset. Drain exactly the
    // accepted transaction (or finish presenting a stalled request).
    // No incomplete map or parameter set may reach scanout.
    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            visible <= 0;
            missed <= 0;
            pending <= 0;
            discard <= 0;
        end else begin
            if (start && enabled && !stopped && loaded && state==IDLE) begin
                state <= PAGE;
                map <= plane;
                base <= rpta;
                index <= 0;
            end
            if (state==WAIT_PARAMS && y>=258) begin
                index <= 0;
                state <= PARAMS;
            end
            if (request && !stalled) pending <= 1;
            if (pending && returned) begin
                pending <= 0;
                index <= index+1'b1;
                if (state==PAGE && &index) state <= WAIT_PARAMS;
                if (state==PARAMS && index==20) begin
                    state <= CALC;
                    step <= 1;
                end
            end
            if (state==CALC) begin
                step <= step+1'b1;
                if (step==7) state <= READY;
            end
            if (expired || discard) begin
                if (fetching && !(pending && returned)) discard <= 1;
                else begin
                    state <= IDLE;
                    discard <= 0;
                end
            end
            if (stopped || !loaded) begin
                visible <= 0;
                missed <= 0;
            end else if (deadline) begin
                visible <= state==READY && match && unit_x && unit_y;
                if (state!=IDLE && state!=READY && match && !discard) missed <= 1;
            end
        end
    end

    reg [28:0] row_x, row_y, cur_x, cur_y;
    always @(posedge clk) begin
        if (finish_line) begin
            row_x <= deadline ? ox : row_x+vx;
            row_y <= deadline ? oy : row_y+vy;
            cur_x <= deadline ? ox : row_x+vx;
            cur_y <= deadline ? oy : row_y+vy;
        end else if (ce_pix && x<352) begin
            cur_x <= cur_x+ux;
            cur_y <= cur_y+uy;
        end
    end
    // Four clocks per dot: synchronous name pair, character strip, CRAM,
    // then the final colour. Each pair is in increasing DDR byte order.
    wire [8:0] u = cur_x[28:20];
    wire [8:0] v = cur_y[28:20];
    reg [63:0] names [0:2047];
    reg [63:0] pair;
    always @(posedge clk) begin
        if (state==PAGE && pending && returned) names[index] <= data;
        pair <= names[{v[8:3],u[8:4]}];
    end
    wire [31:0] pn = u[3] ? pair[63:32] : pair[31:0];
    wire [13:0] tile = {pn[21:16],pn[31:24]};
    wire [13:0] strip_index = {tile[11:1],v[2:0]^{3{pn[7]}}};
    wire [2:0] column = u[2:0]^{3{pn[6]}};
    // Mirror accepted writes to the 128 KiB character bank, even while
    // the layer is off. Clear the mirror during the full BIOS upload.
    reg [13:0] clear_index;
    always @(posedge clk) begin
        if (reset) clear_index <= 0;
        else if (!loaded) clear_index <= clear_index+1'b1;
    end
    wire update = cpu_write && !cpu_wait && cpu_address[28:14]=={13'h608,2'b10};
    wire [13:0] write_index = loaded ? cpu_address[13:0] : clear_index;
    wire [63:0] strip;
    for (genvar n=0;n<8;n=n+1) begin: lanes
        reg [7:0] characters [0:16383];
        reg [7:0] q;
        always @(posedge clk) begin
            if (!loaded || (update && cpu_mask[n]))
                characters[write_index] <= loaded ? cpu_wdata[n*8+:8] : 8'd0;
            q <= characters[strip_index];
        end
        assign strip[n*8+:8]=q;
    end
    assign dot = strip[column*8+:8];
    assign palette = pn[14:12];
    assign opaque = visible && match && tile[13:12]==2 && (solid || dot!=0);
endmodule
