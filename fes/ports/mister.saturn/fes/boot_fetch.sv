// SPDX-License-Identifier: GPL-3.0-or-later
// Combine CPU and video traffic with the last raster reader, then
// give PCM first choice at each command boundary. PCM needs a new
// sample every 609 clocks. A locked transfer still belongs to the
// original client until the bus accepts it and returns its data.
module fes_saturn_boot_fetch (
    input wire clk, reset,
    input wire arb_read, arb_write,
    input wire [28:0] arb_address,
    output wire arb_wait, arb_return,
    input wire raster_req, pcm_request,
    input wire [28:0] raster_address, pcm_address,
    output wire raster_wait, raster_return, pcm_wait, pcm_return,
    output wire bus_read, bus_write,
    output wire [28:0] bus_address,
    input wire bus_wait, bus_return
);
    wire line_read, line_write, line_wait, line_return;
    wire [28:0] line_address;
    fes_saturn_boot_video_port #(.SCANOUT(1)) raster_port (
        .clk, .reset, .upstream_read(arb_read), .upstream_write(arb_write),
        .upstream_address(arb_address), .upstream_wait(arb_wait), .upstream_return(arb_return),
        .request(raster_req), .address(raster_address), .stalled(raster_wait), .returned(raster_return),
        .read_word(line_read), .write_word(line_write), .location(line_address),
        .wait_word(line_wait), .response(line_return)
    );
    fes_saturn_boot_video_port #(.SCANOUT(1)) audio_port (
        .clk, .reset, .upstream_read(line_read), .upstream_write(line_write),
        .upstream_address(line_address), .upstream_wait(line_wait), .upstream_return(line_return),
        .request(pcm_request), .address(pcm_address), .stalled(pcm_wait), .returned(pcm_return),
        .read_word(bus_read), .write_word(bus_write), .location(bus_address),
        .wait_word(bus_wait), .response(bus_return)
    );
endmodule
