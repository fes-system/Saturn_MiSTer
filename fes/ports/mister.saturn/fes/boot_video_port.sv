// SPDX-License-Identifier: GPL-3.0-or-later
// One outstanding DDR word. Keep the owner and address until wait falls.
// Forward a read response only to the client that issued it.
module fes_saturn_boot_video_port #(
    parameter bit SCANOUT = 1'b0
) (
    input wire clk, reset,
    input wire upstream_read, upstream_write,
    input wire [28:0] upstream_address,
    output wire upstream_wait, upstream_return,
    input wire request,
    input wire [28:0] address,
    output wire stalled, returned,
    output wire read_word, write_word,
    output wire [28:0] location,
    input wire wait_word, response
);
    reg locked, servicing, outstanding, held;
    // A waiting command already owns the bus. At the next command
    // boundary, scanout can preempt the SH-2 while drawing cannot.
    wire compete = SCANOUT ? !held : !upstream_read && !upstream_write;
    wire pick = locked || (request && !outstanding && !servicing && compete);
    assign stalled = !pick || wait_word;
    assign returned = servicing && response;
    assign upstream_wait = wait_word || pick || servicing;
    assign upstream_return = response && !servicing;
    assign read_word = pick || (upstream_read && !servicing);
    assign write_word = upstream_write && !pick && !servicing;
    assign location = pick ? address : upstream_address;
    always @(posedge clk) begin
        if (reset) begin
            locked <= 0;
            servicing <= 0;
            outstanding <= 0;
            held <= 0;
        end else begin
            locked <= pick && wait_word;
            held <= !pick && !servicing && (upstream_read || upstream_write) && wait_word;
            if (pick && !wait_word) servicing <= 1;
            if (returned) servicing <= 0;
            if (upstream_read && !upstream_wait) outstanding <= 1;
            if (upstream_return) outstanding <= 0;
        end
    end
endmodule
