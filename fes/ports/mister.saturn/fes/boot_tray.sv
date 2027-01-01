// SPDX-License-Identifier: GPL-3.0-or-later
// Drive-side backend for the independent Saturn control plane.
// A closed drive without a disc: Sega ST-162, drive status (07h),
// invalid position fields. No sector responses or authentication.
// Command and response numbering follows the Sega Saturn CD block interface.
module fes_saturn_empty_tray (
    input wire request,
    input wire [63:0] parameters,
    output wire complete,
    output wire [63:0] result, report,
    output wire [15:0] events
);
    wire [7:0] command = parameters[63:56];
    wire status = command == 0;
    wire info = command == 1;
    // ST-162 section 8.6: stop file access also signals EFLS with no media.
    wire stop_file = command == 8'h75;
    // ST-162 section 1.10: no active transfer, so the 24-bit
    // count is invalid (all ones). No sector event is generated.
    wire data_end = command == 8'h06;
    // ST-162 section 7.8. The initial result is normal completion.
    // A drive with no sector path never starts a copy or move.
    wire copy_status = command == 8'h67;
    // ST-162 sections 5.9 and 6.1. A zero flag clears one of 24
    // partitions. Otherwise the mask selects groups of selector state.
    // All partitions are already empty and no selector has been rerouted.
    wire [7:0] flags = parameters[55:48];
    wire [7:0] partition = parameters[31:24];
    wire clear_partition = command==8'h48 && flags[1:0]==0 &&
                           (|flags[7:2] || partition<24);
    // ST-162 section 7.1. Only the power-up 2048-byte size is
    // supported for both directions. No sector data becomes ready.
    wire default_size = command==8'h60 && parameters[55:40]==16'd0;
    assign complete = request && (status || info || stop_file || data_end ||
                                  copy_status || clear_partition || default_size);
    // Standalone controller revision 2, no extension cartridge. Absent
    // media has neither a valid track number nor a valid frame address.
    assign report = {16'h07ff,48'hffffffffffff};
    assign result = info ? {16'h0700,16'h0002,16'h0000,16'h0000} :
                    copy_status ? {16'h0700,48'd0} : report;
    assign events = request && stop_file ? 16'h0200 :
                    request && (clear_partition || default_size) ? 16'h0040 : 16'h0000;
endmodule
