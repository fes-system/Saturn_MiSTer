// SPDX-License-Identifier: GPL-3.0-or-later
// SH-2 integer execution engine. All addresses are byte addresses. A request
// transfers exactly once on valid && ready. The addressed byte of a read or
// write at e.g. offset 0 is data[31:24], including narrow peripheral cycles.
module fes_sh2 (
    input  wire        clk, reset, manual_reset, stop_multiply,
    output wire        valid, wr, fetch, locked, tas_read,
    output wire [31:0] addr, wdata,
    output wire [3:0]  lanes,
    input  wire        ready,
    input  wire [31:0] rdata,
    input  wire [3:0]  irq_level,
    input  wire [7:0]  irq_vector,
    input  wire        nmi, dma_error, breakpoint,
    output reg         irq_accept,
    output wire        sleeping,
    output reg  [31:0] pc,
    output reg  [15:0] insn,
    output wire        execute
);
    localparam [1:0] B = 0, W = 1, L = 2;
    localparam [4:0] START_PC = 0, START_SP = 1, FETCH = 2, EXEC = 3,
                     DATA = 4, MODIFY = 5, READ_MAC = 6, PRODUCT = 7,
                     ACCUMULATE = 8, POP_PC = 9, POP_SR = 10, PUSH_SR = 11,
                     PUSH_PC = 12, VECTOR = 13, ASLEEP = 14;
    localparam [3:0] GENERAL = 0, SYS_SR = 1, SYS_GBR = 2, SYS_VBR = 3,
                     SYS_MACH = 4, SYS_MACL = 5, SYS_PR = 6, STORE = 7,
                     TEST = 8, TEST_SET = 9, LOGIC_AND = 10, LOGIC_XOR = 11,
                     LOGIC_OR = 12, DOT = 13;
    localparam [2:0] SHORT = 0, FULL = 1, PLUS_L = 2, PLUS_W = 3;

    reg [4:0] state;
    // FES Saturn: two read ports on 16 words are a poor fit for two M20Ks.
    (* ramstyle = "MLAB" *) reg [31:0] r [0:15];
    reg [31:0] pr, gbr, vbr, mach, macl;
    reg [9:0] sr;
    reg [31:0] target;
    reg slot, defer_irq;
    reg [31:0] fault_pc, fault_status, vector_addr;
    reg [31:0] ea, payload;
    reg [1:0] width_code;
    reg [3:0] dest, action;
    reg increment;
    reg [3:0] pointer;
    reg signed [32:0] factor_a, factor_b;
    reg [63:0] product;
    reg [2:0] mul_op;

    wire [3:0] n = insn[11:8], m = insn[7:4];
    wire [31:0] rn = r[n], rm = r[m], r0 = r[0], sp = r[15];
    wire [31:0] status = {22'b0, sr};
    wire t = sr[0], sat = sr[1], q = sr[8], div_sign = sr[9];
    wire [31:0] seq_pc = pc + 2;
    wire [31:0] next_pc = slot ? target : seq_pc;
    wire [31:0] rel_pc = next_pc + 2;
    wire [31:0] literal = {rel_pc[31:2], 2'b00};
    wire [31:0] imm = {24'b0, insn[7:0]};
    wire [31:0] simm = {{24{insn[7]}}, insn[7:0]};
    wire [31:0] disp4 = {28'b0, insn[3:0]};
    wire [31:0] disp12 = {{19{insn[11]}}, insn[11:0], 1'b0};
    wire [31:0] diff = rn - rm;
    wire [31:0] sum = rn + rm;
    wire [31:0] xbits = rn ^ rm;
    wire [32:0] adc = {1'b0, rn} + {1'b0, rm} + {32'b0, t};
    wire [32:0] sbc = {1'b0, rn} - {1'b0, rm} - {32'b0, t};
    wire [32:0] negc = 33'b0 - {1'b0, rm} - {32'b0, t};
    wire [32:0] shifted = {1'b0, rn[30:0], t};
    wire [32:0] div_step = (q ^ div_sign) ? shifted + {1'b0, rm}
                                          : shifted - {1'b0, rm};
    wire next_q = rn[31] ^ div_step[32] ^ div_sign;
    // Saturation limits the accumulator, never the incoming product.
    // The full signed product plus a 48-bit accumulator fits in 64 bits.
    wire [63:0] addend = !sat ? {mach, macl} : mul_op == PLUS_W ?
                         {{32{macl[31]}}, macl} : {{16{mach[15]}}, mach[15:0], macl};
    wire [63:0] acc = addend + product;
    wire [31:0] step = 32'd1 << width_code;

    function automatic [31:0] extend(input [31:0] value, input [1:0] size);
        case (size)
            B: extend = {{24{value[7]}}, value[7:0]};
            W: extend = {{16{value[15]}}, value[15:0]};
            default: extend = value;
        endcase
    endfunction

    wire [15:0] half_rd = addr[1] ? rdata[15:0] : rdata[31:16];
    wire [7:0] byte_rd = addr[0] ? half_rd[7:0] : half_rd[15:8];
    wire [31:0] loaded = width_code == B ? extend({24'b0, byte_rd}, B) :
                         width_code == W ? extend({16'b0, half_rd}, W) : rdata;

    // The CPU owns the bus until completion of each phase. A bus arbiter
    // must keep another master out between a read and its locked write.
    wire narrow = state == DATA || state == MODIFY || state == READ_MAC;
    assign fetch = state == FETCH;
    wire bad_fetch = pc[0] || pc[31:9] == 23'h7fffff;
    assign valid = !reset && (state == START_PC || state == START_SP ||
                   (fetch && !bad_fetch) || narrow || state == POP_PC || state == POP_SR ||
                   state == PUSH_PC || state == PUSH_SR || state == VECTOR);
    assign wr = (state == DATA && action == STORE) || state == MODIFY ||
                state == PUSH_PC || state == PUSH_SR;
    assign tas_read = state == DATA && action == TEST_SET;
    assign locked = (state == DATA && action >= TEST_SET && action <= LOGIC_OR)
                    || state == MODIFY;
    assign addr = fetch ? pc : state == START_PC ? vector_addr :
                  state == START_SP ? vector_addr + 4 :
                  state == PUSH_SR || state == PUSH_PC ? sp - 4 :
                  state == POP_PC || state == POP_SR ? sp :
                  state == VECTOR ? vector_addr : ea;
    assign lanes = fetch ? (pc[1] ? 4'b0011 : 4'b1100) :
                   !narrow || width_code == L ? 4'b1111 :
                   width_code == W ? (ea[1] ? 4'b0011 : 4'b1100) :
                   (4'b1000 >> ea[1:0]);
    assign wdata = state == PUSH_PC ? fault_pc :
                   state == PUSH_SR ? fault_status :
                   width_code == B ? {4{payload[7:0]}} :
                   width_code == W ? {2{payload[15:0]}} : payload;
    assign sleeping = state == ASLEEP;
    wire interrupt = !defer_irq && (nmi || irq_level > sr[7:4]);
    wire exception_pending = !slot && (dma_error || breakpoint || interrupt);
    assign execute = state == EXEC && !exception_pending;

    reg [31:0] pc_d;
    reg [15:0] insn_d;
    reg irq_accept_d;
    reg [4:0] state_d;
    reg [31:0] pr_d, gbr_d, vbr_d, mach_d, macl_d;
    reg [9:0] sr_d;
    reg [31:0] target_d;
    reg slot_d, defer_irq_d;
    reg [31:0] fault_pc_d, fault_status_d, vector_addr_d;
    reg [31:0] ea_d, payload_d;
    reg [1:0] width_code_d;
    reg [3:0] dest_d, action_d;
    reg increment_d;
    reg [3:0] pointer_d;
    reg signed [32:0] factor_a_d, factor_b_d;
    reg [63:0] product_d;
    reg [2:0] mul_op_d;

    // A single write port covers arithmetic, load data and stack changes.
    // Post-increment reserves the base-register write at issue and the
    // load writes the destination when the bus completes.
    reg gpr_we;
    reg [3:0] gpr_sel;
    reg [31:0] gpr_data;
    task automatic put(input [3:0] index, input [31:0] data);
        begin
            gpr_we = 1;
            gpr_sel = index;
            gpr_data = data;
        end
    endtask
    task automatic write_carry(input [32:0] result);
        begin
            put(n, result[31:0]);
            sr_d[0] = result[32];
        end
    endtask
    task automatic write_shift(input [32:0] result);
        begin
            put(n, result[32:1]);
            sr_d[0] = result[0];
        end
    endtask

    task automatic trap(input [7:0] vector, input [31:0] resume);
        begin
            state_d = PUSH_SR;
            fault_pc_d = resume;
            fault_status_d = status;
            vector_addr_d = vbr + {22'b0, vector, 2'b0};
            slot_d = 0;
            defer_irq_d = 0;
        end
    endtask
    task automatic illegal;
        trap(slot ? 8'd6 : 8'd4, slot ? target : pc);
    endtask
    task automatic branch(input [31:0] destination, input link);
        if (slot) illegal();
        else begin
            target_d = destination;
            slot_d = 1;
            if (link) pr_d = rel_pc;
        end
    endtask

    function automatic unaligned(input [1:0] a, input [1:0] size);
        unaligned = (a[0] && size != B) || (a[1] && size == L);
    endfunction

    function automatic address_error(input [31:8] page, input [1:0] offset, input [1:0] size,
                                     input tas, input relative_load);
        reg peripheral;
        begin
            peripheral = page[31:9] == 23'h7fffff;
            address_error = unaligned(offset, size) ||
                (peripheral && (page[8] ? size == B : size == L)) ||
                ((tas || relative_load) && (peripheral || page[31:30] == 2'b01)) ||
                (tas && page[31:29] == 3'b110);
        end
    endfunction

    task automatic access(input [31:0] a, input [1:0] size, input [3:0] op,
                          input [3:0] reg_num, input [31:0] value,
                          input post, input [3:0] base);
        begin
            state_d = DATA;
            ea_d = a;
            width_code_d = size;
            action_d = op;
            dest_d = reg_num;
            payload_d = value;
            increment_d = post;
            pointer_d = base;
        end
    endtask
    task automatic load(input [31:0] a, input [1:0] size, input [3:0] reg_num);
        access(a, size, GENERAL, reg_num, 0, 0, 0);
    endtask
    task automatic write_mem(input [31:0] a, input [1:0] size, input [31:0] data);
        access(a, size, STORE, 0, data, 0, 0);
    endtask
    task automatic push(input [31:0] data, input [1:0] size);
        reg [31:0] a;
        begin
            a = rn - (32'd1 << size);
            write_mem(a, size, data);
            put(n, a);
        end
    endtask
    task automatic pop(input [3:0] sysreg);
        access(rn, L, sysreg, 0, 0, 1, n);
    endtask
    task automatic multiply(input signed [32:0] a, input signed [32:0] b,
                            input [2:0] op);
        begin
            factor_a_d = a;
            factor_b_d = b;
            mul_op_d = op;
            state_d = PRODUCT;
        end
    endtask
    // SH7604 table 4.10. All control/system register transfers defer
    // interrupts through the following instruction, including the memory
    // forms. Faults still enter trap() and clear the deferral.
    function automatic inhibit_interrupt(input [15:12] group, input [7:0] code);
        case ({group, code[3:0]})
            8'h02, 8'h0a,               // STC, STS
            8'h42, 8'h43, 8'h46, 8'h47, // STS.L, STC.L, LDS.L, LDC.L
            8'h4a, 8'h4e: inhibit_interrupt = code[7:4] <= 2; // LDS, LDC
            default: inhibit_interrupt = 0;
        endcase
    endfunction

    always @(posedge clk) begin
        if (gpr_we) r[gpr_sel] <= gpr_data;
        pc <= pc_d;
        insn <= insn_d;
        irq_accept <= irq_accept_d;
        state <= state_d;
        pr <= pr_d;
        gbr <= gbr_d;
        vbr <= vbr_d;
        mach <= mach_d;
        macl <= macl_d;
        sr <= sr_d;
        target <= target_d;
        slot <= slot_d;
        defer_irq <= defer_irq_d;
        fault_pc <= fault_pc_d;
        fault_status <= fault_status_d;
        vector_addr <= vector_addr_d;
        ea <= ea_d;
        payload <= payload_d;
        width_code <= width_code_d;
        dest <= dest_d;
        action <= action_d;
        increment <= increment_d;
        pointer <= pointer_d;
        factor_a <= factor_a_d;
        factor_b <= factor_b_d;
        product <= product_d;
        mul_op <= mul_op_d;
    end

    always @* begin
        gpr_we = 0;
        gpr_sel = n;
        gpr_data = 0;
        pc_d = pc;
        insn_d = insn;
        state_d = state;
        pr_d = pr;
        gbr_d = gbr;
        vbr_d = vbr;
        mach_d = mach;
        macl_d = macl;
        sr_d = sr;
        target_d = target;
        slot_d = slot;
        defer_irq_d = defer_irq;
        fault_pc_d = fault_pc;
        fault_status_d = fault_status;
        vector_addr_d = vector_addr;
        ea_d = ea;
        payload_d = payload;
        width_code_d = width_code;
        dest_d = dest;
        action_d = action;
        increment_d = increment;
        pointer_d = pointer;
        factor_a_d = factor_a;
        factor_b_d = factor_b;
        product_d = product;
        mul_op_d = mul_op;
        irq_accept_d = 0;
        if (reset) begin
            state_d = START_PC;
            vector_addr_d = manual_reset ? 8 : 0;
            slot_d = 0;
            defer_irq_d = 0;
            vbr_d = 0;
            sr_d = 10'h0f0;
            pc_d = 0;
            insn_d = 0;
        end else case (state)
            START_PC: if (ready) begin
                pc_d = rdata;
                state_d = START_SP;
            end
            START_SP: if (ready) begin
                put(15, rdata);
                state_d = FETCH;
            end
            FETCH: if (bad_fetch) trap(9, pc);
                   else if (ready) begin
                       insn_d = half_rd;
                       state_d = EXEC;
                   end
            PUSH_SR: if (ready) begin
                put(15, addr);
                state_d = PUSH_PC;
            end
            PUSH_PC: if (ready) begin
                put(15, addr);
                state_d = VECTOR;
            end
            VECTOR: if (ready) begin
                pc_d = rdata;
                state_d = FETCH;
            end
            POP_PC: if (ready) begin
                target_d = rdata;
                put(15, sp + 4);
                state_d = POP_SR;
            end
            POP_SR: if (ready) begin
                slot_d = 1;
                sr_d = rdata[9:0] & 10'h3f3;
                put(15, sp + 4);
                state_d = FETCH;
            end
            DATA: if (ready) begin
                state_d = FETCH;
                if (increment) put(pointer, ea + step);
                case (action)
                    GENERAL: put(dest, loaded);
                    SYS_SR: sr_d = loaded[9:0] & 10'h3f3;
                    SYS_GBR: gbr_d = loaded;
                    SYS_VBR: vbr_d = loaded;
                    SYS_MACH: mach_d = loaded;
                    SYS_MACL: macl_d = loaded;
                    SYS_PR: pr_d = loaded;
                    TEST: sr_d[0] = (byte_rd & insn[7:0]) == 0;
                    TEST_SET, LOGIC_AND, LOGIC_XOR, LOGIC_OR: begin
                        state_d = MODIFY;
                        case (action)
                            TEST_SET: begin
                                sr_d[0] = byte_rd == 0;
                                payload_d[7:0] = byte_rd | 8'h80;
                            end
                            LOGIC_AND: payload_d[7:0] = byte_rd & insn[7:0];
                            LOGIC_XOR: payload_d[7:0] = byte_rd ^ insn[7:0];
                            default: payload_d[7:0] = byte_rd | insn[7:0];
                        endcase
                    end
                    DOT: begin
                        state_d = READ_MAC;
                        ea_d = n == m ? ea + step : rm;
                        factor_a_d = {loaded[31], loaded};
                    end
                    default: ;
                endcase
            end
            MODIFY: if (ready) state_d = FETCH;
            READ_MAC: if (ready) begin
                put(m, ea + step);
                factor_b_d = {loaded[31], loaded};
                mul_op_d = width_code == W ? PLUS_W : PLUS_L;
                state_d = PRODUCT;
            end
            PRODUCT: if (!stop_multiply) begin
                product_d = factor_a * factor_b;
                state_d = ACCUMULATE;
            end
            ACCUMULATE: begin
                state_d = FETCH;
                case (mul_op)
                    SHORT: macl_d = product[31:0];
                    FULL: {mach_d, macl_d} = product;
                    PLUS_W: if (!sat) {mach_d, macl_d} = acc;
                            else if (acc[32] == acc[31]) macl_d = acc[31:0];
                            else begin
                                macl_d = {acc[32], {31{!acc[32]}}};
                                mach_d[0] = 1;
                            end
                    default: if (!sat) {mach_d, macl_d} = acc;
                             else if (acc[63:48] == {16{acc[47]}})
                                 {mach_d, macl_d} = acc;
                             else {mach_d, macl_d} = {{17{acc[63]}}, {47{!acc[63]}}};
                endcase
            end
            default: begin // EXEC or ASLEEP, outside any outstanding transfer
                defer_irq_d = 0;
                if (exception_pending) begin
                    if (dma_error) trap(10, pc);
                    else if (nmi && !defer_irq) begin
                        trap(11, pc);
                        sr_d[7:4] = 15;
                    end else if (breakpoint) trap(12, pc);
                    else begin
                        trap(irq_vector, pc);
                        sr_d[7:4] = irq_level;
                    end
                    irq_accept_d = 1;
                end else if (state == EXEC) begin
                    state_d = FETCH;
                    pc_d = next_pc;
                    defer_irq_d = inhibit_interrupt(insn[15:12], insn[7:0]);
                    slot_d = 0;
                    case (insn[15:12])
                        4'h0: casez (insn[11:0])
                            12'h008: sr_d[0] = 0; // CLRT
                            12'h009: ; // NOP
                            12'h00b: branch(pr, 0);
                            12'h018: sr_d[0] = 1;
                            12'h019: begin sr_d[9:8] = 0; sr_d[0] = 0; end
                            12'h01b: state_d = ASLEEP;
                            12'h028: {mach_d, macl_d} = 0;
                            12'h02b: if (slot) illegal();
                                      else if (sp[1:0] != 0) trap(9, pc);
                                      else state_d = POP_PC;
                            12'h?02: put(n, status);
                            12'h?12: put(n, gbr);
                            12'h?22: put(n, vbr);
                            12'h?03: branch(rel_pc + rn, 1);
                            12'h?23: branch(rel_pc + rn, 0);
                            12'h??4, 12'h??5, 12'h??6: write_mem(rn + r0, insn[1:0], rm);
                            12'h??7: multiply({1'b0, rn}, {1'b0, rm}, SHORT);
                            12'h?29: put(n, {31'b0, t});
                            12'h?0a: put(n, mach);
                            12'h?1a: put(n, macl);
                            12'h?2a: put(n, pr);
                            12'h??c, 12'h??d, 12'h??e: load(rm + r0, insn[1:0], n);
                            12'h??f: if (address_error(rm[31:8], rm[1:0], L, 0, 0)) trap(9, slot ? target : pc);
                                      else access(rn, L, DOT, 0, 0, 1, n);
                            default: illegal();
                        endcase
                        4'h1: write_mem(rn + (disp4 << 2), L, rm);
                        4'h2: case (insn[3:0])
                            4'h0, 4'h1, 4'h2: write_mem(rn, insn[1:0], rm);
                            4'h4, 4'h5, 4'h6: push(rm, insn[1:0]);
                            4'h7: begin
                                sr_d[9:8] = {rm[31], rn[31]};
                                sr_d[0] = xbits[31];
                            end
                            4'h8: sr_d[0] = (rn & rm) == 0;
                            4'h9: put(n, rn & rm);
                            4'ha: put(n, xbits);
                            4'hb: put(n, rn | rm);
                            4'hc: sr_d[0] = xbits[7:0] == 0 || xbits[15:8] == 0 ||
                                               xbits[23:16] == 0 || xbits[31:24] == 0;
                            4'hd: put(n, {rm[15:0], rn[31:16]});
                            4'he: multiply({17'b0, rn[15:0]}, {17'b0, rm[15:0]}, SHORT);
                            4'hf: multiply({{17{rn[15]}}, rn[15:0]},
                                                {{17{rm[15]}}, rm[15:0]}, SHORT);
                            default: illegal();
                        endcase
                        4'h3: case (insn[3:0])
                            4'h0: sr_d[0] = rn == rm;
                            4'h2: sr_d[0] = rn >= rm;
                            4'h3: sr_d[0] = $signed(rn) >= $signed(rm);
                            4'h4: begin
                                put(n, div_step[31:0]);
                                sr_d[8] = next_q;
                                sr_d[0] = next_q == div_sign;
                            end
                            4'h5: multiply({1'b0, rn}, {1'b0, rm}, FULL);
                            4'h6: sr_d[0] = rn > rm;
                            4'h7: sr_d[0] = $signed(rn) > $signed(rm);
                            4'h8: put(n, diff);
                            4'ha: write_carry(sbc);
                            4'hb: begin
                                put(n, diff);
                                sr_d[0] = xbits[31] && (rn[31] ^ diff[31]);
                            end
                            4'hc: put(n, sum);
                            4'hd: multiply({rn[31], rn}, {rm[31], rm}, FULL);
                            4'he: write_carry(adc);
                            4'hf: begin
                                put(n, sum);
                                sr_d[0] = !xbits[31] && (rn[31] ^ sum[31]);
                            end
                            default: illegal();
                        endcase
                        4'h4: casez (insn[7:0])
                            8'h00, 8'h20: write_carry({rn, 1'b0});
                            8'h01: write_shift({1'b0, rn});
                            8'h02: push(mach, L);
                            8'h03: push(status, L);
                            8'h04: write_carry({rn, rn[31]});
                            8'h05: write_shift({rn[0], rn});
                            8'h06: pop(SYS_MACH);
                            8'h07: pop(SYS_SR);
                            8'h08: put(n, rn << 2);
                            8'h09: put(n, rn >> 2);
                            8'h0a: mach_d = rn;
                            8'h0b: branch(rn, 1);
                            8'h0e: sr_d = rn[9:0] & 10'h3f3;
                            8'h10: begin put(n, rn - 1); sr_d[0] = rn == 1; end
                            8'h11: sr_d[0] = !rn[31];
                            8'h12: push(macl, L);
                            8'h13: push(gbr, L);
                            8'h15: sr_d[0] = !rn[31] && rn != 0;
                            8'h16: pop(SYS_MACL);
                            8'h17: pop(SYS_GBR);
                            8'h18: put(n, rn << 8);
                            8'h19: put(n, rn >> 8);
                            8'h1a: macl_d = rn;
                            8'h1b: access(rn, B, TEST_SET, 0, 0, 0, 0);
                            8'h1e: gbr_d = rn;
                            8'h21: write_shift({rn[31], rn});
                            8'h22: push(pr, L);
                            8'h23: push(vbr, L);
                            8'h24: write_carry({rn, t});
                            8'h25: write_shift({t, rn});
                            8'h26: pop(SYS_PR);
                            8'h27: pop(SYS_VBR);
                            8'h28: put(n, rn << 16);
                            8'h29: put(n, rn >> 16);
                            8'h2a: pr_d = rn;
                            8'h2b: branch(rn, 0);
                            8'h2e: vbr_d = rn;
                            8'h?f: if (address_error(rm[31:8], rm[1:0], W, 0, 0)) trap(9, slot ? target : pc);
                                      else access(rn, W, DOT, 0, 0, 1, n);
                            default: illegal();
                        endcase
                        4'h5: load(rm + (disp4 << 2), L, n);
                        4'h6: case (insn[3:0])
                            4'h0, 4'h1, 4'h2: load(rm, insn[1:0], n);
                            4'h3: put(n, rm);
                            4'h4, 4'h5, 4'h6: begin
                                    load(rm, insn[1:0], n);
                                    if (m != n) put(m, rm + (32'd1 << insn[1:0]));
                                end
                            4'h7: put(n, ~rm);
                            4'h8: put(n, {rm[31:16], rm[7:0], rm[15:8]});
                            4'h9: put(n, {rm[15:0], rm[31:16]});
                            4'ha: write_carry(negc);
                            4'hb: put(n, -rm);
                            4'hc: put(n, {24'b0, rm[7:0]});
                            4'hd: put(n, {16'b0, rm[15:0]});
                            4'he: put(n, extend(rm, B));
                            4'hf: put(n, extend(rm, W));
                        endcase
                        4'h7: put(n, rn + simm);
                        4'h8: case (insn[11:8])
                            4'h0: write_mem(rm + disp4, B, r0);
                            4'h1: write_mem(rm + (disp4 << 1), W, r0);
                            4'h4: load(rm + disp4, B, 0);
                            4'h5: load(rm + (disp4 << 1), W, 0);
                            4'h8: sr_d[0] = r0 == simm;
                            4'h9, 4'hb, 4'hd, 4'hf: if (slot) illegal();
                                else if (t != insn[9]) begin
                                    if (insn[10]) branch(rel_pc + (simm << 1), 0);
                                    else pc_d = rel_pc + (simm << 1);
                                end
                            default: illegal();
                        endcase
                        4'h9: load(rel_pc + (imm << 1), W, n);
                        4'ha: branch(rel_pc + disp12, 0);
                        4'hb: branch(rel_pc + disp12, 1);
                        4'hc: case (insn[11:8])
                            4'h0: write_mem(gbr + imm, B, r0);
                            4'h1: write_mem(gbr + (imm << 1), W, r0);
                            4'h2: write_mem(gbr + (imm << 2), L, r0);
                            4'h3: if (slot) illegal();
                                      else trap(insn[7:0], seq_pc);
                            4'h4: load(gbr + imm, B, 0);
                            4'h5: load(gbr + (imm << 1), W, 0);
                            4'h6: load(gbr + (imm << 2), L, 0);
                            4'h7: put(0, literal + (imm << 2));
                            4'h8: sr_d[0] = (r0 & imm) == 0;
                            4'h9: put(0, r0 & imm);
                            4'ha: put(0, r0 ^ imm);
                            4'hb: put(0, r0 | imm);
                            4'hc: access(gbr + r0, B, TEST, 0, 0, 0, 0);
                            4'hd: access(gbr + r0, B, LOGIC_AND, 0, 0, 0, 0);
                            4'he: access(gbr + r0, B, LOGIC_XOR, 0, 0, 0, 0);
                            4'hf: access(gbr + r0, B, LOGIC_OR, 0, 0, 0, 0);
                        endcase
                        4'hd: load(literal + (imm << 2), L, n);
                        4'he: put(n, simm);
                        default: illegal();
                    endcase
                    // Check the completed address once, before committing
                    // a post-increment or pre-decrement.
                    if (state_d == DATA && address_error(ea_d[31:8], ea_d[1:0], width_code_d,
                        action_d == TEST_SET, insn[15:12] == 9 || insn[15:12] == 13)) begin
                        gpr_we = 0;
                        trap(9, slot ? target : pc);
                    end
                end
            end
        endcase
    end
endmodule
