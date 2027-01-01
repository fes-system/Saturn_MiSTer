// SPDX-License-Identifier: GPL-3.0-or-later
// SCSP control aperture (Sega ST-077-R2 ch. 4). The SH-2 and the
// MC68EC000 see the same register file. Stopping the sound CPU does not
// reset the SCSP. The effect engine shares its live register banks.
module fes_saturn_boot_sound (
    input wire clk, reset, valid, wr,
    input wire [31:0] addr, wdata,
    input wire [3:0] lanes,
    output wire selected, ready,
    output wire [31:0] rdata,
    output reg [15:0] control, ring,
    input wire mix_start, send,
    input wire [3:0] send_number,
    input wire [19:0] contribution,
    output wire effect_active, effect_fault, effect_request, effect_store,
    output wire [17:0] effect_address,
    output wire [15:0] effect_data,
    input wire effect_ready,
    input wire [15:0] effect_reply,
    output wire signed [21:0] effect_left, effect_right,
    output reg [4:0] monitor,
    input wire [3:0] position,
    output reg [31:0] keys,
    input wire slot_read,
    input wire [4:0] slot_address,
    output reg slot_valid,
    output wire [191:0] slot_data,
    input wire fm_step,
    input wire [15:0] fm_sample, modulation,
    output wire fm_busy,
    output wire signed [10:0] displacement,
    input wire request, store, sample,
    input wire [15:0] ext_left, ext_right,
    input wire [11:1] offset,
    input wire [15:0] value,
    input wire [1:0] mask,
    output wire done, decoded,
    output wire [15:0] result,
    output wire [2:0] level,
    output wire main_irq
);
    // Word indices are local byte addresses divided by four. Keep
    // reserved slot words, the hole above MADRS, and absent devices out.
    function automatic array_word(input [11:2] a);
        array_word = (a[11:10]==0 && a[4:2]<6) ||
                     a[11:7]==5'h0c ||                       // sound stack
                     (a>=10'h1c0 && a<10'h1f0) ||            // COEF, MADRS
                     (a>=10'h200 && a<10'h3b8);              // program, TEMP, MEMS, MIXS, EFREG
    endfunction
    function automatic timers(input [11:2] a);
        timers = a>=10'h106 && a<=10'h10b;
    endfunction
    // ST-077 figs 4.1 and 4.5. The DSP aperture spans 1010 words.
    // The 32 words between MADRS and program RAM have no register
    // attached. Sequential clearing stores do not modify either bank.
    // Do not infer a read value for these reserved addresses.
    // Fig. 4.2 and table 4.3. Each slot is spaced by 32 bytes but
    // only its first 12 words hold settings. The remaining strobes in
    // a slot clear do not reach the following slot or common registers.
    function automatic padding(input [11:2] a);
        padding = a[11:6]==6'h1f || (a[11:10]==0 && a[4:2]>=6);
    endfunction
    wire pair = !addr[1] && lanes==15;
    wire half = lanes==(addr[1] ? 4'b0011 : 4'b1100);
    wire single = lanes==(4'b1000 >> addr[1:0]);
    wire common = addr[11:2]==10'h100;
    wire monitor_access = addr[11:1]==11'h204 && !pair;
    wire bank = array_word(addr[11:2]);
    localparam [9:0] EXTS = 10'h3b8;
    wire host_input = addr[11:2]==EXTS && !wr;
    assign selected = valid && !reset && addr[31:30]==0 && addr[28:12]==17'h05b00 &&
                      (common || monitor_access || bank || host_input ||
                       timers(addr[11:2]) || (wr && padding(addr[11:2]))) &&
                      (single || (!addr[0] && (pair || half)));

    // SH-2 has priority on an issue collision. A returning synchronous
    // read has already latched the word and cannot lose its response.
    wire sound_common = offset[11:2]==10'h100;
    wire sound_bank = array_word(offset[11:2]);
    assign decoded = sound_common || sound_bank || offset==11'h204 || timers(offset[11:2]) ||
                     (store ? padding(offset[11:2]) : offset[11:2]==EXTS);
    reg host_read, reading;
    wire grant = request && !reset && !selected && !reading && decoded;
    wire [11:2] index = grant ? offset[11:2] : addr[11:2];
    wire [3:0] strobes = grant ? (offset[1] ? {2'd0,mask} : {mask,2'd0}) : lanes;
    wire [31:0] payload = grant ? {value,value} : wdata;
    wire writing = (grant && store) || (selected && wr);
    wire stack = index[11:7]==5'h0c;
    wire bank_write = writing && array_word(index) && !stack;
    reg stack_read;
    wire [31:0] stack_value;
    fes_saturn_boot_fm modulator (
        .clk, .reset, .index(index[6:2]),
        .write(writing && stack ? strobes : 4'd0), .payload, .result(stack_value),
        .configure(bank_write && index[11:10]==0 && index[4:2]==3 && strobes[3]),
        .number(index[9:5]), .inhibit(payload[25]), .step(fm_step), .signal_in(fm_sample),
        .modulation, .busy(fm_busy), .displacement
    );
    // Both CPUs retain priority over the sample sequencer. A granted
    // slot read uses the RAM output in the next cycle, like a CPU read.
    wire slot_grant = !reset && slot_read && !selected && !grant;
    wire [4:0] row = slot_grant ? slot_address : index[9:5];
    wire config_word = index[11:10]==0;
    reg config_read;
    reg [2:0] column;
    reg [31:0] keyed;
    wire [31:0] key_mask = 32'd1 << index[9:5];
    wire [31:0] next_keys = payload[27] ? keyed | key_mask : keyed & ~key_mask;
    wire slot_start = index[11:10]==0 && index[4:2]==0;
    always @(posedge clk) begin
        slot_valid <= slot_grant;
        stack_read <= stack && !slot_grant;
        config_read <= config_word;
        column <= index[4:2];
        if (reset) begin
            keys <= 0;
            keyed <= 0;
        end else if (bank_write && slot_start && strobes[3]) begin
            // KYONEX commits every staged KYONB in one operation,
            // including the new bit in the write that triggered it.
            keyed <= next_keys;
            if (payload[28]) keys <= next_keys;
        end
    end
    always @(posedge clk) begin
        host_read <= selected && bank && !wr && !host_read;
        reading <= grant && !store && sound_bank;
    end
    assign ready = selected && (wr || !bank || host_read);
    assign done = !reset && (reading || (grant && (store || !sound_bank)));
    wire [31:0] dsp_data;
    wire [31:0] settings = stack_read ? stack_value :
                           config_read ? slot_data[column*32+:32] : dsp_data;
    // Figures 4.5-4.7. COEF uses bits 15:3 of each halfword. TEMP,
    // MEMS and MIXS store their low part first, then the upper 16 bits.
    // EFREG uses whole halfwords. EXTS has a separate read port.
    wire [31:0] masked = slot_start ? payload & 32'hefffffff :
                         index[11:7]==5'h0e ? payload & 32'hfff8fff8 :
                         index>=10'h300 && index<10'h3a0 ? payload & 32'h00ffffff :
                         index[11:6]==6'h3a ? payload & 32'h000fffff : payload;
    // Bank the 24 bytes of each slot by column. A CPU write only touches
    // its addressed bytes. The mixer gets a coherent whole slot in one
    // read, leaving most of each sample interval available to fetch PCM.
    for (genvar c=0;c<6;c++) begin : config_columns
        for (genvar lane=0;lane<4;lane++) begin : octets
            (* ramstyle = "MLAB" *) reg [7:0] cells [0:31];
            reg [7:0] q;
            assign slot_data[c*32+lane*8+:8] = q;
            always @(posedge clk) begin
                q <= cells[row];
                if (bank_write && config_word && index[4:2]==c && strobes[lane])
                    cells[index[9:5]] <= masked[lane*8+:8];
            end
        end
    end
    fes_saturn_boot_effect effects (
        .clk, .reset, .start(mix_start), .ring(ring[8:0]), .index,
        .enable(bank_write ? strobes : 4'd0), .data(masked), .host_data(dsp_data),
        .send, .bus_number(send_number), .contribution,
        .active(effect_active), .fault(effect_fault), .left(effect_left), .right(effect_right),
        .request(effect_request), .store(effect_store), .location(effect_address), .payload(effect_data),
        .ready(effect_ready), .result(effect_reply)
    );
    always @(posedge clk) begin
        if (reset) begin
            control <= 0;
            ring <= 0;
            monitor <= 0;
        end else if (writing && index==10'h102 && strobes[3]) begin
            // MSLC selects one of 32 voices, CA reports 4K-sample units.
            monitor <= payload[31:27];
        end else if (writing && index==10'h100) begin
            if (strobes[3]) control[15:8] <= payload[31:24] & 8'h03;
            if (strobes[2]) control[7:0] <= payload[23:16] & 8'h0f;
            if (strobes[1]) ring[15:8] <= payload[15:8] & 8'h01;
            if (strobes[0]) ring[7:0] <= payload[7:0];
        end
    end

    // Tables 4.36 to 4.38. The 44.1 kHz sample event drives each
    // independently prescaled timer. Reloading a counter restarts it.
    wire [2:0] fired;
    for (genvar n=0;n<3;n=n+1) begin : timer
        reg [2:0] prescale;
        reg [6:0] phase;
        reg [7:0] count;
        localparam [9:0] WORD = n==2 ? 10'h107 : 10'h106;
        wire [15:0] setting = n==1 ? payload[15:0] : payload[31:16];
        wire [1:0] bytes = n==1 ? strobes[1:0] : strobes[3:2];
        wire load = writing && index==WORD;
        wire increment = sample && phase==0 && count!=255;
        assign fired[n] = increment && count==254 && !(load && |bytes);
        always @(posedge clk) begin
            if (reset) begin
                count <= 255;
                phase <= 0;
                prescale <= 0;
            end else if (load && |bytes) begin
                if (bytes[1]) prescale <= setting[10:8];
                if (bytes[0]) count <= setting[7:0];
                phase <= (7'd1 << (bytes[1] ? setting[10:8] : prescale))-1'b1;
            end else if (sample && count!=255) begin
                if (increment) begin
                    count <= count+1'b1;
                    phase <= (7'd1 << prescale)-1'b1;
                end else phase <= phase-1'b1;
            end
        end
    end

    reg [10:0] sound_enable, sound_pending, main_enable, main_pending;
    reg [7:0] bit0, bit1, bit2;
    wire [10:0] hw = {sample,1'b0,fired,6'd0};
    wire [10:0] high = payload[26:16] & {{3{strobes[3]}},{8{strobes[2]}}};
    wire [10:0] low = payload[10:0] & {{3{strobes[1]}},{8{strobes[0]}}};
    wire [10:0] manual = 11'h020;
    wire [10:0] add_sound = writing && index==10'h108 ? high & manual : 11'd0;
    wire [10:0] add_main = writing && index==10'h10b ? high & manual : 11'd0;
    wire [10:0] clear_sound = writing && index==10'h108 ? low : 11'd0;
    wire [10:0] clear_main = writing && index==10'h10b ? low : 11'd0;
    always @(posedge clk) begin
        if (reset) begin
            sound_enable <= 0;
            sound_pending <= 0;
            main_enable <= 0;
            main_pending <= 0;
            bit0 <= 0;
            bit1 <= 0;
            bit2 <= 0;
        end else begin
            sound_pending <= (sound_pending & ~clear_sound) | hw | add_sound;
            main_pending <= (main_pending & ~clear_main) | hw | add_main;
            if (writing) begin
                if (index==10'h107) begin
                    if (strobes[1]) sound_enable[10:8] <= payload[10:8];
                    if (strobes[0]) sound_enable[7:0] <= payload[7:0];
                end
                if (index==10'h109) begin
                    if (strobes[2]) bit0 <= payload[23:16];
                    if (strobes[0]) bit1 <= payload[7:0];
                end
                if (index==10'h10a) begin
                    if (strobes[2]) bit2 <= payload[23:16];
                    if (strobes[1]) main_enable[10:8] <= payload[10:8];
                    if (strobes[0]) main_enable[7:0] <= payload[7:0];
                end
            end
        end
    end
    wire [10:0] enabled = sound_enable & sound_pending;
    assign main_irq = |(main_enable & main_pending);
    wire [2:0] manual_level = enabled[5] ? {bit2[5],bit1[5],bit0[5]} : 0;
    wire [2:0] timer_level = enabled[6] ? {bit2[6],bit1[6],bit0[6]} : 0;
    wire [2:0] group_level = |enabled[10:7] ? {bit2[7],bit1[7],bit0[7]} : 0;
    wire [2:0] best = manual_level>timer_level ? manual_level : timer_level;
    assign level = best>group_level ? best : group_level;

    // Revised SCSP User's Manual, section 5. EXTS holds the external
    // stereo digital input. Both channels are sampled together at 1Fs.
    reg [31:0] external_sample;
    always @(posedge clk) begin
        if (reset) external_sample <= 0;
        else if (sample) external_sample <= {ext_left,ext_right};
    end

    // Timer count and interrupt reset fields are write-only.
    reg [31:0] live;
    always @* begin
        case (index)
            10'h100: live = {control,ring};
            10'h102: live = {5'd0,position,23'd0};
            10'h107: live = {21'b0,sound_enable};
            10'h108: live = {5'b0,sound_pending,16'b0};
            10'h109: live = {8'b0,bit0,8'b0,bit1};
            10'h10a: live = {8'b0,bit2,5'b0,main_enable};
            10'h10b: live = {5'b0,main_pending,16'b0};
            EXTS: live = external_sample;
            default: live = 0;
        endcase
    end
    assign rdata = bank ? settings : live;
    wire [31:0] reply = sound_bank ? settings : live;
    assign result = offset[1] ? reply[15:0] : reply[31:16];
endmodule
