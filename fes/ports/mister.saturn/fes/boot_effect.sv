// SPDX-License-Identifier: GPL-3.0-or-later
// Independent implementation of the SCSP effects path for firmware
// startup. ST-077-R2 ch. 4 specifies its registers, bus widths and mixer.
// Each 128-step pass consumes the previous set of MIXS sends. This lets
// the voices use memory while the DSP is working on an earlier sample.
module fes_saturn_boot_effect (
    input wire clk, reset, start,
    input wire [8:0] ring,
    input wire [9:0] index,
    input wire [3:0] enable,
    input wire [31:0] data,
    output reg [31:0] host_data,
    input wire send,
    input wire [3:0] bus_number,
    input wire [19:0] contribution,
    output wire active,
    output reg fault,
    output reg signed [21:0] left, right,
    output wire request, store,
    output reg [17:0] location,
    output wire [15:0] payload,
    input wire ready,
    input wire [15:0] result
);
    localparam [1:0] IDLE=0, FETCH=1, CALC=2, RETURN=3;
    reg [1:0] state;
    assign active = state!=IDLE;

    reg [6:0] pc;
    reg [15:0] pointer;
    reg [8:0] buffer;
    wire [63:0] op;
    wire [12:0] coefficient;
    wire [15:0] base;
    wire [7:0] output_level;
    wire [31:0] host;
    fes_saturn_boot_fx_store instructions (
        .clk, .reset, .index, .enable, .data, .pc, .op, .coefficient, .base, .host,
        .effect(pc[3:0]), .output_level
    );

    reg [19:0] mix [0:15];
    reg [15:0] used;
    reg [19:0] inputs [0:15];
    wire [31:0] mask = {{8{enable[3]}},{8{enable[2]}},{8{enable[1]}},{8{enable[0]}}};
    wire [3:0] bus_index = index[3:0];
    wire [19:0] mix_value = used[bus_index] ? mix[bus_index] : inputs[bus_index];
    wire launch = state==IDLE && start;
    always @(posedge clk) begin
        if (reset) begin
            used <= 0;
            for (integer n=0;n<16;n=n+1) inputs[n] <= 0;
        end
        else begin
            if (launch) begin
                used <= 0;
                for (integer n=0;n<16;n=n+1)
                    inputs[n] <= used[n] ? mix[n] : 20'd0;
            end
            if (send) begin
                used[bus_number] <= 1;
                mix[bus_number] <= contribution +
                    (used[bus_number] && !launch ? mix[bus_number] : 20'd0);
            end
            if (index[9:4]==6'h3a && |enable[2:0]) begin
                used[bus_index] <= 1;
                mix[bus_index] <= (data[19:0]&mask[19:0]) | (mix_value&~mask[19:0]);
            end
        end
    end

    // TEMP follows the circular sample pointer. MEMS holds individual
    // delay taps. Reads issued two DSP instructions earlier are forwarded
    // to the current input when the MEMS load and selection coincide.
    wire [23:0] temporary, stored_tap;
    reg [23:0] returning, delayed;
    reg [15:0] outputs [0:15];
    reg [15:0] valid;
    reg signed [25:0] acc;
    reg [23:0] y_register;
    reg [12:0] fraction;
    reg [11:0] displacement;
    wire [6:0] row = op[62:56]+pointer[6:0];
    wire [5:0] select_source = op[43:38];
    wire [4:0] nr = select_source[4:0];
    wire [23:0] tap = op[37] && op[36:32]==nr ? delayed : stored_tap;
    wire [23:0] source = !select_source[5] ? tap : !select_source[4] ?
                         {inputs[nr[3:0]],4'd0} : 24'd0; // EXTS is idle.
    wire [12:0] multiply = op[46:45]==0 ? fraction :
                           op[46:45]==1 ? coefficient :
                           op[46:45]==2 ? y_register[23:11] : {1'b0,y_register[15:4]};
    wire signed [25:0] addend = op[17] ? 26'sd0 : op[16] ? acc :
                               $signed({{2{temporary[23]}},temporary});
    wire signed [26:0] scaled_accumulator = op[21]^op[20] ?
                         $signed({acc,1'b0}) : $signed({acc[25],acc});
    wire [23:0] shifted = op[21] ? scaled_accumulator[23:0] :
                          scaled_accumulator>8388607 ? 24'h7fffff :
                          scaled_accumulator< -8388608 ? 24'h800000 : scaled_accumulator[23:0];
    wire [15:0] wrap_mask = 16'hffff >> (2'd3-buffer[8:7]);
    wire [15:0] entry = base + (op[31] ? 16'd0 : pointer) +
                        (op[1] ? {4'd0,displacement} : 16'd0) + {15'd0,op[0]};
    wire [15:0] offset = op[31] ? entry : entry & wrap_mask;

    // FETCH captures all register values, so a CPU write or an arbitrary
    // number of DDR wait cycles cannot change a pending transfer.
    reg [63:0] current;
    reg [23:0] saved_input, shifted_value;
    reg signed [23:0] x;
    reg signed [12:0] y;
    reg signed [25:0] bias;
    wire signed [36:0] product = x*y;
    wire signed [25:0] term = $signed({product[36],product[36:12]});
    wire [6:0] destination = current[54:48]+pointer[6:0];
    wire [3:0] output_index = current[27:24];
    wire [15:0] sum = (valid[output_index] ? outputs[output_index] : 16'd0) + shifted_value[23:8];
    wire signed [23:0] restored;
    fes_saturn_boot_fx_codec format (
        .linear(current[15]), .source(shifted_value), .stored(payload),
        .fetched(result), .decoded(restored)
    );
    assign request = state==CALC && |current[30:29];
    assign store = current[30];

    // Both CPUs inspect the working registers. A simultaneous host
    // store takes priority over a DSP update to the same bank.
    wire commit = state==CALC && (!request || ready);
    wire [6:0] cell_number = index[6:0];
    wire [4:0] tap_number = index[4:0];
    wire [3:0] first = {index[2:0],1'b0};
    wire [3:0] second = {index[2:0],1'b1};
    wire [23:0] host_tmp, host_tap;
    wire [31:0] host_out = {valid[first] ? outputs[first] : 16'd0,valid[second] ? outputs[second] : 16'd0};
    wire [31:0] edited = (host_out & ~mask) | (data & mask);
    wire update_temp = index[9:7]==6 && |enable[2:0];
    wire update_tap = index[9:5]==5'h1c && |enable[2:0];
    wire [6:0] temp_addr = update_temp ? cell_number : destination;
    wire [4:0] tap_addr = update_tap ? tap_number : current[36:32];
    fes_saturn_fx_ram #(.WIDTH(7),.BITS(24)) temps (
        .clk, .reset, .store(update_temp || (commit && current[55])),
        .address(temp_addr), .row, .index(cell_number),
        .value(update_temp ? (host_tmp & ~mask[23:0]) | (data[23:0] & mask[23:0]) : shifted_value),
        .q(temporary), .host(host_tmp)
    );
    fes_saturn_fx_ram #(.WIDTH(5),.BITS(24)) taps (
        .clk, .reset, .store(update_tap || (commit && current[37])),
        .address(tap_addr), .row(nr), .index(tap_number),
        .value(update_tap ? (host_tap & ~mask[23:0]) | (data[23:0] & mask[23:0]) : delayed),
        .q(stored_tap), .host(host_tap)
    );
    always @(posedge clk) begin
        if (index[9:7]==6) host_data <= {8'd0,host_tmp};
        else if (index[9:5]==5'h1c) host_data <= {8'd0,host_tap};
        else if (index[9:4]==6'h3a) host_data <= {12'd0,mix_value};
        else if (index[9:3]==7'h76) host_data <= host_out;
        else host_data <= host;
    end

    // The effect registers are signed 16-bit. Adjust send and pan in
    // 6 dB and 3 dB steps before summing into the shared master path.
    function automatic signed [21:0] route(
        input signed [15:0] value, input [2:0] level, input [3:0] pan
    );
        reg signed [31:0] product_half;
        reg signed [21:0] lane;
        begin
            product_half = value*16'sd23170;
            lane = pan[0] ? {{6{product_half[30]}},product_half[30:15]} :
                            {{6{value[15]}},value};
            route = level==0 || pan==15 ? 22'sd0 :
                       lane >>> ({1'b0,~level}+{1'b0,pan[3:1]});
        end
    endfunction
    wire signed [15:0] effect_sample = valid[pc[3:0]] ? $signed(outputs[pc[3:0]]) : 16'sd0;
    wire [3:0] pan_l = output_level[4] ? 4'd0 : output_level[3:0];
    wire [3:0] pan_r = output_level[4] ? output_level[3:0] : 4'd0;

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            pc <= 0;
            pointer <= 0;
            valid <= 0;
            acc <= 0;
            y_register <= 0;
            fraction <= 0;
            displacement <= 0;
            returning <= 0;
            delayed <= 0;
            fault <= 0;
            left <= 0;
            right <= 0;
        end else begin
            if (start && active) fault <= 1;
            case (state)
                IDLE: if (start) begin
                    state <= FETCH;
                    buffer <= ring;
                    valid <= 0;
                    pc <= 0;
                    left <= 0;
                    right <= 0;
                end
                FETCH: begin
                    state <= CALC;
                    current <= op;
                    saved_input <= source;
                    shifted_value <= shifted;
                    x <= op[47] ? source : temporary;
                    y <= multiply;
                    bias <= op[18] ? -addend : addend;
                    location <= {buffer[5:0],12'd0}+{2'd0,offset};
                    if (|op[30:29] && (!pc[0] || &op[30:29])) fault <= 1;
                end
                CALC: if (!request || ready) begin
                    acc <= term+bias;
                    if (current[19]) y_register <= saved_input;
                    if (current[22]) fraction <= current[21:20]==3 ?
                        {1'b0,shifted_value[11:0]} : shifted_value[23:11];
                    if (current[23]) displacement <= current[21:20]==3 ?
                        shifted_value[23:12] : {4'd0,saved_input[23:16]};
                    if (current[29]) returning <= restored;
                    delayed <= returning;
                    if (current[28]) begin
                        valid[output_index] <= 1;
                        outputs[output_index] <= sum;
                    end
                    pc <= pc+1'b1;
                    state <= &pc ? RETURN : FETCH;
                end
                RETURN: begin
                    left <= left + route(effect_sample,output_level[7:5],pan_l);
                    right <= right + route(effect_sample,output_level[7:5],pan_r);
                    pc <= pc+1'b1;
                    if (&pc[3:0]) begin
                        pointer <= pointer-1'b1;
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase
            if (index[9:3]==7'h76) begin
                if (|enable[3:2]) begin
                    valid[first] <= 1;
                    outputs[first] <= edited[31:16];
                end
                if (|enable[1:0]) begin
                    valid[second] <= 1;
                    outputs[second] <= edited[15:0];
                end
            end
        end
    end
endmodule
