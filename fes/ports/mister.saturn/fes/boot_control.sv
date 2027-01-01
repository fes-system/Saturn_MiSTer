// SPDX-License-Identifier: GPL-3.0-or-later
// SCU user's manual ST-097-R5, ch. 3. Bus setup, DMA, DSP host ports
// and disabled timer channels. IMS/IST belong to boot_irq.
module fes_saturn_boot_control (
    input wire clk, reset, valid, wr,
    input wire [31:0] addr, wdata,
    input wire [3:0] lanes,
    output wire selected, ready,
    output wire [31:0] rdata,
    output wire [2:0] dma_done,
    output wire dsp_end, dma_fault, copy_request, copy_store, copy_block,
    output wire [26:0] copy_address,
    output wire [3:0] copy_lanes,
    output wire [31:0] copy_payload,
    input wire copy_reply,
    input wire [31:0] copy_result
);
    wire [7:0] offset = addr[7:0];
    wire scu = addr[31:30]==0 && addr[28:8]==21'h05fe00 && addr[1:0]==0 && lanes==15;
    wire dma, dsp, host_req, host_store, host_fault, dsp_req, dsp_store, dsp_fault, dsp_active;
    wire [31:0] dma_data, dsp_data, host_payload, dsp_payload;
    wire [26:0] host_location, dsp_location;
    wire [3:0] host_lanes, dsp_lanes;
    // Keep each beat until its return. A running level transfer owns the
    // bus ahead of a newly requested DSP transfer, including its writes.
    // Interleaving the two beat by beat lets a reader overtake its source.
    reg granted, owner;
    wire use_dsp = granted ? owner : dsp_req && !host_req;
    assign copy_block = host_req;
    wire dsp_wait = dsp_active && host_req && !use_dsp;
    assign copy_request = use_dsp ? dsp_req : host_req;
    assign copy_store = use_dsp ? dsp_store : host_store;
    assign copy_address = use_dsp ? dsp_location : host_location;
    assign copy_lanes = use_dsp ? dsp_lanes : host_lanes;
    assign copy_payload = use_dsp ? dsp_payload : host_payload;
    assign dma_fault = host_fault || dsp_fault;
    always @(posedge clk) begin
        if (reset) begin
            granted <= 0;
            owner <= 0;
        end else begin
            granted <= copy_request && !copy_reply;
            if (copy_request) owner <= use_dsp;
        end
    end
    fes_saturn_boot_dma transfers (
        .clk, .reset, .valid(valid && scu), .wr, .offset, .wdata, .dsp_active,
        .dsp_wait, .dsp_b(use_dsp && dsp_location[26:24]==5),
        .selected(dma), .rdata(dma_data), .done(dma_done), .fault(host_fault),
        .request(host_req), .store(host_store), .location(host_location),
        .lanes(host_lanes), .payload(host_payload), .reply(copy_reply && !use_dsp), .result(copy_result)
    );
    fes_saturn_boot_dsp processor (
        .clk, .reset, .valid(valid && scu && offset[7:4]==8), .wr, .port(offset[3:2]),
        .commit(ready), .wdata, .selected(dsp), .rdata(dsp_data), .end_irq(dsp_end),
        .busy(dsp_active), .fault(dsp_fault), .request(dsp_req), .store(dsp_store),
        .location(dsp_location), .lanes(dsp_lanes), .payload(dsp_payload),
        .reply(copy_reply && use_dsp), .result(copy_result)
    );
    wire timer_setup = offset==8'h90 || offset==8'h94 || offset==8'h98;
    wire bus_setup = offset==8'hb0 || offset==8'hb4 || offset==8'hb8 || offset==8'hc4;
    wire config_word = timer_setup || bus_setup;
    wire active_write = offset==8'h98 && wdata[0];
    wire config_access = scu && config_word && !(wr && active_write);
    // A-bus interrupt acknowledge has no latched read value.
    wire command = scu && wr && offset==8'ha8;
    // The cartridge bus spans CS0 (data, ST-TECH-46) and CS1, including
    // the ID byte at 04ffffff. Model an absent card as undriven high
    // byte lanes. Bit 29 selects the uncached alias of the same slot.
    wire cart_cs = addr[28:25]==4'h1 || addr[28:24]==5'h04;
    wire byte_read = lanes==(4'b1000 >> addr[1:0]);
    wire half_read = !addr[0] && lanes==(addr[1] ? 4'b0011 : 4'b1100);
    wire long_read = addr[1:0]==0 && lanes==15;
    wire cart_read = !wr && addr[31:30]==0 && cart_cs && (byte_read || half_read || long_read);
    wire [31:0] floating_data = {{8{lanes[3]}},{8{lanes[2]}},{8{lanes[1]}},{8{lanes[0]}}};
    // The SH-2 reset code writes a halfword to the unconnected external bus.
    wire unused_write = wr && addr==32'hffff8888 && lanes==4'b1100;
    assign selected = valid && !reset && (dma || config_access || command || cart_read || unused_write || dsp);

    (* ramstyle = "MLAB" *) reg [31:0] configuration [0:63];
    reg [31:0] data;
    reg pending;
    assign ready = selected && (wr || cart_read || pending);
    reg [63:0] written;
    wire [5:0] index = offset[7:2];
    always @(posedge clk) begin
        pending <= selected && !wr && (dma || config_access || dsp) && !pending;
        data <= configuration[index];
        if (reset) written <= 0;
        else if (selected && wr && config_access) begin
            configuration[index] <= wdata;
            written[index] <= 1;
        end
    end
    assign rdata = cart_read ? floating_data : dma ? dma_data :
                   dsp ? dsp_data :
                   written[index] ? data : 32'd0;
endmodule
