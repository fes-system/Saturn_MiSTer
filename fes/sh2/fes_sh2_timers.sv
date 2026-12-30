// SPDX-License-Identifier: GPL-3.0-or-later
// SH7604 free-running timer, watchdog, and software-visible bus timing
// registers. The FPGA memory controller owns physical refresh and bus waits.
module fes_sh2_timers #(parameter bit SECONDARY = 0) (
    input  wire clk, reset, tick, stop_frt,
    input  wire capture_in, external_clock,
    input  wire access, write,
    input  wire [6:0] index,
    input  wire [3:0] lanes,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output wire [2:0] frt_irq,
    output wire wdt_irq, refresh_irq,
    output reg watchdog_reset,
    output wire manual_reset
);
    reg [12:0] scaler;
    reg [7:0] tier, ftcsr, tcr, tocr, temp, observed;
    reg [15:0] counter, ocra, ocrb, capture;
    reg [7:0] wtcsr, wtcnt, rstcsr;
    reg [15:0] bcr1, bcr2, wcr, mcr;
    reg [7:0] rtcsr, rtcnt, rtcor;
    reg cap_previous, ext_previous;
    reg observed_wdt, observed_refresh;
    wire [15:0] compare_value = tocr[4] ? ocrb : ocra;
    wire [15:0] next_count = counter + 1'd1;
    wire capture_edge = capture_in != cap_previous && capture_in == tcr[7];
    wire count_now = tcr[1:0] == 3 ? (external_clock && !ext_previous) :
        tick && (tcr[1:0] == 0 ? &scaler[2:0] :
                 tcr[1:0] == 1 ? &scaler[4:0] : &scaler[6:0]);
    reg pulse_watch, pulse_refresh;
    wire reading = access && !write;
    wire writing = access && write;
    assign frt_irq = {tier[7] && ftcsr[7], |(tier[3:2] & ftcsr[3:2]), tier[1] && ftcsr[1]};
    assign wdt_irq = wtcsr[7] && !wtcsr[6];
    assign refresh_irq = rtcsr[7] && rtcsr[6];
    assign manual_reset = rstcsr[5];

    always @* begin
        case (wtcsr[2:0])
            0: pulse_watch = scaler[0];
            1: pulse_watch = &scaler[5:0];
            2: pulse_watch = &scaler[6:0];
            3: pulse_watch = &scaler[7:0];
            4: pulse_watch = &scaler[8:0];
            5: pulse_watch = &scaler[9:0];
            6: pulse_watch = &scaler[11:0];
            7: pulse_watch = &scaler[12:0];
        endcase
        case (rtcsr[5:3])
            0: pulse_refresh = 0;
            1: pulse_refresh = &scaler[1:0];
            2: pulse_refresh = &scaler[3:0];
            3: pulse_refresh = &scaler[5:0];
            4: pulse_refresh = &scaler[7:0];
            5: pulse_refresh = &scaler[9:0];
            6: pulse_refresh = &scaler[10:0];
            7: pulse_refresh = &scaler[11:0];
        endcase
        case (index)
            7'h04: rdata = {tier, ftcsr, counter[15:8], lanes[1] ? counter[7:0] : temp};
            7'h05: rdata = {compare_value, tcr, tocr};
            7'h06: rdata = {capture[15:8], lanes[3] ? capture[7:0] : temp, 16'b0};
            7'h20: rdata = {wtcsr, wtcnt, 8'b0, rstcsr};
            7'h78: rdata = {16'b0, bcr1};
            7'h79: rdata = {16'b0, bcr2};
            7'h7a: rdata = {16'b0, wcr};
            7'h7b: rdata = {16'b0, mcr};
            7'h7c: rdata = {24'b0, rtcsr};
            7'h7d: rdata = {24'b0, rtcnt};
            7'h7e: rdata = {24'b0, rtcor};
            default: rdata = 0;
        endcase
    end

    // High and low accesses share a temporary register, so the low byte
    // remains coherent across a timer carry between the two reads.
    always @(posedge clk) begin
        cap_previous <= capture_in;
        ext_previous <= external_clock;
        if (reset) begin
            scaler <= 0;
            tier <= 1;
            ftcsr <= 0;
            observed <= 0;
            tcr <= 0;
            tocr <= 8'he0;
            counter <= 0;
            ocra <= 16'hffff;
            ocrb <= 16'hffff;
            capture <= 0;
            temp <= 0;
        end else begin
            if (tick) scaler <= scaler + 1'd1;
            if (reading && index == 4) begin
                if (lanes[2]) observed <= ftcsr;
                if (lanes[1]) temp <= counter[7:0];
            end
            if (reading && index == 6 && lanes[3]) temp <= capture[7:0];
            if (writing && index == 4) begin
                if (lanes[3]) tier <= (wdata[31:24] & 8'h8e) | 1;
                if (lanes[2]) begin
                    ftcsr <= (ftcsr & (~observed | wdata[23:16]) & 8'h8e) |
                             {7'b0, wdata[16]};
                    observed <= 0;
                end
                if (lanes[1]) temp <= wdata[15:8];
            end
            if (writing && index == 5) begin
                if (lanes[3]) temp <= wdata[31:24];
                if (lanes[2]) begin
                    if (tocr[4]) ocrb <= {lanes[3] ? wdata[31:24] : temp, wdata[23:16]};
                    else ocra <= {lanes[3] ? wdata[31:24] : temp, wdata[23:16]};
                end
                if (lanes[1]) tcr <= wdata[15:8] & 8'h83;
                if (lanes[0]) tocr <= (wdata[7:0] & 8'h13) | 8'he0;
            end
            if (writing && index == 4 && lanes[0])
                counter <= {lanes[1] ? wdata[15:8] : temp, wdata[7:0]};
            else if (count_now && !stop_frt) begin
                counter <= next_count == ocra && ftcsr[0] ? 0 : next_count;
                if (next_count == ocra) ftcsr[3] <= 1;
                if (next_count == ocrb) ftcsr[2] <= 1;
                if (&counter) ftcsr[1] <= 1;
            end
            if (capture_edge && !stop_frt) begin
                capture <= counter;
                ftcsr[7] <= 1;
            end
        end
    end

    always @(posedge clk) begin
        watchdog_reset <= 0;
        if (reset) begin
            wtcsr <= 8'h18;
            wtcnt <= 0;
            rstcsr <= 8'h1f;
            observed_wdt <= 0;
        end else begin
            if (reading && index == 7'h20 && lanes[3]) observed_wdt <= wtcsr[7];
            if (tick && wtcsr[5] && pulse_watch) begin
                wtcnt <= wtcnt + 1'd1;
                if (&wtcnt) begin
                    if (wtcsr[6]) begin
                        rstcsr[7] <= 1;
                        watchdog_reset <= rstcsr[6];
                    end else wtcsr[7] <= 1;
                end
            end
            if (writing && index == 7'h20) begin
                if (&lanes[3:2]) case (wdata[31:24])
                    8'h5a: wtcnt <= wdata[23:16];
                    8'ha5: begin
                        wtcsr[6:0] <= wdata[22:16] | 7'h18;
                        if (!wdata[21]) wtcnt <= 0;
                        if (observed_wdt && !wdata[23]) wtcsr[7] <= 0;
                        observed_wdt <= 0;
                    end
                    default: ;
                endcase
                if (&lanes[1:0]) begin
                    if (wdata[15:0] == 16'ha500) rstcsr[7] <= 0;
                    if (wdata[15:8] == 8'h5a) rstcsr[6:5] <= wdata[6:5];
                end
            end
        end
    end

    always @(posedge clk) begin
        if (reset) begin
            bcr1 <= {SECONDARY, 15'h03f0};
            bcr2 <= 16'h00fc;
            wcr <= 16'haaff;
            mcr <= 0;
            rtcsr <= 0;
            rtcnt <= 0;
            rtcor <= 0;
            observed_refresh <= 0;
        end else begin
            if (tick && pulse_refresh) begin
                rtcnt <= rtcnt + 1'd1;
                if (rtcnt + 1'd1 == rtcor) begin
                    rtcnt <= 0;
                    rtcsr[7] <= 1;
                end
            end
            if (reading && index == 7'h7c) observed_refresh <= rtcsr[7];
            if (writing && &lanes && wdata[31:16] == 16'ha55a) case (index)
                7'h78: bcr1 <= {SECONDARY, wdata[14:0] & 15'h1ff7};
                7'h79: bcr2 <= wdata[15:0] & 16'h00fc;
                7'h7a: wcr <= wdata[15:0];
                7'h7b: mcr <= wdata[15:0] & 16'hfefc;
                7'h7c: begin
                    rtcsr[6:3] <= wdata[6:3];
                    if (observed_refresh && !wdata[7]) rtcsr[7] <= 0;
                    observed_refresh <= 0;
                end
                7'h7d: rtcnt <= wdata[7:0];
                7'h7e: rtcor <= wdata[7:0];
                default: ;
            endcase
        end
    end
endmodule
