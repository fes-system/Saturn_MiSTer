// SPDX-License-Identifier: GPL-3.0-or-later
// Independent FES CD register front end. See Saturn CD block command
// register map and Sega ST-162, drive status. Power-on and idle tray only.
// No disc data, media authentication, controller ROM or SH-1 emulation.
module fes_saturn_boot_cd #(
    parameter integer CLOCK_HZ = 26_846_591
) (
    input wire clk, reset, tick, valid, wr,
    input wire [31:0] addr, wdata,
    input wire [3:0] lanes,
    output wire selected,
    output wire [31:0] rdata,
    output wire irq,
    output wire request,
    output wire [63:0] parameters,
    input wire complete,
    input wire [63:0] result, report,
    input wire [15:0] events
);
    // A word in the A-bus window is four CPU bytes from the next.
    wire addressed = valid && !reset && addr[31:30] == 0 &&
                     addr[28:6] == 23'h162400 && addr[1:0]==0 && lanes==12;
    wire [3:0] slot = addr[5:2];
    wire [15:0] word_in = wdata[31:16];
    wire command_port = slot >= 6 && slot <= 9;
    reg [15:0] flags, enables;
    reg [63:0] reply, staging;
    reg pending;
    wire commit = addressed && wr && slot==9 && !pending;
    assign request = pending;
    assign parameters = staging;
    assign selected = addressed && (slot==2 || slot==3 || (command_port && !(wr && pending)));
    wire [15:0] word_out = slot==2 ? flags : slot==3 ? enables :
                           slot==6 ? reply[63:48] : slot==7 ? reply[47:32] :
                           slot==8 ? reply[31:16] : reply[15:0];
    assign rdata = {word_out,16'd0};
    assign irq = |(flags & enables);

    // Keep status and command banks distinct. CR4 commits the request.
    // HIRQ is write-zero-to-clear. A simultaneous device event wins.
    wire [15:0] enabled_flags = selected && wr && slot==2 ? word_in : 16'hffff;

    // ST-162, status and report. At idle the closed drive reports once
    // per drive communication cycle (Sega technical bulletin, periodic
    // response). Never replace the identifier, a staged command, or
    // an unread reply. A CR4 read releases the reply bank. Only drive
    // ticks advance the divider, including while a command is active.
    localparam integer INTERVAL = (CLOCK_HZ + 30) / 60;
    localparam integer BITS = $clog2(INTERVAL);
    reg [BITS-1:0] phase;
    reg writing, unread;
    wire boundary = tick && phase == BITS'(INTERVAL-1);
    wire push = selected && wr && command_port;
    wire refresh = boundary && !pending && !writing && !unread && !push;
    always @(posedge clk) begin
        if (reset) begin
            // ST-162 table 3.2: the host checks each command-end bit
            // before starting work. All four units start idle. No disc,
            // sector, subcode or transfer event has occurred at power-up.
            flags <= 16'h03c1; // EFLS, ECPY, EHST, ESEL and CMOK
            enables <= 0;
            reply <= {16'h0043,16'h4442,16'h4c4f,16'h434b};
            staging <= 0;
            pending <= 0;
            writing <= 0;
            unread <= 1;
            phase <= 0;
        end else begin
            flags <= (flags & enabled_flags) | events;
            if (tick) phase <= boundary ? 0 : phase+1'b1;
            if (push) writing <= !commit;
            if (selected && !wr && slot==9 && !pending) unread <= 0;
            if (refresh) begin
                reply <= report | 64'h2000_0000_0000_0000;
                flags[10] <= 1; // SCDQ, independent of CMOK
            end
            if (selected && wr) case (slot)
                3: enables <= word_in;
                6: staging[63:48] <= word_in;
                7: staging[47:32] <= word_in;
                8: staging[31:16] <= word_in;
                9: staging[15:0] <= word_in;
                default: ;
            endcase
            if (commit) begin
                pending <= 1;
                flags[0] <= 0;
            end
            if (pending && tick && complete) begin
                pending <= 0;
                unread <= 1;
                reply <= result;
                flags[0] <= 1;
            end
        end
    end
endmodule
