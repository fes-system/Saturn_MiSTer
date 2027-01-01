// SPDX-License-Identifier: GPL-3.0-or-later
// Sound processor interface. ST-077-R2, chapters 1 and 2. A 22.5792 MHz
// enable alternates the two halves of the MC68EC000 clock. No derived
// clock or reset release crosses out of the system domain.
module fes_saturn_boot_audio #(
    parameter integer CLOCK_HZ = 26_846_591
) (
    input wire clk, reset, stopped,
    input wire [2:0] level,
    output wire sample,
    output reg request, wr,
    output reg [23:1] addr,
    output reg ram_request, ram_write,
    output reg [18:1] ram_address,
    output reg [1:0] lanes,
    output reg [15:0] wdata,
    input wire done,
    input wire [15:0] rdata,
    output wire halted
);
    localparam integer EDGE_HZ = 22_579_200;
    localparam integer W = $clog2(CLOCK_HZ);
    localparam [W-1:0] GAP = W'(CLOCK_HZ-EDGE_HZ);
    reg [W-1:0] phase;
    reg [8:0] divider;
    wire advance = phase >= GAP;
    assign sample = advance && &divider;
    always @(posedge clk) begin
        if (reset) begin
            phase <= 0;
            divider <= 0;
        end else begin
            phase <= advance ? phase-GAP : phase+W'(EDGE_HZ);
            if (advance) divider <= divider+1'b1;
        end
    end

    wire [23:1] ab;
    wire [15:0] out;
    reg [15:0] data;
    wire as_n, uds_n, lds_n, rw, drive, pins;
    wire [2:0] fc;
    wire strobes = pins && !as_n && (!uds_n || !lds_n);
    wire iack = !as_n && fc==7;
    reg ack, discard;
    // Keep instruction decode and reset gating in the data path. The
    // opcode MSB contributes to two different predicates with opposite
    // polarities. It must not be inferred as a register clear. Map the
    // synchronous processor reset without mixing enable and clear pins.
    (* altera_attribute = "-name AUTO_CLOCK_ENABLE_RECOGNITION OFF; -name ALLOW_SYNCH_CTRL_USAGE OFF" *)
    m68000 #(.STEP_RAM(1)) chip (
        .clk, .rst(reset || stopped),
        .clk_en_p(advance && !divider[0]), .clk_en_n(advance && divider[0]),
        .addr(ab), .as_n, .uds_n, .lds_n, .rw, .fc, .bus_oe(pins),
        .data_in(data), .data_out(out), .data_oe(drive),
        .dtack_n(!ack), .berr_n(1'b1), .vpa_n(!iack), .ipl_n(~level),
        .br_n(1'b1), .bgack_n(1'b1), .reset_in_n(1'b1), .halt_in_n(1'b1),
        .vma_n(), .e(), .bg_n(), .reset_out(), .halt_out(halted)
    );

    // One transaction per assertion of a data strobe, including the two
    // phases of TAS. Keep the read data through S6. If SMPC stops the CPU
    // during a RAM transaction the bus drains but the reply is discarded.
    always @(posedge clk) begin
        if (reset) begin
            request <= 0;
            ram_request <= 0;
            ram_write <= 0;
            ram_address <= 0;
            discard <= 0;
            ack <= 0;
            data <= 0;
            wr <= 0;
            lanes <= 0;
            addr <= 0;
            wdata <= 0;
        end else begin
            if (stopped || !strobes) ack <= 0;
            if (request) begin
                if (stopped) discard <= 1;
                if (done || (stopped && addr[23:19]!=0)) begin
                    request <= 0;
                    ram_request <= 0;
                    if (!stopped && !discard && strobes) begin
                        data <= rdata;
                        ack <= 1;
                    end
                end
            end else if (!stopped && !ack && strobes && !iack && (rw || drive)) begin
                request <= 1;
                // Classify on the original issue edge. Only RAM transfers
                // change the DDR address and direction. An SCSP access
                // leaves the arbiter inputs parked, even through stalls.
                ram_request <= ab[23:19]==0;
                if (ab[23:19]==0) begin
                    ram_address <= ab[18:1];
                    ram_write <= !rw;
                end
                discard <= 0;
                addr <= ab;
                wr <= !rw;
                lanes <= {!uds_n,!lds_n};
                wdata <= out;
            end
        end
    end
endmodule
