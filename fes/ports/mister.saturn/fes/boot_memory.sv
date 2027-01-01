// SPDX-License-Identifier: GPL-3.0-or-later
// Independent FES primary bus target. References: SH7604 hardware manual,
// address spaces and byte ordering; Saturn system memory map; DE25
// fes.mister-shell DDRAM interface, single-beat transactions. One clock.
//
// The physical byte order in the grant matches the file. The SH-facing
// longword has the lowest-addressed byte at the most significant end.
// Host reset and processor reset are distinct: uploading must run with
// the processor stopped, and a warm reset must retain its uploaded BIOS.
module fes_saturn_boot_memory (
    input  wire clk, reset,
    input  wire download, upload_write,
    input  wire [26:0] upload_address,
    input  wire [15:0] upload_data,
    output wire upload_wait,
    output reg loaded, invalid_image,
    input  wire valid, wr,
    input  wire [31:0] addr, wdata,
    input  wire [3:0] lanes,
    output wire selected, ready,
    output wire [31:0] rdata,
    output wire ram_read, ram_write,
    output wire [28:0] ram_address,
    output wire [63:0] ram_wdata,
    output wire [7:0] ram_mask,
    input  wire ram_wait, ram_return,
    input  wire [63:0] ram_rdata
);
    // Keep requests separate for the two work banks. Only P0 and P1
    // are storage aliases. Internal cache arrays and I/O must never alias
    // a low ROM address just because their low address bits happen to fit.
    wire external_area = !addr[31] && !addr[30];
    wire rom = addr[28:19] == 0;
    // Internal backup memory uses the odd bytes of a 64 KiB aperture.
    wire backup = addr[28:16]==13'h0018;
    reg backup_read;
    wire low = addr[28:20] == 9'h002;
    wire high_ram = addr[28:20] == 9'h060;
    // Saturn VDP1 User Manual ch. 2 and VDP2 User Manual memory map.
    // These are CPU-visible storage targets, not drawing or scanout units.
    wire patterns = addr[28:19] == 10'h0b8; // 05c00000..05c7ffff
    wire frame = addr[28:18] == 11'h172;    // 05c80000..05cbffff
    wire planes = addr[28:19] == 10'h0bc;   // 05e00000..05e7ffff
    wire palette = addr[28:12] == 17'h05f00;
    // SCSP 4 Mbit sound RAM, separate from both display banks.
    wire sound_ram = addr[28:19] == 10'h0b4;
    wire video = patterns || frame || planes || palette;
    assign selected = valid && external_area && |lanes &&
                      ((rom && !wr) || backup || low || high_ram || sound_ram || video);

    // All offsets are physical 64-bit words. Frame is the CPU's drawing
    // bank at reset. Keep the second bank free for the VDP1 swap circuit.
    wire [19:0] mapped_word = rom ? {4'd0,addr[18:3]} :
                         backup ? {7'h58,addr[15:3]} :
                         low ? {3'd1,addr[19:3]} :
                         high_ram ? {3'd2,addr[19:3]} :
                         sound_ram ? {4'd10,addr[18:3]} :
                         patterns ? {4'd6,addr[18:3]} :
                         frame ? {5'd14,addr[17:3]} :
                         planes ? {4'd8,addr[18:3]} : {11'h480,addr[11:3]};
    reg [19:0] length;
    reg receiving;
    reg [15:0] pair;
    reg sending;
    reg outstanding;
    reg high_word;
    wire accept = loaded && selected && !outstanding && !sending && !download && !reset;
    wire transferring = download || receiving || sending;
    assign upload_wait = sending || outstanding;
    localparam [28:0] WINDOW = 29'h06000000; // 0x30000000 in 64-bit words
    wire [19:0] word_offset = transferring ? {3'd0,length[19:3]} : mapped_word;
    assign ram_address = WINDOW + {9'd0,word_offset};
    wire [31:0] swapped = {wdata[7:0],wdata[15:8],wdata[23:16],wdata[31:24]};
    wire [3:0] mask = backup ? {lanes[0],1'b0,lanes[2],1'b0} : {lanes[0],lanes[1],lanes[2],lanes[3]};
    assign ram_wdata = sending ? {4{pair}} : {2{swapped}};
    assign ram_mask = sending ? (8'h03 << {length[2:1],1'b0}) :
                       addr[2] ? {mask,4'b0} : {4'b0,mask};
    assign ram_read = accept && !wr;
    assign ram_write = !reset && (sending || (accept && wr));
    wire [31:0] data = high_word ? ram_rdata[63:32] : ram_rdata[31:0];
    assign rdata = backup_read ? {8'hff,data[15:8],8'hff,data[31:24]} : {data[7:0],data[15:8],data[23:16],data[31:24]};
    assign ready = !reset && ((accept && wr && !ram_wait) || (outstanding && ram_return));

    always @(posedge clk) begin
        if (reset) begin
            loaded <= 0;
            invalid_image <= 0;
            receiving <= 0;
            sending <= 0;
            outstanding <= 0;
            length <= 0;
            high_word <= 0;
            pair <= 0;
        end else begin
            if (ram_read && !ram_wait) begin
                outstanding <= 1;
                high_word <= addr[2];
                backup_read <= backup;
            end
            if (ram_return) outstanding <= 0;

            if (download && !receiving) begin
                receiving <= 1;
                length <= 0;
                loaded <= 0;
                invalid_image <= 0;
            end
            if (upload_write && download) begin
                if (upload_wait || upload_address != (receiving ? {7'd0,length} : 27'd0) ||
                    (receiving && length >= 20'h80000)) begin
                    invalid_image <= 1;
                end else if (!receiving || !invalid_image) begin
                    pair <= upload_data;
                    sending <= 1;
                end
            end
            if (sending && !ram_wait) begin
                sending <= 0;
                length <= length + 2;
            end
            if (receiving && !download && !sending && !outstanding) begin
                receiving <= 0;
                loaded <= !invalid_image && length == 20'h80000;
                if (length != 20'h80000) invalid_image <= 1;
            end
        end
    end
endmodule
