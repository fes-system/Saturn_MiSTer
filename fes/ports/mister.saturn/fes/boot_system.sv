// SPDX-License-Identifier: GPL-3.0-or-later
// All external responders fit the first 128 MiB of P0/P1. The SH-2 also
// probes an unused internal register in the last 128 MiB. Classify the
// request before the bus latch so each device does not need a separate
// high-address comparator. Other regions stay outside both windows.
module fes_saturn_boot_window (
    input wire [31:0] logical,
    output wire [31:0] physical
);
    wire outside = |{logical[31:30],logical[28:27]};
    wire internal_area = &logical[31:27];
    assign physical = {outside,internal_area,logical[29],{2{internal_area}},logical[26:0]};
endmodule

// Primary CPU and memory slice for FES Saturn development. A peripheral
// transaction stalls until its owner replies. There is no default read value.
module fes_saturn_boot_system (
    input wire clk, reset, cpu_reset, tick,
    input wire download, upload_write,
    input wire [26:0] upload_address,
    input wire [15:0] upload_data,
    output wire upload_wait, loaded, invalid_image,
    output wire ram_read, ram_write,
    output wire [28:0] ram_address,
    output wire [63:0] ram_wdata,
    output wire [7:0] ram_mask,
    input wire ram_wait, ram_return,
    input wire [63:0] ram_rdata,
    output wire bus_valid, io_valid,
    output reg wr, fetch, locked,
    output reg [31:0] addr, wdata,
    output wire [31:0] logical_addr,
    output reg [3:0] lanes,
    input wire copy_request, copy_store, copy_block,
    input wire [26:0] copy_address,
    input wire [3:0] copy_lanes,
    input wire [31:0] copy_payload,
    output reg copy_reply,
    output wire [31:0] copy_result,
    input wire smpc_tick, rtc_valid, dot_select,
    input wire [12:0] pad1, pad2,
    output wire audio_reset, cd_reset,
    input wire [3:0] region,
    input wire [55:0] rtc_bcd,
    output wire reset_disabled, status_irq,
    input wire cd_tick, cd_complete,
    input wire [63:0] cd_result, cd_report,
    input wire [15:0] cd_events,
    output wire [63:0] cd_parameters,
    output wire cd_request, cd_irq,
    input wire io_ready,
    input wire [31:0] io_rdata,
    output wire external_accept,
    input wire [3:0] irq_level,
    input wire [6:0] irq_vector,
    input wire nmi_pin,
    output wire [31:0] pc,
    output wire [15:0] insn,
    output wire execute
);
    wire mapped, memory_ready;
    wire [31:0] memory_data;
    wire stopped = reset || cpu_reset || download || !loaded;
    wire smpc;
    wire [31:0] control_data;
    wire cd;
    wire [31:0] cd_data;
    // Latch the single outstanding external transfer. Neither the cache
    // way selection nor the DMA mux should drive every peripheral's write
    // enable. Sample the reply once before acknowledging the SH-2. A
    // stalled device keeps the original address, data and lanes.
    wire request, store, instruction, hold_bus;
    wire [31:0] location, payload;
    wire [31:0] physical;
    reg [4:0] logical_area;
    fes_saturn_boot_window window (.logical(location), .physical);
    assign logical_addr = {logical_area,addr[26:0]};
    wire [3:0] enables;
    reg pending, reply;
    reg [31:0] result;
    // The SCU shares this latch and the memory mapper with the SH-2.
    // Level transfers keep the shared bus across their read/write pairs.
    // This also stops a following channel setup from overtaking the copy.
    // The status/stop registers stay accessible between beats. DSP D0
    // traffic alternates with the SH-2. Never break a locked CPU cycle.
    reg copy_owner;
    wire control_access = location[28:8]==21'h05fe00 && location[7:5]>=3;
    wire reserve = copy_block && !control_access;
    wire take_copy = copy_request && (!request || (!hold_bus && (reserve || !copy_owner)));
    assign copy_result = result;
    wire active = pending && !stopped;
    // Peripherals decode disjoint address ranges in parallel. In particular
    // SMPC command data and CD busy state must not drive the write enables
    // of unrelated register banks. Only the return path needs ownership.
    assign bus_valid = active;
    assign io_valid = active && !mapped && !smpc && !cd;
    wire ready = mapped ? memory_ready : smpc || cd || (io_valid && io_ready);
    wire [31:0] rdata = mapped ? memory_data : smpc ? control_data : cd ? cd_data : io_rdata;
    always @(posedge clk) begin
        if (stopped) begin
            pending <= 0;
            reply <= 0;
            copy_owner <= 0;
            copy_reply <= 0;
            wr <= 0;
            fetch <= 0;
            locked <= 0;
        end else begin
            reply <= active && ready && !copy_owner;
            copy_reply <= active && ready && copy_owner;
            if (active && ready) begin
                result <= rdata;
                pending <= 0;
                wr <= 0;
                fetch <= 0;
                locked <= 0;
            end else if (!pending && !reply && !copy_reply && (request || copy_request)) begin
                pending <= 1;
                copy_owner <= take_copy;
                {wr,fetch,locked} <= take_copy ? {copy_store,2'b0} : {store,instruction,hold_bus};
                logical_area <= take_copy ? 5'd0 : location[31:27];
                {addr,wdata,lanes} <= take_copy ? {5'd0,copy_address,copy_payload,copy_lanes} :
                                                    {physical,payload,enables};
            end
        end
    end

    fes_saturn_boot_cd drive (
        .clk, .reset(stopped), .tick(cd_tick), .valid(active), .wr,
        .addr, .wdata, .lanes, .selected(cd), .rdata(cd_data), .irq(cd_irq),
        .request(cd_request), .parameters(cd_parameters), .complete(cd_complete),
        .result(cd_result), .report(cd_report), .events(cd_events)
    );
    fes_saturn_boot_smpc controls (
        .clk, .reset(stopped), .cold_reset(reset || download || !loaded),
        .tick(smpc_tick), .valid(active), .wr,
        .addr, .wdata, .lanes, .region, .rtc_bcd, .rtc_valid, .dot_select,
        .pad1, .pad2,
        .audio_reset, .cd_reset, .reset_disabled, .status_irq,
        .selected(smpc), .rdata(control_data)
    );
    fes_sh7604 primary_cpu (
        .clk, .reset(stopped), .manual_reset(1'b0), .tick,
        .valid(request), .wr(store), .addr(location), .lanes(enables), .wdata(payload),
        .fetch(instruction), .locked(hold_bus), .ready(reply), .rdata(result),
        .external_accept, .external_level(irq_level), .external_vector(irq_vector), .nmi_pin,
        .dreq(2'd0), .serial_rx(1'b1), .serial_clock_in(1'b1),
        .capture_in(1'b0), .external_clock(1'b0),
        .pc, .insn, .execute
    );
    fes_saturn_boot_memory memory (
        .clk, .reset, .download, .upload_write, .upload_address, .upload_data,
        .upload_wait, .loaded, .invalid_image,
        .valid(active), .wr, .addr, .lanes, .wdata,
        .selected(mapped), .ready(memory_ready), .rdata(memory_data),
        .ram_read, .ram_write, .ram_address, .ram_wdata, .ram_mask,
        .ram_wait, .ram_return, .ram_rdata
    );
endmodule
