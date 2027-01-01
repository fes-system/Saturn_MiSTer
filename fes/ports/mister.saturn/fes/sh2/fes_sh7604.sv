// SPDX-License-Identifier: GPL-3.0-or-later
// Transaction-level SH7604. All state belongs to clk. tick is a nominal
// processor-rate enable for timekeeping and the serial baud generator.
module fes_sh7604 #(parameter bit SECONDARY = 0) (
    input  wire clk, reset, manual_reset, tick,
    output wire valid, wr, fetch, locked,
    output wire [31:0] addr, wdata,
    output wire [3:0] lanes,
    input  wire ready,
    input  wire [31:0] rdata,
    output wire external_accept,
    input  wire [3:0] external_level,
    input  wire [6:0] external_vector,
    input  wire nmi_pin,
    input  wire [1:0] dreq,
    input  wire serial_rx, serial_clock_in, capture_in, external_clock,
    output wire serial_tx, serial_clock_out,
    output wire [31:0] pc,
    output wire [15:0] insn,
    output wire execute, sleeping
);
    wire watchdog_reset, watchdog_manual;
    wire init = reset || watchdog_reset;
    wire cpu_valid, cpu_wr, cpu_fetch, cpu_locked, cpu_ready, tas_read;
    wire [31:0] cpu_addr, cpu_wdata, cpu_rdata;
    wire [3:0] cpu_lanes;
    wire [3:0] irq_level;
    wire [6:0] irq_vector;
    wire irq_accept, nmi, breakpoint, dma_fault;
    reg external_taken;
    always @(posedge clk) external_taken <= !init && !nmi && !dma_error && external_level!=0 && irq_level==external_level;
    assign external_accept = irq_accept && external_taken;
    reg dma_error;
    reg [7:0] standby, ccr;
    wire stopped = standby[7] && sleeping;
    wire timebase = tick && !stopped;

    fes_sh2 cpu (
        .clk, .reset(init), .manual_reset(manual_reset || (watchdog_reset && watchdog_manual)),
        .stop_multiply(standby[3]),
        .valid(cpu_valid), .wr(cpu_wr), .fetch(cpu_fetch), .locked(cpu_locked), .tas_read,
        .addr(cpu_addr), .wdata(cpu_wdata), .lanes(cpu_lanes),
        .ready(cpu_ready), .rdata(cpu_rdata),
        .irq_level, .irq_vector({1'b0, irq_vector}), .nmi, .dma_error, .breakpoint,
        .irq_accept, .sleeping, .pc, .insn, .execute
    );

    wire cache_valid, cache_wr, cache_ready, purge;
    wire [31:0] cache_addr, cache_wdata, response;
    wire [3:0] cache_lanes;
    fes_sh2_cache cache (
        .clk, .reset(init), .purge, .tag_way(ccr[7:6]), .two_way(ccr[3]),
        .no_data_fill(ccr[2]), .no_code_fill(ccr[1]), .enable(ccr[0]),
        .valid(cpu_valid), .wr(cpu_wr), .fetch(cpu_fetch), .tas_read,
        .addr(cpu_addr), .wdata(cpu_wdata), .lanes(cpu_lanes),
        .ready(cpu_ready), .rdata(cpu_rdata),
        .bus_valid(cache_valid), .bus_wr(cache_wr), .bus_addr(cache_addr),
        .bus_lanes(cache_lanes), .bus_wdata(cache_wdata),
        .bus_ready(cache_ready), .bus_rdata(response)
    );

    wire dma_valid, dma_wr;
    wire [31:0] dma_addr, dma_data, dma_regs;
    wire [3:0] dma_mask;
    wire [1:0] dma_irq;
    wire [6:0] dma_vector0, dma_vector1, div_vector;
    wire [2:0] frt_irq;
    wire [3:0] sci_irq;
    wire rx_full, tx_empty, div_irq, watchdog_irq, refresh_irq;
    wire [31:0] timer_regs, int_regs, sci_regs, div_regs, break_regs;
    wire div_busy;
    reg [31:0] local_data;

    // DMA only starts when no CPU request is in flight on the shared bus.
    // Once started, both halves of a copy use that bus. Cache hits remain
    // independent. A locked CPU read and write cannot be separated by DMA.
    assign addr = dma_valid ? dma_addr : cache_addr;
    assign lanes = dma_valid ? dma_mask : cache_lanes;
    assign wdata = dma_valid ? dma_data : cache_wdata;
    assign wr = dma_valid ? dma_wr : cache_wr;
    assign fetch = !dma_valid && cpu_fetch;
    assign locked = !dma_valid && cpu_locked;
    wire on_chip = &addr[31:9];
    wire [6:0] index = addr[8:2];
    wire div_sel = index[6:3] == 4'h8;
    wire sci_sel = index[6:1] == 0;
    wire break_sel = index[6:4] == 3'h5;
    wire dma_sel = index[6:4] == 3'h6 || index == 7'h1c;
    wire int_sel = index[6:2] == 5'h06 || index[6:1] == 6'h1c;
    wire bus_ready = on_chip ? !(div_sel && div_busy) : ready;
    wire reg_access = !init && (dma_valid || cache_valid) && on_chip && bus_ready;
    wire reg_write = reg_access && wr;
    assign cache_ready = !dma_valid && bus_ready;
    assign valid = !init && (dma_valid || cache_valid) && !on_chip;
    assign response = on_chip ? local_data : rdata;
    assign purge = reg_write && index == 7'h24 && lanes[1] && wdata[12];
    always @* begin
        if (sci_sel) local_data = sci_regs;
        else if (div_sel) local_data = div_regs;
        else if (dma_sel) local_data = dma_regs;
        else if (break_sel) local_data = break_regs;
        else if (int_sel) local_data = int_regs;
        else if (index == 7'h24) local_data = {8'b0, standby, ccr, 8'b0};
        else local_data = timer_regs;
    end
    always @(posedge clk) begin
        if (init) begin
            ccr <= 0;
            standby <= 0;
            dma_error <= 0;
        end else begin
            if (reg_write && index == 7'h24) begin
                if (lanes[2]) standby <= wdata[23:16] & 8'hdf;
                if (lanes[1]) ccr <= wdata[15:8] & 8'hcf;
            end
            if (dma_fault) dma_error <= 1;
            else if (irq_accept) dma_error <= 0;
        end
    end

    fes_sh2_dma dma (
        .clk, .reset(init), .admit(!cpu_locked && (!cache_valid || cache_ready)),
        .standby(standby[4] || stopped), .nmi, .dreq, .rx_full, .tx_empty,
        .irq(dma_irq), .vector0(dma_vector0), .vector1(dma_vector1), .error(dma_fault),
        .access(reg_access && dma_sel && !dma_valid), .write(wr), .index,
        .lanes(lanes[2:1]), .wdata, .rdata(dma_regs),
        .valid(dma_valid), .wr(dma_wr), .addr(dma_addr), .data(dma_data),
        .mask(dma_mask), .ready(bus_ready), .result(response)
    );
    fes_sh2_div divider (
        .clk, .reset(init), .tick(timebase && !standby[2]),
        .write(reg_write && div_sel && lanes[0]), .index(index[2:0]),
        .wdata, .rdata(div_regs), .busy(div_busy), .irq(div_irq), .irq_vector(div_vector)
    );
    fes_sh2_sci serial_port (
        .clk, .reset(init), .tick(timebase), .stop(standby[0]),
        .access(reg_access && sci_sel), .write(wr), .dma(dma_valid), .upper(index[0]),
        .lanes, .wdata, .rdata(sci_regs), .rx(serial_rx), .tx(serial_tx),
        .sck_in(serial_clock_in), .sck_out(serial_clock_out),
        .rx_full, .tx_empty, .irq(sci_irq)
    );
    fes_sh2_timers #(.SECONDARY(SECONDARY)) timers (
        .clk, .reset(init), .tick(timebase), .stop_frt(standby[1]),
        .capture_in, .external_clock, .access(reg_access), .write(wr),
        .index, .lanes, .wdata, .rdata(timer_regs), .frt_irq, .wdt_irq(watchdog_irq),
        .refresh_irq, .watchdog_reset, .manual_reset(watchdog_manual)
    );
    fes_sh2_intc intc (
        .clk, .reset(init), .write(reg_write && int_sel), .index, .lanes, .wdata,
        .rdata(int_regs), .nmi_pin, .nmi_ack(irq_accept && !dma_error),
        .external_level, .external_vector, .div_irq, .watchdog_irq, .refresh_irq,
        .dma_irq, .frt_irq, .sci_irq, .div_vector, .dma_vector0, .dma_vector1,
        .nmi, .level(irq_level), .irq_vector
    );
    wire dma_done = dma_valid && bus_ready;
    fes_sh2_break user_break (
        .clk, .reset(init), .accepted(irq_accept && !dma_error && !nmi), .execute,
        .reg_write(reg_write && break_sel), .index(index[3:0]), .lanes,
        .wdata, .rdata(break_regs),
        .transfer(dma_done || (cpu_valid && cpu_ready)), .dma(dma_done),
        .fetch(!dma_done && cpu_fetch), .wr(dma_done ? dma_wr : cpu_wr),
        .addr(dma_done ? dma_addr : cpu_addr), .mask(dma_done ? dma_mask : cpu_lanes),
        .data(dma_done ? (dma_wr ? dma_data : response) :
                         (cpu_wr ? cpu_wdata : cpu_rdata)), .request(breakpoint)
    );
endmodule
