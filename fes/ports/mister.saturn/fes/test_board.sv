// SPDX-License-Identifier: GPL-3.0-or-later
// Drive the actual emu, hps_io and DE25 capture. The shell's simulation
// PLL passes through clk; timing and the DDR bridge are hardware checks.
module test_board (
    input wire clk, reset, file_select, user_select, strobe,
    input wire test_lock,
    output wire test_ready,
    output wire [12:0] pad,
    output wire polled_pad, settings_saved, decode_collision,
    output wire time_saved, socket_read, draw_fault, drive_blocked,
    output wire sound_stopped, sound_error, sound_register, sound_mailbox,
    output wire sample_tick, audio_overrun, dma_fault, dsp_complete, dma_word,
    output wire effect_send, effect_output, effect_read, effect_write,
    output wire effect_wait, effect_grant_with_tiles,
    output wire sample_wait, sample_grant_with_tiles,
    output wire [15:0] pcm_left, pcm_right,
    output wire [23:0] sound_address,
    output wire [3:0] month,
    input wire [15:0] host_data,
    output wire warm, restarting, wide, wait_file, invalid_image, loaded, initialized, missed, unclaimed,
    output wire [31:0] address, pc,
    output wire [4:0] late,
    output wire [2:0] layer,
    output wire [8:0] x, y,
    output wire [5:0] column, bitmap_beat,
    output wire bitmap_active, cells_active, display_on, pixel,
    output wire [15:0] enabled,
    output wire read_word, write_word,
    output wire [28:0] location,
    output wire [7:0] burst, mask,
    output wire [63:0] write_data,
    input wire busy, returned,
    input wire [63:0] read_data,
    output wire frame_done, line_we,
    output wire [9:0] line_y, frame_width, frame_height,
    output wire [6:0] line_beat,
    output wire [127:0] line_data
);
    wire [45:0] hps;
    // The shell model's PLL has no lock delay. Exercise the actual
    // reset qualifier here with a lock glitch between clock edges.
    fes_saturn_clock_ready qualifier (.clk, .locked(test_lock), .ready(test_ready));
    wire vid, ce_pix, de, hs, vs, field;
    wire [23:0] rgb;
    assign hps[45:38] = {field,vs,clk,vid,ce_pix,de,hs,vs};
    assign hps[35:33] = {file_select,user_select,strobe};
    assign hps[31:16] = host_data;
    assign wait_file = hps[37];
    assign wide = hps[32];

    emu dut (
        .CLK_50M(clk), .RESET(reset), .HPS_BUS(hps),
        .CLK_VIDEO(vid), .CE_PIXEL(ce_pix), .VGA_DE(de),
        .VGA_R(rgb[23:16]), .VGA_G(rgb[15:8]), .VGA_B(rgb[7:0]),
        .VGA_HS(hs), .VGA_VS(vs), .VGA_F1(field),
        .AUDIO_L(pcm_left), .AUDIO_R(pcm_right),
        .DDRAM_RD(read_word), .DDRAM_WE(write_word), .DDRAM_ADDR(location),
        .DDRAM_DIN(write_data), .DDRAM_BE(mask), .DDRAM_BURSTCNT(burst),
        .DDRAM_BUSY(busy), .DDRAM_DOUT_READY(returned), .DDRAM_DOUT(read_data)
    );
    assign warm = dut.status[0];
    assign restarting = dut.board.console.cpu_reset;
    assign loaded = dut.loaded;
    assign sample_tick = dut.board.console.audio_sample;
    assign effect_send = dut.board.console.send && |dut.board.console.contribution;
    assign effect_output = |dut.board.console.effect_left || |dut.board.console.effect_right;
    wire effect_done = dut.board.console.effect_request && dut.board.console.effect_ready;
    assign effect_wait = dut.board.console.effect_request && !dut.board.console.effect_ready;
    assign sample_wait = dut.board.console.sample_fetch && !dut.board.console.sample_ready;
    assign sample_grant_with_tiles = (dut.board.console.cell_req || dut.board.console.lower_req) &&
              dut.board.console.pcm_request && !dut.board.console.pcm_wait;
    // Measure real shared-port grants. A cache hit or an in-flight
    // return can coincide with a tile request without using that port.
    assign effect_grant_with_tiles = (dut.board.console.cell_req || dut.board.console.lower_req) &&
              dut.board.console.delay_port.arbiter.audio && !dut.board.console.bus_wait &&
              (dut.board.console.bus_read || dut.board.console.bus_write);
    assign effect_read = effect_done && !dut.board.console.effect_store;
    assign effect_write = effect_done && dut.board.console.effect_store;
    assign audio_overrun = dut.audio_overrun;
    assign dma_fault = dut.board.console.control.dma_fault;
    assign dsp_complete = dut.board.console.control.processor.execute &&
                          dut.board.console.control.processor.halt;
    assign dma_word = dut.board.console.control.host_req && dut.board.console.control.copy_reply &&
                      !dut.board.console.control.use_dsp;
    assign pad = dut.pad1[12:0];
    assign settings_saved = dut.board.console.board.controls.completing &&
                            dut.board.console.board.controls.command==8'h17;
    assign time_saved = dut.board.console.board.controls.completing &&
                        dut.board.console.board.controls.command==8'h16;
    assign month = dut.board.console.board.controls.month;
    assign socket_read = dut.board.console.control.selected &&
                         dut.board.console.control.cart_read && address[28:25]==4'h1;
    wire peripheral_read = dut.board.console.status_irq && dut.board.console.board.controls.peripheral
                           && dut.board.console.board.controls.port_modes[1:0]!=3;
    wire direct_read = dut.board.console.board.controls.selected && !dut.board.console.wr &&
                       dut.board.console.addr[6:0]==7'h75 && dut.board.console.board.controls.iosel[0];
    // Both interfaces report Right and Left in the high pair, active low.
    // Require a sample of the specific direction being held.
    wire [1:0] held = {pad[0],pad[1]};
    assign polled_pad = |held && (
        (peripheral_read && ~dut.board.console.board.controls.packet[47:46]==held) ||
        (direct_read && dut.board.console.board.controls.levels[6:5]==2'b01 &&
         ~dut.board.console.board.controls.pins[3:2]==held));
    assign invalid_image = dut.invalid_image;
    // The test observes the cold sweep separately from the console reset.
    assign initialized = dut.board.clear_done;
    assign missed = dut.missed;
    // Check device selects, including slow devices before they are ready.
    wire [7:0] owners = {dut.board.console.board.mapped,
                         dut.board.console.board.smpc, dut.board.console.board.cd,
                         dut.board.console.vdp1, dut.board.console.vdp2,
                         dut.board.console.sound, dut.board.console.scu, dut.board.console.auxiliary};
    assign decode_collision = !$onehot0(owners);
    assign unclaimed = dut.unclaimed;
    assign sound_stopped = dut.board.console.reset || dut.board.console.audio.stopped;
    assign sound_address = {dut.board.console.audio_address,1'b0};
    assign sound_error = !sound_stopped && (dut.board.console.audio_halt ||
                                            dut.board.console.audio_unknown);
    assign sound_register = !sound_stopped && dut.board.console.register_done;
    assign sound_mailbox = !sound_stopped && dut.board.console.ram_done &&
                           dut.board.console.audio_write && sound_address==24'h700;
    assign address = dut.board.console.addr;
    assign pc = dut.board.console.pc;
    assign late = {dut.board.console.rotation_missed,dut.board.console.lower_missed,dut.board.console.back_missed,
                   dut.board.console.cell_missed,dut.board.console.bitmap_missed};
    assign x = dut.board.console.x;
    assign y = dut.board.console.y;
    assign column = dut.board.console.tiles.column;
    assign bitmap_beat = dut.board.console.display.beat;
    assign bitmap_active = dut.board.console.display.busy;
    assign cells_active = dut.board.console.tiles.active;
    assign display_on = dut.board.console.tv_mode[15];
    assign layer = dut.board.console.display.which;
    assign draw_fault = dut.board.console.draw_fault;
    assign drive_blocked = dut.board.console.cd_request && !dut.board.console.cd_complete;
    assign enabled = dut.board.console.bgon;
    assign pixel = ce_pix;
    fes_mister_capture capture (
        .clk_vid(vid), .ce_pix, .vga_de(de), .vga_r(rgb[23:16]),
        .vga_g(rgb[15:8]), .vga_b(rgb[7:0]), .vga_f1(field),
        .machine_clk(clk), .reset(reset), .line_we, .line_y, .line_beat,
        .line_data, .frame_done, .frame_width, .frame_height, .frame_beats(),
        .frame_interlaced(), .frame_field(), .picture_valid(),
        .picture_width(), .picture_height()
    );
endmodule
