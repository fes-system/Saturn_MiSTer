// SPDX-License-Identifier: GPL-3.0-or-later
// Independent FES implementation of system control, SMPC status and RTC.
// Protocol: Sega SMPC user manual ST-169, sections 2.3 through 2.5.
// The standard digital pads support INTBACK and direct I/O. Unimplemented
// commands remain unclaimed. Addresses are byte addresses.
module fes_saturn_boot_smpc #(
    parameter integer CLOCK_HZ = 26_846_591
) (
    input wire clk, reset, cold_reset, tick,
    input wire valid, wr,
    input wire [31:0] addr, wdata,
    input wire [3:0] lanes,
    input wire [3:0] region,
    input wire [55:0] rtc_bcd,
    input wire rtc_valid, dot_select,
    input wire [12:0] pad1, pad2,
    output reg audio_reset, cd_reset,
    output reg reset_disabled,
    output wire selected,
    output wire [31:0] rdata,
    output reg status_irq
);
    wire [6:0] offset = addr[6:0];
    wire [7:0] value = addr[1] ? wdata[7:0] : wdata[23:16];
    wire addressed = valid && !reset && addr[31:30] == 0 &&
                     addr[28:7] == 22'h002000 && addr[0] &&
                     lanes == (addr[1] ? 4'b0001 : 4'b0100);
    reg [7:0] param0, param1, param2, param3, param4, param5, param6;
    reg armed, running;
    reg [7:0] command;
    reg have_status;
    reg [7:0] remaining_ticks;
    reg [7:0] status [0:15];
    // INTBACK with two digital controllers. The status phase and the
    // peripheral phase each signal their own completion (SMPC manual 2.4).
    reg peripheral, more, continue_bit;
    reg [3:0] port_modes;
    wire resume = more && !running && value[7]!=continue_bit && !value[6];
    wire valid_mode = param0==1 || (param0==0 && param1[3]);
    wire request = offset == 7'h1f && value == 8'h10 && valid_mode && armed && !running;
    wire reset_control = offset == 7'h1f && (value == 8'h19 || value == 8'h1a) && !running;
    // SMPC manual 2.3. Commands 06/07 and 08/09 release/assert
    // the sound and CD resets respectively. Commit only at SF completion.
    wire device_control = offset == 7'h1f && value >= 6 && value <= 9 && !running;
    wire settings = offset == 7'h1f && (value == 8'h16 || value == 8'h17) && armed && !running;
    // The active command owns the IREGs until SF drops.
    wire inputs = offset <= 7'h0d && !running;

    // The clock and the four bytes of SMEM survive a front panel reset.
    // Loading a new firmware image starts a fresh, volatile session.
    reg [31:0] smem;
    reg [55:0] calendar;
    reg time_set;
    localparam integer PHASE_WIDTH = $clog2(CLOCK_HZ);
    reg [PHASE_WIDTH-1:0] phase;
    wire completing = !reset && tick && running && remaining_ticks == 0;
    wire [55:0] parameters = {param0,param1,param2,param3,param4,param5,param6};

    function automatic [7:0] bcd_inc(input [7:0] number);
        if (number == 8'h99) bcd_inc = 8'h00;
        else if (number[3:0] == 9) bcd_inc = {number[7:4]+1'b1,4'b0};
        else bcd_inc = number+1'b1;
    endfunction

    // In a BCD pair the tens digit contributes two modulo four.
    function automatic divisible_by_four(input [7:0] number);
        divisible_by_four = !number[0] && (number[4]==number[1]);
    endfunction

    wire [7:0] century = calendar[55:48], year = calendar[47:40];
    wire [3:0] weekday = calendar[39:36], month = calendar[35:32];
    wire [7:0] day = calendar[31:24], hour = calendar[23:16];
    wire [7:0] minute = calendar[15:8], seconds = calendar[7:0];
    wire leap = divisible_by_four(year) && (year!=0 || divisible_by_four(century));
    wire short_month = month==4 || month==6 || month==9 || month==11;
    wire [7:0] last_day = month==2 ? (leap ? 8'h29 : 8'h28) : short_month ? 8'h30 : 8'h31;
    wire midnight = {hour,minute,seconds}==24'h235959;
    always @(posedge clk) begin
        if (cold_reset) begin
            smem <= 0;
            calendar <= rtc_bcd;
            time_set <= rtc_valid;
            phase <= 0;
        end else begin
            if (completing && command==8'h17) smem <= parameters[55:24];
            if (completing && command==8'h16) begin
                calendar <= parameters;
                time_set <= 1;
                phase <= 0;
            end else if (phase==PHASE_WIDTH'(CLOCK_HZ-1)) begin
                phase <= 0;
                calendar[7:0] <= seconds==8'h59 ? 8'h00 : bcd_inc(seconds);
                if (seconds==8'h59)
                    calendar[15:8] <= minute==8'h59 ? 8'h00 : bcd_inc(minute);
                if ({minute,seconds}==16'h5959)
                    calendar[23:16] <= midnight ? 8'h00 : bcd_inc(hour);
                if (midnight) begin
                    calendar[39:36] <= weekday==6 ? 4'd0 : weekday+1'b1;
                    calendar[31:24] <= day==last_day ? 8'h01 : bcd_inc(day);
                    if (day==last_day) begin
                        // Month alone is binary, including October to December.
                        calendar[35:32] <= month==12 ? 4'd1 : month+1'b1;
                        if (month==12) begin
                            calendar[47:40] <= bcd_inc(year);
                            if (year==8'h99) calendar[55:48] <= bcd_inc(century);
                        end
                    end
                end
            end else phase <= phase+1'b1;
        end
    end
    // SMPC manual ST-169, tables 3.18 and 3.36. The shell's direction
    // bits are Right, Left, Down, Up, followed by the J1 button list.
    // A Saturn pad uses active-low contacts. Its ID is type 0, size 2.
    function automatic [15:0] contacts(input [12:0] joy);
        contacts = {~joy[0],~joy[1],~joy[2],~joy[3],~joy[12],~joy[4],~joy[6],~joy[5],
                    ~joy[11],~joy[7],~joy[8],~joy[9],~joy[10],3'b111};
    endfunction
    wire [15:0] first = contacts(pad1);
    wire [15:0] second = contacts(pad2);
    reg [63:0] packet;
    wire [31:0] first_port = {16'hf102,first};
    wire [31:0] second_port = {16'hf102,second};
    // IREG1 bits [5:4] and [7:6] select the port modes. A zero-byte
    // port occupies no OREGs, including its connection byte.
    wire [31:0] tail = port_modes[3:2]==3 ? 32'hffffffff : second_port;
    wire [7:0] result_byte = offset<7'h31 ? packet[63-8*offset[3:1]-:8] : 8'hff;
    // Direct mode multiplexes four data pins with TH and TR. TL and
    // undriven select lines read high. A driven pin reads back its latch.
    wire gpio = offset>=7'h75;
    reg [6:0] latch [0:1];
    reg [6:0] direction [0:1];
    reg [1:0] iosel, external_latch;
    wire [6:0] drive = direction[addr[1]];
    wire [6:0] levels = latch[addr[1]] | ~drive;
    wire [15:0] buttons = addr[1] ? second : first;
    wire [3:0] nibble = levels[6:5]==2'b11 ? {buttons[3],3'b100} :
                        levels[6:5]==2'b01 ? buttons[15:12] :
                        levels[6:5]==2'b10 ? buttons[11:8] : buttons[7:4];
    wire [6:0] pins = levels & (drive | {3'b111,iosel[addr[1]] ? nibble : 4'hf});
    wire [7:0] pin_control = offset==7'h7d ? {6'b0,iosel} :
                             offset==7'h7f ? {6'b0,external_latch} :
                             offset[3] ? {1'b0,direction[addr[1]]} : {1'b0,pins};
    wire results = offset >= 7'h21 && offset <= 7'h3f;
    wire sf = offset == 7'h63;
    assign selected = addressed && (gpio || (wr ? (inputs || device_control || request || settings || reset_control || (sf && !running)) :
                                     (sf || offset == 7'h5f || (have_status && (results || offset == 7'h61)))));
    wire [7:0] answer = gpio ? pin_control : sf ? {7'd0,armed || running} :
                        offset == 7'h61 ? (peripheral ? {4'h8,port_modes} : {2'b01,more,5'd0}) :
                        peripheral && results ? result_byte :
                        offset == 7'h5f ? command : status[offset[4:1]];
    assign rdata = addr[1] ? {24'b0,answer} : {8'b0,answer,16'b0};

    always @(posedge clk) begin
        status_irq <= 0;
        if (reset) begin
            reset_disabled <= 1;
            audio_reset <= 1;
            cd_reset <= 1;
            command <= 0;
            have_status <= 0;
            peripheral <= 0;
            more <= 0;
            continue_bit <= 0;
            port_modes <= 0;
            packet <= '1;
            iosel <= 0;
            external_latch <= 0;
            for (integer p=0; p<2; p=p+1) begin
                latch[p] <= 0;
                direction[p] <= 0;
            end
            param0 <= 0;
            param1 <= 0;
            param2 <= 0;
            param3 <= 0;
            param4 <= 0;
            param5 <= 0;
            param6 <= 0;
            armed <= 0;
            running <= 0;
            remaining_ticks <= 0;
            for (integer n=0; n<16; n=n+1) status[n] <= 0;
        end else begin
            if (selected && wr) case (offset)
                7'h01: begin
                    param0 <= value;
                    if (value[6]) more <= 0;
                    else if (resume) begin
                        peripheral <= 1;
                        more <= 0;
                        running <= 1;
                        remaining_ticks <= 63;
                        armed <= 0;
                        continue_bit <= value[7];
                    end
                end
                7'h03: param1 <= value;
                7'h05: param2 <= value;
                7'h07: param3 <= value;
                7'h09: param4 <= value;
                7'h0b: param5 <= value;
                7'h0d: param6 <= value;
                7'h63: armed <= value[0];
                7'h1f: begin
                    command <= value;
                    armed <= 0;
                    running <= 1;
                    // Boot-only service interval in SMPC ticks.
                    remaining_ticks <= (reset_control || device_control) ? 8'd29 :
                                       settings ? (value[0] ? 8'd39 : 8'd69) : 8'd63;
                    if (request) begin
                        peripheral <= !param0[0];
                        more <= param0[0] && param1[3];
                        port_modes <= param1[7:4];
                        continue_bit <= param0[7];
                        status[0] <= {time_set,reset_disabled,6'd0};
                        for (integer n=1; n<=7; n=n+1)
                            status[n] <= calendar[56-8*n+:8];
                        status[8] <= 0;
                        status[9] <= {4'b0,region};
                        status[10] <= {1'b0,dot_select,5'b11010,audio_reset};
                        status[11] <= {1'b0,cd_reset,6'd0};
                        for (integer n=0; n<4; n=n+1)
                            status[12+n] <= smem[24-8*n+:8];
                    end
                end
                7'h75, 7'h77: latch[addr[1]] <= value[6:0];
                7'h79, 7'h7b: direction[addr[1]] <= value[6:0];
                7'h7d: iosel <= value[1:0];
                7'h7f: external_latch <= value[1:0];
                default: ;
            endcase
            if (tick && running) begin
                if (remaining_ticks != 0) remaining_ticks <= remaining_ticks - 1'b1;
                else begin
                    running <= 0;
                    if (command == 8'h10) begin
                        // Take one coherent sample for the complete reply.
                        if (peripheral) packet <= port_modes[1:0]==3 ?
                            {tail,32'hffffffff} : {first_port,tail};
                        have_status <= 1;
                        status_irq <= 1;
                    end else case (command)
                        8'h06, 8'h07: audio_reset <= command[0];
                        8'h08, 8'h09: cd_reset <= command[0];
                        8'h19, 8'h1a: reset_disabled <= command == 8'h1a;
                        default: ; // SETTIME and SETSMEM update the retained registers above.
                    endcase
                end
            end
        end
    end
endmodule
