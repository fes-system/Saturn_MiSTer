// SPDX-License-Identifier: GPL-3.0-or-later
// SH7604 serial channel. The two processors share SCK and cross TXD/RXD.
// All transitions are clock enables in the common FPGA clock domain.
module fes_sh2_sci (
    input  wire clk, reset, tick, stop,
    input  wire access, write, dma, upper,
    input  wire [3:0] lanes,
    input  wire [31:0] wdata,
    output wire [31:0] rdata,
    input  wire rx, sck_in,
    output reg tx, sck_out,
    output wire rx_full, tx_empty,
    output wire [3:0] irq
);
    reg [7:0] mode, rate, control_reg, transmit, receive, status;
    reg [7:3] seen;
    reg [11:0] outgoing;
    reg [7:0] incoming;
    reg [3:0] tx_left, rx_bit;
    reg receiving, sampled_sck, sampled_rx;
    reg [20:0] tx_delay, rx_delay;
    wire sync_mode = mode[7];
    wire external_sck = control_reg[1];
    wire seven = mode[6] && !sync_mode;
    wire parity = mode[5] && !mode[2];
    wire extra_bit = mode[5] || mode[2];
    wire tx_parity = mode[4] ^ (seven ? ^transmit[6:0] : ^transmit);
    wire rx_parity = mode[4] ^ (seven ? ^incoming[6:0] : ^incoming);
    wire aux = mode[2] ? status[0] : parity ? tx_parity : 1'b1;
    wire [3:0] data_bits = seven ? 7 : 8;
    wire [3:0] length = data_bits + 4'd2 + {3'b0, extra_bit} + {3'b0, mode[3]};
    wire [11:1] frame = seven ? {3'b111, aux, transmit[6:0]} :
                               {2'b11, aux, transmit};
    wire enabled_tx = control_reg[5];
    wire enabled_rx = control_reg[4];
    wire sending = tx_left != 0;
    wire begin_tx = enabled_tx && !tx_empty && !sending;
    wire tx_clock = sending || begin_tx || (sync_mode && !enabled_tx && enabled_rx && !rx_full);
    wire [20:0] scale = {13'b0, rate} + 1'd1;
    wire [20:0] half_time = external_sck ? 21'd8 :
                            (scale << {mode[1:0], 1'b0}) << (sync_mode ? 3 : 6);
    wire [20:0] bit_time = half_time << 1;
    wire ext_rising = !sampled_sck && sck_in;
    wire ext_falling = sampled_sck && !sck_in;
    wire baud_tick = external_sck ? ext_rising : tick;
    wire transition = tx_clock && tx_delay == 0 && tick;
    wire falling = external_sck ? ext_falling : transition && sck_out;
    wire rising = external_sck ? ext_rising : transition && !sck_out;
    wire dma_load = access && write && !upper && lanes[0] && dma;
    wire dma_read = access && !write && upper && lanes[2] && dma;
    assign rx_full = status[6];
    assign tx_empty = status[7];
    assign irq = {control_reg[6] && (|status[5:3]), control_reg[6] && rx_full,
                  control_reg[7] && tx_empty, control_reg[2] && status[2]};
    assign rdata = upper ? {status, receive, 16'b0} : {mode, rate, control_reg, transmit};

    task automatic received(input [7:0] data);
        if (rx_full && !dma_read) status[5] <= 1;
        else if (!(mode[2] && control_reg[3] && !status[1])) begin
            receive <= data;
            status[6] <= 1;
            if (mode[2]) control_reg[3] <= 0;
        end
    endtask
    always @(posedge clk) begin
        sampled_rx <= rx;
        sampled_sck <= sck_in;
        if (reset) begin
            mode <= 0;
            rate <= 8'hff;
            control_reg <= 0;
            transmit <= 8'hff;
            status <= 8'h84;
            seen <= 0;
            receive <= 0;
            tx <= 1;
            sck_out <= 1;
            tx_left <= 0;
            tx_delay <= 0;
            rx_delay <= 0;
            receiving <= 0;
            rx_bit <= 0;
        end else begin
            if (access && !write && upper && lanes[3]) seen <= status[7:3];
            if (access && write && !upper) begin
                if (lanes[3]) mode <= wdata[31:24];
                if (lanes[2]) rate <= wdata[23:16];
                if (lanes[1]) control_reg <= wdata[15:8];
                if (lanes[0]) transmit <= wdata[7:0];
            end
            if (access && write && upper && lanes[3]) begin
                status[7:3] <= status[7:3] & (~seen | wdata[31:27]);
                status[0] <= wdata[24];
                if (seen[7] && !wdata[31]) status[2] <= 0;
                seen <= 0;
            end
            if (dma_load) begin status[7] <= 0; status[2] <= 0; end
            if (dma_read) status[6] <= 0;
            if (!stop) begin
                if (!enabled_tx) begin
                    tx_left <= 0;
                    tx <= 1;
                    status[7] <= 1;
                    status[2] <= 1;
                end
                if (!enabled_rx) begin receiving <= 0; rx_bit <= 0; end
                if (sync_mode) begin
                    if (!tx_clock || external_sck) begin
                        sck_out <= 1;
                        tx_delay <= 0;
                    end else if (tick) begin
                        if (transition) begin
                            sck_out <= !sck_out;
                            tx_delay <= half_time - 1'd1;
                        end else tx_delay <= tx_delay - 1'd1;
                    end
                    if (falling && enabled_tx) begin
                        if (begin_tx) begin
                            tx <= transmit[0];
                            outgoing <= {5'b11111, transmit[7:1]};
                            tx_left <= 8;
                            status[7] <= 1;
                        end else if (sending) begin
                            tx <= outgoing[0];
                            outgoing <= {1'b1, outgoing[11:1]};
                        end else tx <= 1;
                    end
                    if (rising && sending) begin
                        tx_left <= tx_left - 1'd1;
                        if (tx_left == 1 && tx_empty && !dma_load) status[2] <= 1;
                    end
                    if (rising && enabled_rx) begin
                        incoming <= {rx, incoming[7:1]};
                        rx_bit <= rx_bit + 1'd1;
                        if (rx_bit == 7) begin
                            received({rx, incoming[7:1]});
                            rx_bit <= 0;
                        end
                    end
                end else begin
                    if (baud_tick && enabled_tx) begin
                        if (begin_tx) begin
                            tx <= 0;
                            outgoing <= {1'b1, frame[11:1]};
                            tx_left <= length;
                            status[7] <= 1;
                            tx_delay <= bit_time - 1'd1;
                        end else if (sending && tx_delay == 0) begin
                            tx <= outgoing[0];
                            outgoing <= {1'b1, outgoing[11:1]};
                            tx_left <= tx_left - 1'd1;
                            if (tx_left == 1 && tx_empty && !dma_load) status[2] <= 1;
                            tx_delay <= bit_time - 1'd1;
                        end else if (sending) tx_delay <= tx_delay - 1'd1;
                    end
                    if (enabled_rx && !receiving && sampled_rx && !rx) begin
                        receiving <= 1;
                        rx_delay <= half_time - 1'd1;
                        rx_bit <= 0;
                        incoming <= 0;
                    end else if (enabled_rx && receiving && baud_tick) begin
                        if (rx_delay != 0) rx_delay <= rx_delay - 1'd1;
                        else begin
                            rx_delay <= bit_time - 1'd1;
                            rx_bit <= rx_bit + 1'd1;
                            if (rx_bit == 0) receiving <= !rx;
                            else if (rx_bit <= data_bits)
                                incoming[rx_bit[2:0] - 1'd1] <= rx;
                            else if (rx_bit == data_bits + 1'd1 && extra_bit) begin
                                if (mode[2]) status[1] <= rx;
                                else if (rx_parity != rx) status[3] <= 1;
                            end else begin
                                receiving <= 0;
                                if (!rx) status[4] <= 1;
                                else received(incoming);
                            end
                        end
                    end
                end
            end
        end
    end
endmodule
