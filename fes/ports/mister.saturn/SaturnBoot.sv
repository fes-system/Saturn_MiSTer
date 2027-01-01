// SPDX-License-Identifier: GPL-3.0-or-later
// DE25 shell interface for the FES Saturn BIOS target.
module emu (
    `include "sys/emu_ports.vh"
);
    wire clk, locked;
    pll pll (
        .refclk(CLK_50M), .rst(1'b0), .outclk_0(clk), .locked(locked)
    );
    wire clock_ready;
    fes_saturn_clock_ready clock_start (.clk, .locked, .ready(clock_ready));
    (* async_reg = "true", altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [2:0] reset_sync = 3'b111;
    always @(posedge clk) reset_sync <= {reset_sync[1:0],RESET};

    `include "build_id.v"
    localparam CONF_STR = {"Saturn;;","F2,BIN,Load BIOS;","R0,Reset;",
                           "J1,A,B,C,X,Y,Z,L,R,Start;","jn,A,B,R2,X,Y,L2,L,R,Start;",
                           "V,v",`BUILD_DATE};
    wire [127:0] status;
    wire [31:0] joy1, joy2;
    wire [15:0] stick1, stick2;
    // Both triggers are available with fes.gamepad.analog. A left stick
    // tilted past half travel supplies the same directions as the D-pad.
    function automatic [12:0] digital(input [31:0] joy, input [15:0] stick);
        reg signed [7:0] x,y;
        begin
            x = stick[7:0];
            y = stick[15:8];
            digital = joy[12:0] | {9'b0,y<=-8'sd64,y>=8'sd64,x<=-8'sd64,x>=8'sd64};
        end
    endfunction
    wire [12:0] pad1 = digital(joy1,stick1);
    wire [12:0] pad2 = digital(joy2,stick2);
    wire [15:0] file_index, file_data;
    wire [26:0] file_address;
    wire file_download, file_write, file_wait;
    wire download = file_download && file_index==16'd2;
    hps_io #(.CONF_STR(CONF_STR), .WIDE(1)) hps_io (
        .clk_sys(clk), .HPS_BUS(HPS_BUS), .EXT_BUS(), .gamma_bus(),
        .status(status), .status_menumask(16'd0), .status_set(1'b0),
        .joystick_0(joy1), .joystick_1(joy2),
        .joystick_l_analog_0(stick1), .joystick_l_analog_1(stick2),
        .ioctl_download(file_download), .ioctl_index(file_index),
        .ioctl_wr(file_write), .ioctl_addr(file_address), .ioctl_dout(file_data),
        .ioctl_wait(download && file_wait), .ioctl_upload_req(1'b0)
    );

    assign CLK_VIDEO = clk;
    assign DDRAM_CLK = clk;
    wire loaded, invalid_image, missed, unclaimed, audio_overrun;
    fes_saturn_board board (
        .clk, .reset(reset_sync[2] || !clock_ready), .cpu_reset(status[0]),
        .pad1, .pad2,
        .download, .upload_write(download && file_write),
        .upload_address(file_address), .upload_data(file_data),
        .upload_wait(file_wait), .loaded, .invalid_image,
        .read_word(DDRAM_RD), .write_word(DDRAM_WE), .address(DDRAM_ADDR),
        .write_data(DDRAM_DIN), .mask(DDRAM_BE), .burst(DDRAM_BURSTCNT),
        .busy(DDRAM_BUSY),
        .returned(DDRAM_DOUT_READY), .read_data(DDRAM_DOUT),
        .rgb({VGA_R,VGA_G,VGA_B}), .hsync(VGA_HS), .vsync(VGA_VS),
        .de(VGA_DE), .ce_pix(CE_PIXEL), .missed, .unclaimed,
        .pcm_left(AUDIO_L), .pcm_right(AUDIO_R), .audio_overrun
    );

    assign {VIDEO_ARX,VIDEO_ARY} = {13'd4,13'd3};
    assign {VGA_F1,VGA_SL,VGA_SCALER,VGA_DISABLE,HDMI_FREEZE,HDMI_BLACKOUT,HDMI_BOB_DEINT} = '0;
    assign AUDIO_MIX = 2'b00;
    assign AUDIO_S = 1'b1;
    assign LED_USER = invalid_image || missed || unclaimed || audio_overrun;
    assign LED_POWER = {1'b1,loaded};
    assign LED_DISK = {1'b1,download};
    assign {BUTTONS,UART_RTS,UART_DTR} = '0;
    assign {SD_SCK,SD_MOSI,SD_CS,UART_TXD,USER_OUT} = '1;
    assign {SDRAM_CLK,SDRAM_CKE,SDRAM_A,SDRAM_BA,SDRAM_DQML,SDRAM_DQMH,SDRAM_nCS,SDRAM_nCAS,SDRAM_nRAS,SDRAM_nWE} = '1;
    assign SDRAM_DQ = 'Z;
    assign ADC_BUS = 'Z;
endmodule

// The PLL lock indication comes from the reference domain. As in the
// shell's PLL wrappers, loss of lock clears both stages asynchronously.
// Only the second stage can release the board on a stable output clock.
module fes_saturn_clock_ready (
    input wire clk, locked,
    output wire ready
);
    (* async_reg = "true", altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [1:0] locked_sync = 2'b00;
    always @(posedge clk or negedge locked) begin
        if (!locked) locked_sync <= 2'b00;
        else locked_sync <= {locked_sync[0],1'b1};
    end
    assign ready = locked_sync[1];
endmodule
