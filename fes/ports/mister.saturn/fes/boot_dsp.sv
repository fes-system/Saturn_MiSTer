// SPDX-License-Identifier: GPL-3.0-or-later
// SCU program and data ports, internal buses and D0 transfers.
// Sega SCU User's Manual ST-097-R5 sections 2.3, 3.3 and 4.
// Two console clocks per DSP instruction, including the synchronous
// program and operand reads. All memory starts with host-supplied data.
module fes_saturn_boot_dsp (
    input wire clk, reset, valid, wr, commit,
    input wire [1:0] port,
    input wire [31:0] wdata,
    output wire selected,
    output wire [31:0] rdata,
    output reg end_irq,
    output wire fault, busy, request, store,
    output wire [26:0] location,
    output wire [3:0] lanes,
    output wire [31:0] payload,
    input wire reply,
    input wire [31:0] result
);
    reg executing, single_step, paused, end_flag, invalid;
    reg sign_bit, zero, carry, overflow;
    reg [7:0] pc, data_index;
    reg [31:0] instructions [0:255];
    reg [31:0] command;
    reg second;
    reg [5:0] ct [0:3];
    wire [31:0] operand [0:3];
    reg [31:0] rx, ry;
    reg [47:0] acc, product;
    reg [24:0] ra, wa;
    reg [7:0] top, target;
    reg [11:0] loops;
    reg delay_slot, repeat_next;

    // D0 is asynchronous to instruction fetch. A transfer occupies one
    // bank. Branches and NOPs can run while the programmer polls T0.
    reg moving, outgoing, preserve, primed, lower;
    reg [1:0] bank;
    reg [7:0] amount;
    reg [26:0] external_address;
    reg [2:0] mode;
    assign busy = moving;
    wire normal = external_address[26:20]==7'h60;
    wire peripheral = external_address[26:19]==8'hb4 || external_address[26:19]==8'hb8 ||
                      external_address[26:18]==9'h172 || external_address[26:19]==8'hbc ||
                      external_address[26:12]==15'h5f00;
    wire permitted = peripheral || normal;
    wire split = outgoing && peripheral && mode!=1;
    wire [7:0] distance = mode==0 ? 8'd0 : 8'd1 << mode;
    wire [26:0] following = external_address+
        (split ? {19'd0,distance} : (outgoing && peripheral) || mode[1] ? 27'd4 : 27'd0);
    wire [31:0] word_out = operand[bank];
    assign request = moving && primed && !reset && permitted;
    assign store = outgoing;
    assign location = external_address;
    assign lanes = split ? (external_address[1] ? 4'b0011 : 4'b1100) : 4'b1111;
    assign payload = split ? {2{lower ? word_out[15:0] : word_out[31:16]}} : word_out;
    wire beat = request && reply;
    wire word_done = beat && (!split || lower);

    wire control = port==0;
    wire idle = !executing && !moving;
    assign selected = valid && !reset && (control || (idle && (wr || port==3)));
    wire host = selected && commit;
    wire change = host && wr && control;
    wire [31:0] status = {8'd0,moving,sign_bit,zero,carry,overflow,end_flag,1'b0,executing,
                          8'd0,pc};
    assign rdata = control ? status : operand[data_index[7:6]];
    always @(posedge clk) begin
        if (host && wr && port==1) instructions[pc] <= wdata;
        command <= instructions[pc];
    end

    wire parallel_op = command[31:30]==0;
    wire immediate = command[31:30]==2;
    wire transfer = command[31:28]==12;
    wire branch = command[31:28]==13;
    wire loop_op = command[31:28]==14;
    wire halt = command[31:28]==15;
    wire [3:0] op = command[29:26];
    wire [2:0] x_move = command[25:23];
    wire [2:0] xs = command[22:20];
    wire [2:0] y_move = command[19:17];
    wire [2:0] ys = command[16:14];
    wire [1:0] move = command[13:12];
    wire [3:0] destination = immediate ? command[29:26] : command[11:8];
    wire [3:0] source = command[3:0];
    wire [31:0] x_in = operand[xs[1:0]];
    wire [31:0] y_in = operand[ys[1:0]];
    wire [31:0] d_in = operand[source[1:0]];
    wire [47:0] multiplier = $signed(rx)*$signed(ry);

    // Flags and ALU output belong to this operation. X, Y and D1 read
    // the pre-instruction registers, then commit together on one edge.
    wire subtract = op==5;
    wire [32:0] sum = {1'b0,acc[31:0]} + {1'b0,product[31:0]^{32{subtract}}} + {32'd0,subtract};
    wire [48:0] wide_sum = {1'b0,acc}+{1'b0,product};
    reg [47:0] alu;
    reg next_carry, next_overflow, bad_alu;
    always @* begin
        alu = acc;
        next_carry = 0;
        next_overflow = overflow;
        bad_alu = 0;
        case (op)
            0: ;
            1: alu[31:0] = acc[31:0] & product[31:0];
            2: alu[31:0] = acc[31:0] | product[31:0];
            3: alu[31:0] = acc[31:0] ^ product[31:0];
            4,5: begin
                alu[31:0] = sum[31:0];
                next_carry = sum[32]^subtract;
                next_overflow = (acc[31]^sum[31]) && !(acc[31]^product[31]^subtract);
            end
            6: begin
                alu = wide_sum[47:0];
                next_carry = wide_sum[48];
                next_overflow = (acc[47]^wide_sum[47]) && acc[47]==product[47];
            end
            8,9: begin
                alu[31:0] = {op[0] ? acc[0] : acc[31],acc[31:1]};
                next_carry = acc[0];
            end
            10,11: begin
                alu[31:0] = {acc[30:0],op[0] && acc[31]};
                next_carry = acc[31];
            end
            15: begin
                alu[31:0] = {acc[23:0],acc[31:24]};
                next_carry = acc[24];
            end
            default: bad_alu = 1;
        endcase
    end
    wire [4:0] flags = {1'b0,moving,carry,sign_bit,zero};
    wire [4:0] condition = command[23:19];
    wire matches_flag = !command[25] || (|(condition & flags))==command[24];
    wire known_test = !command[25] || condition==1 || condition==2 || condition==3 ||
                      condition==4 || condition==8;
    wire d1 = parallel_op && move!=0;
    wire write_back = d1 || (immediate && matches_flag);
    wire [31:0] literal = command[25] ? {{13{command[18]}},command[18:0]} :
                                        {{7{command[24]}},command[24:0]};
    wire [31:0] value = immediate ? literal : move==1 ? {{24{command[7]}},command[7:0]} :
                        source==9 ? alu[31:0] : source==10 ? alu[47:16] : d_in;
    wire [7:0] length = command[13] ? d_in[7:0] : command[7:0];
    wire unsupported = command[31:30]==1 ||
        (parallel_op && (bad_alu || move==2 || (move==3 && source>=8 && source!=9 && source!=10))) ||
        ((immediate || branch) && !known_test) ||
        ((immediate || d1) && (destination==8 || destination==9)) ||
        (immediate && (destination==11 || destination>12)) ||
        (transfer && (command[10] || length==0));
    // Keep requests stable across arbitrary bus latency. Commands that
    // need a data port wait until the DMA write has become visible.
    wire available = !moving || branch || command==0;
    wire run = executing && !paused && !invalid && !change && !reset;
    wire execute = run && second && available && !unsupported;
    assign fault = !reset && (invalid || (moving && !permitted));

    for (genvar n=0;n<4;n=n+1) begin: data_banks
        reg [31:0] mem [0:63];
        reg [31:0] q;
        wire [5:0] address = idle ? data_index[5:0] : ct[n];
        wire direct = host && port==3 && wr && data_index[7:6]==n;
        wire copy = word_done && bank==n;
        wire put = execute && write_back && destination==n;
        wire x_inc = parallel_op && (x_move[2] || x_move[1:0]==3) && xs[2] && xs[1:0]==n;
        wire y_inc = parallel_op && (y_move[2] || y_move[1:0]==3) && ys[2] && ys[1:0]==n;
        wire d_inc = ((parallel_op && move==3 && !source[3]) ||
                      (transfer && command[13])) && source[2] && source[1:0]==n;
        always @(posedge clk) begin
            q <= mem[address];
            if (direct || put || (copy && !outgoing))
                mem[address] <= direct ? wdata : put ? value : result;
            if (reset) ct[n] <= 0;
            else if (execute && d1 && destination==12+n) ct[n] <= value[5:0];
            else if (copy || put || (execute && (x_inc || y_inc || d_inc))) ct[n] <= ct[n]+1'b1;
        end
        assign operand[n]=q;
    end

    always @(posedge clk) begin
        end_irq <= 0;
        if (reset) begin
            pc <= 0;
            data_index <= 0;
            executing <= 0;
            paused <= 0;
            single_step <= 0;
            second <= 0;
            delay_slot <= 0;
            repeat_next <= 0;
            end_flag <= 0;
            invalid <= 0;
            moving <= 0;
            primed <= 0;
            {sign_bit,zero,carry,overflow} <= 0;
            acc <= 0;
            product <= 0;
            rx <= 0;
            ry <= 0;
            ra <= 0;
            wa <= 0;
            top <= 0;
            loops <= 0;
        end else begin
            second <= run && !second;
            if (run && second && available && unsupported) invalid <= 1;
            if (host) case (port)
                0: if (!wr) end_flag <= 0;
                   else if (idle) begin
                       if (wdata[15]) begin
                           pc <= wdata[7:0];
                           delay_slot <= 0;
                           repeat_next <= 0;
                       end
                       executing <= |wdata[17:16];
                       single_step <= wdata[17] && !wdata[16];
                       paused <= 0;
                   end else if (wdata[26]) paused <= 0;
                   else if (wdata[25]) paused <= 1;
                   else if (!wdata[16]) executing <= 0;
                1: pc <= pc+1'b1;
                2: data_index <= wdata[7:0];
                3: data_index[5:0] <= data_index[5:0]+1'b1;
            endcase

            if (moving) primed <= 1;
            if (beat) begin
                external_address <= following;
                lower <= split && !lower;
                if (word_done) begin
                    primed <= 0;
                    amount <= amount-1'b1;
                    if (amount==1) moving <= 0;
                    if (!preserve) begin
                        if (outgoing) wa <= following[26:2];
                        else ra <= following[26:2];
                    end
                end
            end
            if (execute) begin
                pc <= delay_slot ? target : pc+1'b1;
                delay_slot <= 0;
                if (repeat_next) begin
                    if (loops!=0) begin
                        pc <= pc;
                        loops <= loops-1'b1;
                    end else repeat_next <= 0;
                end
                if (single_step || halt) executing <= 0;
                if (halt && command[27]) begin
                    end_flag <= 1;
                    end_irq <= 1;
                end
                if (branch && matches_flag) begin
                    delay_slot <= 1;
                    target <= command[7:0];
                end
                if (loop_op) begin
                    if (command[27]) repeat_next <= 1;
                    else if (loops!=0) begin
                        loops <= loops-1'b1;
                        target <= top;
                        delay_slot <= 1;
                    end
                end
                if (parallel_op) begin
                    if (op!=0) begin
                        sign_bit <= op==6 ? alu[47] : alu[31];
                        zero <= op==6 ? alu==0 : alu[31:0]==0;
                        carry <= next_carry;
                        overflow <= next_overflow;
                    end
                    if (x_move[2]) rx <= x_in;
                    if (x_move[1:0]==2) product <= multiplier;
                    if (x_move[1:0]==3) product <= {{16{x_in[31]}},x_in};
                    if (y_move[2]) ry <= y_in;
                    case (y_move[1:0])
                        1: acc <= 0;
                        2: acc <= alu;
                        3: acc <= {{16{y_in[31]}},y_in};
                        default: ;
                    endcase
                end
                if (write_back) case (destination)
                    4: rx <= value;
                    5: product <= {{16{value[31]}},value};
                    6: ra <= value[24:0];
                    7: wa <= value[24:0];
                    10: loops <= value[11:0];
                    11: top <= value[7:0];
                    12: if (immediate) begin
                        top <= pc+1'b1;
                        target <= value[7:0];
                        delay_slot <= 1;
                    end
                    default: ;
                endcase
                if (transfer) begin
                    moving <= 1;
                    primed <= 0;
                    lower <= 0;
                    mode <= command[17:15];
                    outgoing <= command[12];
                    bank <= command[9:8];
                    preserve <= command[14];
                    amount <= length;
                    external_address <= {command[12] ? wa : ra,2'b00};
                end
            end
        end
    end
endmodule
