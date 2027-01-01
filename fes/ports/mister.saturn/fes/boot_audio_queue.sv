// SPDX-License-Identifier: GPL-3.0-or-later
// Present one coherent stereo pair on each 44.1 kHz tick. Three samples
// of latency absorb short DDR stalls. Every tick orders exactly one mix,
// even when the previous calculation runs across a sample boundary.
module fes_saturn_boot_audio_queue (
    input wire clk, reset, tick, busy,
    input wire signed [15:0] mixed_left, mixed_right,
    output wire start,
    output reg signed [15:0] left, right,
    output reg late
);
    (* ramstyle = "logic" *) reg [31:0] pairs [0:3];
    reg [1:0] head, tail, primed;
    reg [2:0] used, due;
    reg previous;
    wire finish = previous && !busy;
    wire deliver = tick && &primed;
    wire push = finish && (used<4 || deliver);
    wire pop = deliver && (used!=0 || finish);
    assign start = !reset && !busy && (tick || due!=0);
    always @(posedge clk) begin
        if (reset) begin
            head <= 0;
            tail <= 0;
            primed <= 0;
            used <= 0;
            due <= 0;
            previous <= 0;
            late <= 0;
            left <= 0;
            right <= 0;
        end else begin
            previous <= busy;
            if (tick && !(&primed)) primed <= primed+1'b1;
            if (tick && !start) begin
                if (&due) late <= 1;
                else due <= due+1'b1;
            end else if (!tick && start) due <= due-1'b1;
            if ((finish && !push) || (deliver && !pop)) late <= 1;
            if (push) begin
                pairs[tail] <= {mixed_left,mixed_right};
                tail <= tail+1'b1;
            end
            if (pop) begin
                {left,right} <= used==0 ? {mixed_left,mixed_right} : pairs[head];
                head <= head+1'b1;
            end
            if (push && !pop) used <= used+1'b1;
            else if (!push && pop) used <= used-1'b1;
        end
    end
endmodule
