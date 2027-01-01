// SPDX-License-Identifier: GPL-3.0-or-later
// Use a real no-media endpoint. Pause on its first unimplemented command.
module fes_saturn_console (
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
    output wire io_valid, wr, fetch, locked,
    output wire [31:0] addr, wdata,
    output wire [3:0] lanes,
    input wire smpc_tick, rtc_valid, dot_select,
    input wire [12:0] pad1, pad2,
    output wire audio_reset, cd_reset,
    input wire [3:0] region,
    input wire [55:0] rtc_bcd,
    output wire reset_disabled, status_irq,
    input wire cd_tick,
    output wire cd_complete, cd_request,
    output wire [63:0] cd_parameters,
    input wire nmi_pin,
    output wire [31:0] pc,
    output wire [15:0] insn,
    output wire execute, sound,
    output wire signed [15:0] pcm_left, pcm_right,
    output wire audio_overrun,
    output wire [23:0] rgb,
    output wire hsync, vsync, de, ce_pix, missed
);
    wire [63:0] cd_result, cd_report;
    wire [15:0] cd_events;
    wire cd_irq;
    wire access, external_io, vdp1, vdp2;
    wire [31:0] device_addr;
    wire [3:0] irq_level;
    wire [6:0] irq_vector;
    wire external_accept, scu;
    wire [31:0] scu_data;
    wire [31:0] sound_data;
    wire sound_ready, auxiliary_ready;
    wire audio_request, audio_write, audio_done, audio_halt, audio_sample;
    wire [23:1] audio_address;
    wire [1:0] audio_lanes;
    wire [15:0] audio_wdata, audio_ram_data, audio_register_data;
    wire [2:0] audio_level;
    wire audio_ram, audio_ram_write;
    wire [18:1] audio_ram_address;
    wire audio_register = audio_address[23:12]==12'h100;
    wire audio_mapped, register_done, ram_done, sound_irq;
    wire [15:0] sound_control;
    wire [4:0] monitor;
    wire [3:0] position;
    wire [31:0] keys;
    wire [191:0] slot_data;
    wire [4:0] slot_address;
    wire slot_read, slot_valid;
    wire fm_step, fm_busy;
    wire [15:0] fm_sample, modulation;
    wire signed [10:0] displacement;
    wire sample_fetch, sample_ready;
    wire [18:0] sample_address;
    wire [15:0] sample_value;
    wire signed [15:0] next_left, next_right;
    wire mix_start, mix_busy, mix_overlap, mix_late;
    wire send, effect_active, effect_fault, effect_request, effect_store, effect_ready;
    wire [3:0] send_number;
    wire [19:0] contribution;
    wire signed [21:0] effect_left, effect_right;
    wire [17:0] effect_address;
    wire [15:0] effect_data, effect_reply;
    wire audio_unknown = audio_request && !audio_ram && !(audio_register && audio_mapped);
    assign audio_done = ram_done || register_done;
    fes_saturn_boot_audio audio (
        .clk, .reset, .stopped(audio_reset || cpu_reset || !loaded), .level(audio_level),
        .sample(audio_sample), .request(audio_request), .wr(audio_write), .addr(audio_address),
        .ram_request(audio_ram), .ram_write(audio_ram_write), .ram_address(audio_ram_address),
        .lanes(audio_lanes), .wdata(audio_wdata), .done(audio_done), .halted(audio_halt),
        .rdata(audio_ram ? audio_ram_data : audio_register_data)
    );
    fes_saturn_boot_sound scsp (
        .clk, .reset(reset || cpu_reset || !loaded), .valid(access), .wr, .addr(device_addr),
        .wdata, .lanes, .selected(sound), .ready(sound_ready), .rdata(sound_data),
        .control(sound_control), .ring(),
        .mix_start, .send, .send_number, .contribution, .effect_active, .effect_fault,
        .effect_request, .effect_store, .effect_address, .effect_data, .effect_ready, .effect_reply,
        .effect_left, .effect_right,
        .request(audio_request && audio_register), .store(audio_write), .sample(audio_sample),
        // An empty drive supplies no digital audio samples.
        .ext_left(16'd0), .ext_right(16'd0),
        .monitor, .position, .keys, .slot_read, .slot_address, .slot_valid, .slot_data,
        .fm_step, .fm_sample, .modulation, .fm_busy, .displacement,
        .offset(audio_address[11:1]), .value(audio_wdata), .mask(audio_lanes),
        .done(register_done), .decoded(audio_mapped), .result(audio_register_data), .level(audio_level),
        .main_irq(sound_irq)
    );
    fes_saturn_boot_voice voices (
        .clk, .reset(reset || cpu_reset || !loaded), .sample(mix_start),
        .master(sound_control[3:0]), .keys, .monitor, .position,
        .send, .send_number, .contribution, .effect_active, .effect_left, .effect_right,
        .slot_read, .slot_address, .slot_valid, .slot_data,
        .fm_step, .fm_sample, .modulation, .fm_busy, .displacement,
        .fetch(sample_fetch), .byte_address(sample_address), .ready(sample_ready), .value(sample_value),
        .left(next_left), .right(next_right), .active(mix_busy), .overrun(mix_overlap)
    );
    fes_saturn_boot_audio_queue output_queue (
        .clk, .reset(reset || cpu_reset || !loaded), .tick(audio_sample),
        .busy(mix_busy), .start(mix_start), .mixed_left(next_left), .mixed_right(next_right),
        .left(pcm_left), .right(pcm_right), .late(mix_late)
    );
    assign audio_overrun = mix_late || mix_overlap || effect_fault;
    wire [31:0] back_data;
    wire [31:0] video_data;
    wire auxiliary;
    wire [31:0] auxiliary_data;
    wire [2:0] dma_done;
    wire dsp_end, dma_fault, copy_request, copy_store, copy_reply, copy_block;
    wire [26:0] copy_address;
    wire [3:0] copy_lanes;
    wire [31:0] copy_payload, copy_result;
    fes_saturn_boot_control control (
        .clk, .reset(reset || cpu_reset || !loaded), .valid(access), .wr, .addr(device_addr),
        .dma_done, .dsp_end, .dma_fault, .copy_request, .copy_store, .copy_block, .copy_address, .copy_lanes,
        .copy_payload, .copy_reply, .copy_result,
        .lanes, .wdata, .selected(auxiliary), .ready(auxiliary_ready), .rdata(auxiliary_data)
    );
    // An unimplemented peripheral leaves the bus outstanding. This output
    // also lets the simulation fail at the first missing transaction.
    assign io_valid = dma_fault || (external_io && !vdp1 && !vdp2 && !sound && !scu && !auxiliary);
    wire cpu_read, cpu_write, cpu_wait, cpu_return;
    wire [28:0] cpu_address;
    wire [28:0] bus_address;
    wire bus_read, bus_write, bus_wait, bus_return;
    wire arb_read, arb_write, arb_wait, arb_return;
    wire [28:0] arb_address, pcm_address;
    wire [63:0] arb_data;
    wire [7:0] arb_mask;
    wire pcm_request, pcm_wait, pcm_return;
    wire main_read, main_write, main_wait, main_return;
    wire [28:0] main_address;
    wire [63:0] main_data;
    wire [7:0] main_mask;
    fes_saturn_sound_port mixer (
        .clk, .reset, .main_read, .main_write, .main_wait, .main_return,
        .main_address, .main_data, .main_mask,
        .request(audio_ram), .wr(audio_ram_write), .addr(audio_ram_address),
        .wdata(audio_wdata), .lanes(audio_lanes), .done(ram_done), .rdata(audio_ram_data),
        .read_word(arb_read), .write_word(arb_write), .wait_word(arb_wait), .response(arb_return),
        .address(arb_address), .data(arb_data), .mask(arb_mask), .result(ram_rdata)
    );
    fes_saturn_boot_sample_cache samples (
        .clk, .reset, .flush(cpu_reset || !loaded), .fetch(sample_fetch),
        .byte_address(sample_address), .ready(sample_ready), .value(sample_value),
        .write(bus_write && !bus_wait), .write_address(bus_address),
        .request(pcm_request), .address(pcm_address), .stalled(pcm_wait), .returned(pcm_return),
        .data(ram_rdata)
    );
    fes_saturn_boot_system board (
        .ram_read(main_read), .ram_write(main_write), .ram_wait(main_wait),
        .ram_return(main_return), .ram_address(main_address), .ram_mask(main_mask), .ram_wdata(main_data),
        .bus_valid(access), .io_valid(external_io), .logical_addr(addr), .addr(device_addr),
        .io_ready(vdp1 || vdp2 || sound_ready || scu || auxiliary_ready),
        .io_rdata(vdp1 ? video_data : vdp2 ? back_data : sound ? sound_data : scu ? scu_data : auxiliary_data), .*
    );
    wire hblank, vblank, pixel, supported;
    wire [15:0] pointer, erase_data, erase_start, erase_end, frame_control;
    wire start_draw, abort_draw, draw_done, draw_fault;
    reg last_blank, manual_change;
    wire swap = last_blank && !vblank && (!frame_control[1] || manual_change);
    always @(posedge clk) begin
        if (reset || cpu_reset || !loaded) begin
            last_blank <= 0;
            manual_change <= 0;
        end else begin
            last_blank <= vblank;
            if (vdp1 && wr && addr[4:1]==1) manual_change <= wdata[1:0]==3;
            else if (swap) manual_change <= 0;
        end
    end
    fes_saturn_boot_vdp1 video (
        .clk, .reset(reset || cpu_reset || !loaded), .valid(access), .wr, .addr(device_addr),
        .lanes, .wdata, .selected(vdp1), .rdata(video_data),
        .change_buffer(swap), .end_of_list(draw_done), .current_pointer(pointer),
        .start_draw, .abort_draw, .video_mode(), .frame_control,
        .erase_data, .erase_start, .erase_end
    );
    wire [15:0] tv_mode;
    fes_saturn_boot_irq interrupts (
        .clk, .reset(reset || cpu_reset || !loaded), .hblank, .vblank,
        .status_irq, .sound_irq, .dma_done, .dsp_end, .draw_done, .accepted(external_accept),
        .valid(access), .wr, .addr(device_addr), .wdata, .lanes,
        .selected(scu), .rdata(scu_data), .level(irq_level), .vector(irq_vector)
    );
    wire [8:0] x,y;
    wire [15:0] chctlb, pncn2, mpabn2, mpcdn2, plsz, prinb, spctl, craofb;
    wire [23:0] sprite_priority;
    wire rotation_enabled, rotation_opaque, rotation_missed;
    wire [4:0] rotation_plane;
    wire [17:0] rpta;
    wire [2:0] rotation_rank, rotation_bank;
    wire [7:0] rotation_dot;
    wire rotation_req, rotation_wait, rotation_return;
    wire [28:0] rotation_address;
    wire [15:0] ram_control;
    wire [9:0] scroll_x2, scroll_y2, scroll_x3, scroll_y3;
    wire [15:0] pncn3, mpabn3, mpcdn3;
    wire [6:0] clofen, clofsl;
    wire [26:0] offset_a, offset_b;
    wire [7:0] cell_dot;
    wire [2:0] cell_bank;
    wire cell_opaque, cell_req, cell_wait, cell_return, cell_missed;
    wire [28:0] cell_address;
    wire shared_read, shared_write, shared_wait, shared_return;
    wire [28:0] shared_address;
    wire [15:0] sprite;
    wire [15:0] bgon, chctla, bmpna, mpofn, prina, craofa;
    wire [8:0] scroll_x0, scroll_x1;
    wire [7:0] scroll_y0, scroll_y1;
    wire [23:0] background;
    wire scan_read, scan_write, scan_wait, scan_return, back_missed, bitmap_missed;
    wire [28:0] scan_address;
    wire bitmap_req, bitmap_wait, bitmap_return;
    wire [28:0] bitmap_address;
    wire cpu_store = cpu_write && !cpu_wait;
    wire [7:0] lower_dot;
    wire [2:0] lower_bank;
    wire lower_opaque, lower_missed, lower_req, lower_wait, lower_return;
    wire middle_read, middle_write, middle_wait, middle_return;
    wire [28:0] lower_address, middle_address;
    // Priority zero hides a screen, even for an opaque dot. Suppress
    // speculative reads while the BIOS is still filling its pattern tables.
    wire [15:0] cell_layers = {bgon[15:4],bgon[3] && |prinb[10:8],bgon[2] && |prinb[2:0],bgon[1:0]};
    assign missed = back_missed || bitmap_missed || cell_missed || lower_missed || rotation_missed;
    fes_saturn_boot_cells tiles (
        .clk, .reset, .stopped(cpu_reset || !loaded), .x, .y, .ce_pix, .pixel,
        .mode(tv_mode), .bgon(cell_layers), .chctlb, .pncn(pncn2), .mpofn, .mpabn(mpabn2), .mpcdn(mpcdn2), .plsz,
        .scroll_x(scroll_x2), .scroll_y(scroll_y2), .dot(cell_dot), .palette(cell_bank), .opaque(cell_opaque),
        .missed(cell_missed), .req(cell_req), .address(cell_address),
        .wait_req(cell_wait), .returned(cell_return), .data(ram_rdata)
    );
    fes_saturn_boot_cells #(.NBG3(1)) lower_tiles (
        .clk, .reset, .stopped(cpu_reset || !loaded), .x, .y, .ce_pix, .pixel,
        .mode(tv_mode), .bgon(cell_layers), .chctlb, .pncn(pncn3), .mpofn, .mpabn(mpabn3), .mpcdn(mpcdn3), .plsz,
        .scroll_x(scroll_x3), .scroll_y(scroll_y3), .dot(lower_dot), .palette(lower_bank), .opaque(lower_opaque),
        .missed(lower_missed), .req(lower_req), .address(lower_address),
        .wait_req(lower_wait), .returned(lower_return), .data(ram_rdata)
    );
    fes_saturn_boot_video_port #(.SCANOUT(1)) cell_port (
        .clk, .reset, .upstream_read(cpu_read), .upstream_write(cpu_write),
        .upstream_address(cpu_address), .upstream_wait(cpu_wait), .upstream_return(cpu_return),
        .request(cell_req), .address(cell_address), .stalled(cell_wait), .returned(cell_return),
        .read_word(middle_read), .write_word(middle_write), .location(middle_address),
        .wait_word(middle_wait), .response(middle_return)
    );
    fes_saturn_boot_video_port #(.SCANOUT(1)) lower_port (
        .clk, .reset, .upstream_read(middle_read), .upstream_write(middle_write),
        .upstream_address(middle_address), .upstream_wait(middle_wait), .upstream_return(middle_return),
        .request(lower_req), .address(lower_address), .stalled(lower_wait), .returned(lower_return),
        .read_word(scan_read), .write_word(scan_write), .location(scan_address),
        .wait_word(scan_wait), .response(scan_return)
    );
    // Both cell planes can begin three lines ahead. The bitmap banks
    // have only one line, so finish them before the longer tile walks.
    // Admit PCM between individual words, even with all planes active.
    fes_saturn_boot_fetch clients (
        .clk, .reset, .arb_read(scan_read), .arb_write(scan_write),
        .arb_address(scan_address), .arb_wait(scan_wait), .arb_return(scan_return),
        .raster_req(bitmap_req), .raster_address(bitmap_address),
        .raster_wait(bitmap_wait), .raster_return(bitmap_return),
        .pcm_request, .pcm_address, .pcm_wait, .pcm_return,
        .bus_read(shared_read), .bus_write(shared_write), .bus_address(shared_address),
        .bus_wait(shared_wait), .bus_return(shared_return)
    );
    fes_saturn_boot_rotation rotation (
        .clk, .reset, .loaded, .stopped(cpu_reset || !loaded), .x, .y, .ce_pix,
        .enabled(rotation_enabled), .solid(bgon[12]), .plane(rotation_plane), .rpta,
        .cpu_write, .cpu_wait, .cpu_address, .cpu_wdata(arb_data), .cpu_mask(arb_mask),
        .dot(rotation_dot), .palette(rotation_bank), .opaque(rotation_opaque), .missed(rotation_missed),
        .request(rotation_req), .address(rotation_address), .stalled(rotation_wait),
        .returned(rotation_return), .data(ram_rdata)
    );
    // The rotation map refills during blanking. Visible line requests
    // can still take priority over a new map word.
    fes_saturn_boot_video_port #(.SCANOUT(1)) rotation_port (
        .clk, .reset, .upstream_read(arb_read), .upstream_write(arb_write),
        .upstream_address(arb_address), .upstream_wait(arb_wait), .upstream_return(arb_return),
        .request(rotation_req), .address(rotation_address),
        .stalled(rotation_wait), .returned(rotation_return),
        .read_word(cpu_read), .write_word(cpu_write), .location(cpu_address),
        .wait_word(cpu_wait), .response(cpu_return)
    );
    // Let an effect tap alternate with individual line reads. Deferring
    // every tap to the end of both tile layers can span several audio
    // deadlines. Only the CPU path above can update video registers.
    fes_saturn_boot_fx_port delay_port (
        .clk, .reset, .flush(cpu_reset || !loaded),
        .main_read(shared_read), .main_write(shared_write), .main_address(shared_address),
        .main_data(arb_data), .main_mask(arb_mask), .main_wait(shared_wait), .main_return(shared_return),
        .request(effect_request), .store(effect_store), .location(effect_address), .payload(effect_data),
        .ready(effect_ready), .returned(effect_reply), .read_word(bus_read), .write_word(bus_write),
        .address(bus_address), .data(ram_wdata), .mask(ram_mask),
        .wait_word(bus_wait), .response(bus_return), .result(ram_rdata)
    );
    wire draw_req, draw_wait, draw_return;
    wire [28:0] draw_address, dma_address;
    wire dma_read, dma_write, dma_wait, dma_return;
    fes_saturn_boot_draw painter (
        .clk, .reset(reset || cpu_reset || !loaded), .start(start_draw), .abort_draw, .swap,
        .erase_data, .erase_start, .erase_end, .x, .y, .sprite, .pointer,
        .done(draw_done), .fault(draw_fault), .request(draw_req), .address(draw_address),
        .stalled(draw_wait), .returned(draw_return), .data(ram_rdata)
    );
    fes_saturn_boot_video_port draw_port (
        .clk, .reset, .upstream_read(bus_read), .upstream_write(bus_write),
        .upstream_address(bus_address), .upstream_wait(bus_wait), .upstream_return(bus_return),
        .request(draw_req), .address(draw_address), .stalled(draw_wait), .returned(draw_return),
        .read_word(dma_read), .write_word(dma_write), .location(dma_address),
        .wait_word(dma_wait), .response(dma_return)
    );
    fes_saturn_boot_bitmap display (
        .clk, .reset, .stopped(cpu_reset || !loaded), .x, .y, .pixel, .ce_pix,
        .mode(tv_mode), .bgon, .chctla, .bmpna, .mpofn, .prina, .craofa,
        .scroll_x0, .scroll_x1, .scroll_y0, .scroll_y1, .background, .rgb,
        .cell_dot, .cell_bank, .cell_rank(prinb[2:0]), .cell_opaque,
        .lower_dot, .lower_bank, .lower_rank(prinb[10:8]), .lower_opaque,
        .rotation_dot, .rotation_bank, .rotation_rank, .rotation_opaque,
        .clofen, .clofsl, .offset_a, .offset_b,
        .sprite, .sprite_priority, .spctl, .craofb, .cram_mode(ram_control[13:12]),
        .cpu_write(cpu_store), .cpu_address, .cpu_wdata(arb_data), .cpu_mask(arb_mask),
        .mem_read(bitmap_req), .mem_address(bitmap_address),
        .mem_wait(bitmap_wait), .mem_return(bitmap_return),
        .mem_rdata(ram_rdata), .missed(bitmap_missed)
    );
    wire [31:0] bkta;
    fes_saturn_boot_backdrop scan (
        .clk, .reset, .stopped(cpu_reset || !loaded), .bkta, .mode(tv_mode),
        .y, .hblank, .pixel, .supported, .cpu_read(dma_read),
        .cpu_write(dma_write), .cpu_address(dma_address),
        .cpu_wait(dma_wait), .cpu_return(dma_return), .ram_read, .ram_write, .ram_address, .ram_wait,
        .ram_return, .ram_rdata, .rgb(background), .de, .missed(back_missed)
    );
    fes_saturn_boot_raster timing (
        .clk, .reset(reset || cpu_reset || !loaded), .tick, .mode(tv_mode),
        .x, .y, .hsync, .vsync, .hblank, .vblank, .pixel, .supported, .ce_pix
    );
    fes_saturn_boot_vdp2 backdrop (
        .clk, .reset(reset || cpu_reset || !loaded), .valid(access), .wr, .addr(device_addr),
        .lanes, .wdata, .selected(vdp2), .rdata(back_data), .pal(1'b0),
        .odd(1'b1), .hblank, .vblank, .video_index(8'd0),
        .bgon, .chctla, .bmpna, .mpofn, .prina, .craofa,
        .scroll_x0, .scroll_x1, .scroll_y0, .scroll_y1, .chctlb, .pncn2, .mpabn2, .mpcdn2, .plsz, .prinb,
        .sprite_priority, .spctl, .craofb,
        .rotation_enabled, .rotation_plane, .rpta, .rotation_rank,
        .scroll_x2, .scroll_y2, .scroll_x3, .scroll_y3, .pncn3, .mpabn3, .mpcdn3,
        .clofen, .clofsl, .offset_a, .offset_b,
        .video_setting(), .mode(tv_mode), .ram_control, .bkta
    );
    fes_saturn_empty_tray drive (
        .request(cd_request), .parameters(cd_parameters), .complete(cd_complete),
        .result(cd_result), .report(cd_report), .events(cd_events)
    );
endmodule
