// SPDX-License-Identifier: GPL-3.0-or-later
// Independent FES port of the Saturn VDP1 programmer's register interface.
// Sega VDP1 User Manual 2.2: 16-bit registers on the SCU's big-endian bus.
// This block cannot finish a drawing by itself. Completion and both pointers
// must come from a command processor.
module fes_saturn_boot_vdp1 (
    input wire clk, reset, valid, wr,
    input wire [31:0] addr, wdata,
    input wire [3:0] lanes,
    input wire change_buffer, end_of_list,
    input wire [15:0] current_pointer,
    output wire selected,
    output wire [31:0] rdata,
    output wire start_draw, abort_draw,
    output reg [15:0] video_mode, frame_control, erase_data, erase_start, erase_end
);
    wire [3:0] number = addr[4:1];
    wire [15:0] d = addr[1] ? wdata[15:0] : wdata[31:16];
    wire word_access = !addr[0] && lanes==(addr[1] ? 4'b0011 : 4'b1100);
    wire aperture = addr[31:30]==0 && addr[28:5]==24'h2e8000;
    assign selected = valid && !reset && aperture && word_access &&
                      (wr ? number<=6 : number>=8 && number<=11);
    wire write = selected && wr;
    reg [1:0] trigger, finished;
    reg [15:0] last_pointer;
    wire [15:0] mode = {4'h0,4'h1,1'b0,trigger[1],frame_control[4],
                        frame_control[3],video_mode[3:0]};
    wire [15:0] value = number==8 ? {14'b0,finished} :
                        number==9 ? last_pointer : number==10 ? current_pointer : mode;
    assign rdata = addr[1] ? {16'd0,value} : {value,16'd0};
    assign start_draw = (write && number==2 && d[1:0]==1) || (change_buffer && trigger==2);
    assign abort_draw = write && number==6;

    always @(posedge clk) begin
        if (reset) begin
            video_mode <= 0;
            frame_control <= 0;
            trigger <= 0;
            erase_data <= 0;
            erase_start <= 0;
            erase_end <= 0;
            last_pointer <= 0;
            finished <= 0;
        end else begin
            if (write) case (number)
                0: video_mode <= d;
                1: frame_control <= d;
                2: trigger <= d[1:0];
                3: erase_data <= d;
                4: erase_start <= d;
                5: erase_end <= d;
                default: ;
            endcase
            if (end_of_list) finished[1] <= 1;
            if (change_buffer) begin
                last_pointer <= current_pointer;
                finished <= {1'b0,finished[1] || end_of_list};
            end
        end
    end
endmodule
