// SPDX-License-Identifier: GPL-3.0-or-later
// Independent PCM path for the SCSP register file (ST-077-R2 ch. 4).
// The sequencer shares one mixer and a memory client among the 32 slots.
// Per-voice phase is Q16.18, so even OCT=-8 retains every pitch bit.
// Envelope slopes are estimates. There is no LFO. Dry and effect
// sends are independent. Sum the returns before master attenuation.
module fes_saturn_boot_voice (
    input wire clk, reset, sample,
    input wire [3:0] master,
    input wire effect_active,
    input wire signed [21:0] effect_left, effect_right,
    output wire send,
    output reg [3:0] send_number,
    output wire [19:0] contribution,
    input wire [31:0] keys,
    input wire [4:0] monitor,
    output wire [3:0] position,
    output wire slot_read,
    output wire [4:0] slot_address,
    input wire slot_valid,
    input wire [191:0] slot_data,
    output wire fm_step,
    output wire [15:0] fm_sample,
    output reg [15:0] modulation,
    input wire fm_busy,
    input wire signed [10:0] displacement,
    output wire fetch,
    output wire [18:0] byte_address,
    input wire ready,
    input wire [15:0] value,
    output reg signed [15:0] left, right,
    output reg overrun,
    output wire active
);
    localparam [3:0] IDLE=0, SELECT=1, WORDS=2, PREPARE=3, PCM=4,
                     LEVEL=5, MIX=6, FOLD=7, SAVE=8, FINISH=9, PAN=10;
    localparam [1:0] ATTACK=0, DECAY1=1, DECAY2=2, RELEASE=3;
    reg [3:0] state;
    reg [4:0] slot;
    reg [31:0] enabled, starts, last_keys, triggers, live;
    (* ramstyle = "MLAB" *) reg [3:0] block [0:31];
    (* ramstyle = "MLAB" *) reg [33:0] cursor [0:31];
    (* ramstyle = "MLAB" *) reg [21:0] envelope [0:31];
    (* ramstyle = "MLAB" *) reg [1:0] segment [0:31];
    (* ramstyle = "MLAB" *) reg reverse [0:31];
    reg [33:0] phase;
    reg [21:0] env;
    reg [1:0] part;
    reg backwards, playing;
    reg [15:0] flags, begin_loop, end_loop, rates, release_control;
    reg [18:0] base;
    reg [8:0] volume;
    reg [3:0] octave;
    reg [9:0] fine;
    reg [2:0] direct_send;
    reg [2:0] input_level;
    reg [4:0] pan;
    reg signed [15:0] pcm, dry_l, dry_r, stack_out;
    reg signed [21:0] sum_l, sum_r;
    reg [3:0] gain;
    assign active = state!=IDLE;
    assign position = live[monitor] ? block[monitor] : 4'd0;
    assign fetch = state==PCM;
    wire skip = !starts[slot] && !live[slot];
    assign slot_read = (state==SELECT && !skip) || (state==WORDS && !slot_valid);
    assign slot_address = slot;
    assign fm_step = !reset && (state==SAVE || (state==SELECT && skip)) && !fm_busy;
    assign fm_sample = state==SAVE ? stack_out : 16'd0;
    assign send = state==SAVE && fm_step && input_level!=0;
    wire signed [19:0] full_level = {stack_out,4'd0};
    assign contribution = full_level >>> ~input_level;
    wire [15:0] offset = phase[33:18];
    wire eight = flags[4];
    reg [18:0] modulated;
    assign byte_address = eight ? base+modulated : {base[18:1]+modulated[17:0],1'b0};
    wire [7:0] octet = byte_address[0] ? value[7:0] : value[15:8];
    wire [15:0] source = eight ? {octet,8'd0} : value;
    wire [15:0] signed_sample = source ^ {flags[10],{15{flags[9]}}};
    wire [1:0] mode = flags[6:5];
    wire looped = mode!=0 && begin_loop<end_loop;
    wire [25:0] step = {15'd0,1'b1,fine} << {~octave[3],octave[2:0]};
    wire [34:0] advance = {1'b0,phase}+{9'd0,step};
    wire [34:0] low_bound = {1'b0,begin_loop,18'd0};
    wire [34:0] high_bound = {1'b0,end_loop,18'd0};
    wire [34:0] span = high_bound-low_bound;
    wire [34:0] delta = {9'd0,step};
    reg [34:0] folded;
    reg descending;
    wire turn = mode==2 && !backwards && advance>=low_bound;
    wire [34:0] distance = {1'b0,phase}-low_bound;
    // A caller can commit several changes between sample clocks, including
    // an off/on pair on the same slot. Do not lose that new attack.
    wire [31:0] rising = keys & ~last_keys;
    wire begin_frame = sample && state==IDLE;
    always @(posedge clk) begin
        if (reset) begin
            last_keys <= 0;
            triggers <= 0;
        end else begin
            last_keys <= keys;
            triggers <= begin_frame ? 0 : (triggers | rising) & keys;
        end
    end

    // Attenuation increases toward silence. Keep fractional changes for
    // slow releases, and apply key-rate scaling only when requested.
    wire [4:0] rate = part==ATTACK ? rates[4:0] : part==DECAY1 ? rates[10:6] :
                      part==DECAY2 ? rates[15:11] : release_control[4:0];
    wire [3:0] scale = release_control[13:10];
    wire signed [7:0] scaled = $signed({2'd0,rate,1'b0}) +
        (scale==15 ? 8'sd0 : $signed({3'd0,scale,fine[9]}) + $signed({{4{octave[3]}},octave}));
    wire [5:0] speed = rate==0 || scaled<0 ? 6'd0 : scaled>63 ? 6'd63 : scaled[5:0];
    wire [20:0] slope = {18'd0,1'b1,speed[1:0]} << speed[5:2];
    wire [21:0] change = speed==0 ? 22'd0 : part==ATTACK ?
                          {slope,1'b0} : {4'd0,slope[20:3]}+1'b1;
    wire [22:0] decay = {1'b0,env}+{1'b0,change};
    wire attack_done = speed>=62 || env<=change;
    wire linked = release_control[14];
    wire hold_level = part==ATTACK && rates[5];
    wire bypass = volume[8];
    wire [9:0] attenuation = bypass ? 10'd0 :
                              {2'd0,volume[7:0]} + (hold_level ? 10'd0 : {2'd0,env[21:14]});
    wire [9:0] dry_loss = {3'd0,~direct_send,4'd0};
    wire [9:0] pan_loss = {3'd0,pan[3:0],3'd0};
    wire [9:0] loss_l = dry_loss + (pan[4] ? 10'd0 : pan_loss);
    wire [9:0] loss_r = dry_loss + (pan[4] ? pan_loss : 10'd0);
    // 2^(-n/16) in Q1.15. A TL change of 16 halves the amplitude.
    function automatic [15:0] fraction(input [3:0] n);
        case (n)
            0: fraction=32768; 1: fraction=31379; 2: fraction=30048; 3: fraction=28774;
            4: fraction=27554; 5: fraction=26386; 6: fraction=25268; 7: fraction=24196;
            8: fraction=23170; 9: fraction=22188; 10: fraction=21247; 11: fraction=20347;
            12: fraction=19484; 13: fraction=18658; 14: fraction=17867;
            default: fraction=17109;
        endcase
    endfunction
    function automatic signed [15:0] attenuate(
        input signed [15:0] x, input [9:0] loss, input mute
    );
        reg signed [32:0] product;
        reg signed [15:0] half;
        begin
            product = x*$signed({1'b0,fraction(loss[3:0])});
            half = product[30:15];
            attenuate = mute || loss>=256 ? 16'sd0 : half >>> loss[7:4];
        end
    endfunction
    function automatic signed [15:0] clip(input signed [21:0] x);
        clip = x>32767 ? 16'sh7fff : x< -32768 ? 16'sh8000 : x[15:0];
    endfunction
    wire [9:0] master_loss = {3'd0,~gain,3'd0};

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            live <= 0;
            slot <= 0;
            left <= 0;
            right <= 0;
            overrun <= 0;
        end else begin
            if (sample && active) overrun <= 1;
            case (state)
                IDLE: if (sample) begin
                    enabled <= keys;
                    starts <= (triggers | rising) & keys;
                    slot <= 0;
                    gain <= master;
                    sum_l <= 0;
                    sum_r <= 0;
                    state <= SELECT;
                end
                SELECT: begin
                    if (!skip) begin
                        phase <= starts[slot] ? 0 : cursor[slot];
                        backwards <= !starts[slot] && reverse[slot];
                        env <= starts[slot] ? 22'h3fffff : envelope[slot];
                        part <= starts[slot] ? ATTACK : !enabled[slot] ? RELEASE : segment[slot];
                        state <= WORDS;
                    end else if (!fm_busy) begin
                        slot <= slot+1'b1;
                        if (&slot) state <= FINISH;
                    end
                end
                WORDS: if (slot_valid) begin
                    flags <= slot_data[31:16];
                    base <= slot_data[18:0];
                    {begin_loop,end_loop} <= slot_data[63:32];
                    {rates,release_control} <= slot_data[95:64];
                    {volume,modulation} <= slot_data[120:96];
                    octave <= slot_data[158:155];
                    fine <= slot_data[153:144];
                    {direct_send,pan} <= slot_data[175:168];
                    {send_number,input_level} <= slot_data[182:176];
                    state <= PREPARE;
                end
                PREPARE: begin
                    playing <= 1;
                    pcm <= 0;
                    stack_out <= 0;
                    modulated <= {3'd0,offset}+{{8{displacement[10]}},displacement};
                    // A release can be interrupted by a fresh key-on.
                    if (part==ATTACK) begin
                        env <= attack_done ? 0 : env-change;
                        if (linked ? advance>=low_bound : attack_done) part <= DECAY1;
                    end else begin
                        env <= decay[22] ? 22'h3fffff : decay[21:0];
                        if (part==DECAY1 && decay[21:17]>=release_control[9:5]) part <= DECAY2;
                    end
                    if (end_loop==0 || offset>end_loop ||
                        (part==RELEASE && (bypass || decay[22] || &decay[21:12]))) begin
                        playing <= 0;
                        state <= SAVE;
                    end else if (flags[8:7]!=0)
                        state <= LEVEL;
                    else state <= PCM;
                end
                PCM: if (ready) begin
                    pcm <= signed_sample;
                    state <= LEVEL;
                end
                LEVEL: begin
                    stack_out <= attenuate(pcm,attenuation,1'b0);
                    state <= PAN;
                end
                PAN: begin
                    dry_l <= attenuate(stack_out,loss_l,pan==15 || direct_send==0);
                    dry_r <= attenuate(stack_out,loss_r,pan==31 || direct_send==0);
                    state <= MIX;
                end
                MIX: begin
                    sum_l <= sum_l+{{6{dry_l[15]}},dry_l};
                    sum_r <= sum_r+{{6{dry_r[15]}},dry_r};
                    state <= SAVE;
                    if (!looped && advance>=high_bound) playing <= 0;
                    else if (looped && (backwards || turn)) begin
                        if (turn || delta>distance) begin
                            folded <= turn ? advance-low_bound : delta-distance;
                            descending <= turn || mode==2;
                            state <= FOLD;
                        end else phase <= phase-{8'd0,step};
                    end else if (looped && advance>=high_bound) begin
                        folded <= advance-high_bound;
                        descending <= mode==3;
                        state <= FOLD;
                    end else phase <= advance[33:0];
                end
                // Preserve fractional phase across a wrap and across either
                // end of a reflected loop. Retain the endpoint sample when
                // reversing direction. Very short loops can cross twice.
                FOLD: begin
                    if (folded>=span) begin
                        folded <= folded-span;
                        if (mode==3) descending <= !descending;
                    end else begin
                        phase <= descending ? high_bound[33:0]-folded[33:0] :
                                              low_bound[33:0]+folded[33:0];
                        backwards <= descending;
                        state <= SAVE;
                    end
                end
                SAVE: if (!fm_busy) begin
                    live[slot] <= playing;
                    cursor[slot] <= phase;
                    block[slot] <= phase[33:30];
                    segment[slot] <= part;
                    envelope[slot] <= env;
                    reverse[slot] <= backwards;
                    slot <= slot+1'b1;
                    state <= &slot ? FINISH : SELECT;
                end
                FINISH: if (!effect_active) begin
                    left <= attenuate(clip(sum_l+effect_left),master_loss,gain==0);
                    right <= attenuate(clip(sum_r+effect_right),master_loss,gain==0);
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
