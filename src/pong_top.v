// pong_top.v - board I/O layer for the Altera DE1.
// Modules: pong_top (top level), vga_sync, seg7_decoder

// ======================================================================
// ====== pong_top ======
// ======================================================================

// Top level for the Altera DE1 (Cyclone II EP2C20F484C7).
//
// Controls
//   KEY3 / KEY2 : P1 (left, blue) up / down
//   KEY1 / KEY0 : P2 (right, orange) up / down   (ignored in 1P mode)
//   SW0         : run (up) / pause (down); flipping it up also starts a match
//   SW1         : 1 = 1 player vs CPU, 0 = 2 players
//   SW2         : power-ups on
//   SW4..SW3    : CPU difficulty (00 easy .. 11 hard)
//   SW9         : reset
// Outputs
//   VGA         : 640x480 @ 60 Hz
//   HEX3..HEX2  : P1 score, HEX1..HEX0 : P2 score
//   LEDR[2:0]   : P1 effects {slow, shrink, big}, LEDR[9] : fast ball
//   LEDG[2:0]   : P2 effects {slow, shrink, big}
//   LEDG[6:4]   : game state (debug), LEDG[7] : SW0 run
module pong_top (
    input  wire       CLOCK_50,
    input  wire [3:0] KEY,          // active low
    input  wire [9:0] SW,
    output reg        VGA_HS,
    output reg        VGA_VS,
    output reg  [3:0] VGA_R,
    output reg  [3:0] VGA_G,
    output reg  [3:0] VGA_B,
    output wire [6:0] HEX0,
    output wire [6:0] HEX1,
    output wire [6:0] HEX2,
    output wire [6:0] HEX3,
    output wire [9:0] LEDR,
    output wire [7:0] LEDG
);
`include "pong_params.vh"

    // ---- 25 MHz pixel clock (everything runs on it) ----------------------
    reg clk25 = 1'b0;
    always @(posedge CLOCK_50) clk25 <= ~clk25;

    // ---- power-on reset + input synchronisers ----------------------------
    reg [3:0] por_cnt = 4'd0;
    always @(posedge clk25)
        if (por_cnt != 4'hF) por_cnt <= por_cnt + 4'd1;

    reg [3:0] key_m, key_s;
    reg [9:0] sw_m,  sw_s;
    always @(posedge clk25) begin
        key_m <= ~KEY;  key_s <= key_m;   // 1 = pressed
        sw_m  <= SW;    sw_s  <= sw_m;
    end

    wire rst = (por_cnt != 4'hF) || sw_s[9];

    // ---- VGA timing --------------------------------------------------------
    wire [9:0] px, py;
    wire       hs, vs, video_on, tick;

    vga_sync u_vga (
        .clk(clk25), .x(px), .y(py), .hsync(hs), .vsync(vs),
        .video_on(video_on), .frame_tick(tick)
    );

    // ---- game logic --------------------------------------------------------
    wire [2:0]         state;
    wire [3:0]         score1, score2;
    wire               winner, ball_fast, box_on;
    wire signed [10:0] ball_x;
    wire [9:0]         ball_y, p1_y, p2_y, box_x, box_y;
    wire [6:0]         p1_h, p2_h;
    wire [1:0]         box_type;
    wire [2:0]         p1_fx, p2_fx;

    pong_game u_game (
        .clk(clk25), .rst(rst), .tick(tick), .key(key_s),
        .sw_run(sw_s[0]), .sw_1p(sw_s[1]), .sw_pu(sw_s[2]), .sw_diff(sw_s[4:3]),
        .state(state), .score1(score1), .score2(score2), .winner(winner),
        .ball_x(ball_x), .ball_y(ball_y), .ball_fast(ball_fast),
        .p1_y(p1_y), .p1_h(p1_h), .p2_y(p2_y), .p2_h(p2_h),
        .box_on(box_on), .box_x(box_x), .box_y(box_y), .box_type(box_type),
        .p1_fx(p1_fx), .p2_fx(p2_fx)
    );

    // ---- drawing -----------------------------------------------------------
    wire text_on, score_on;

    text_overlay u_text (
        .x(px), .y(py), .state(state), .run(sw_s[0]), .mode_1p(sw_s[1]),
        .winner(winner), .score1(score1), .score2(score2),
        .text_on(text_on), .score_on(score_on)
    );

    wire        show_ball = (state == S_SERVE) || (state == S_PLAY) || (state == S_POINT);
    wire [11:0] rgb;

    renderer u_draw (
        .x(px), .y(py), .show_ball(show_ball),
        .ball_x(ball_x), .ball_y(ball_y), .ball_fast(ball_fast),
        .p1_y(p1_y), .p1_h(p1_h), .p2_y(p2_y), .p2_h(p2_h),
        .box_on(box_on), .box_x(box_x), .box_y(box_y), .box_type(box_type),
        .p1_fx(p1_fx), .p2_fx(p2_fx),
        .text_on(text_on), .score_on(score_on), .rgb(rgb)
    );

    // register colour and sync together so they stay aligned
    always @(posedge clk25) begin
        VGA_HS <= hs;
        VGA_VS <= vs;
        {VGA_R, VGA_G, VGA_B} <= video_on ? rgb : 12'h000;
    end

    // ---- seven-segment scores ---------------------------------------------
    wire       s1_tens = (score1 >= 4'd10);
    wire       s2_tens = (score2 >= 4'd10);
    wire [3:0] s1_ones = s1_tens ? score1 - 4'd10 : score1;
    wire [3:0] s2_ones = s2_tens ? score2 - 4'd10 : score2;

    seg7_decoder u_hex3 (.val(4'd1),    .blank(!s1_tens), .seg(HEX3));
    seg7_decoder u_hex2 (.val(s1_ones), .blank(1'b0),     .seg(HEX2));
    seg7_decoder u_hex1 (.val(4'd1),    .blank(!s2_tens), .seg(HEX1));
    seg7_decoder u_hex0 (.val(s2_ones), .blank(1'b0),     .seg(HEX0));

    // ---- LEDs ----------------------------------------------------------------
    assign LEDR = {ball_fast, 6'd0, p1_fx};
    assign LEDG = {sw_s[0], state, 1'b0, p2_fx};
endmodule

// ======================================================================
// ====== vga_sync ======
// ======================================================================

// 640x480 @ 60 Hz timing generator. Runs on the 25 MHz pixel clock.
// hsync/vsync/video_on are combinational from the counters; the top level
// registers them together with the pixel colour so everything lines up.
module vga_sync (
    input  wire       clk,          // 25 MHz pixel clock
    output reg  [9:0] x = 10'd0,    // current pixel column (0..799)
    output reg  [9:0] y = 10'd0,    // current line (0..524)
    output wire       hsync,        // active low
    output wire       vsync,        // active low
    output wire       video_on,     // 1 inside the visible 640x480 area
    output wire       frame_tick    // 1-cycle pulse at the start of vblank
);
    localparam H_VIS = 640, H_FP = 16, H_SYNC = 96, H_TOT = 800;
    localparam V_VIS = 480, V_FP = 10, V_SYNC = 2,  V_TOT = 525;

    always @(posedge clk) begin
        if (x == H_TOT - 1) begin
            x <= 10'd0;
            y <= (y == V_TOT - 1) ? 10'd0 : y + 10'd1;
        end else begin
            x <= x + 10'd1;
        end
    end

    assign hsync      = ~((x >= H_VIS + H_FP) && (x < H_VIS + H_FP + H_SYNC));
    assign vsync      = ~((y >= V_VIS + V_FP) && (y < V_VIS + V_FP + V_SYNC));
    assign video_on   = (x < H_VIS) && (y < V_VIS);
    // Game state updates here, while nothing is being drawn.
    assign frame_tick = (x == 10'd0) && (y == V_VIS);
endmodule

// ======================================================================
// ====== seg7_decoder ======
// ======================================================================

// Digit -> DE1 seven-segment display (segments are ACTIVE LOW).
// seg[6:0] = {g, f, e, d, c, b, a}. `blank` turns the digit off.
module seg7_decoder (
    input  wire [3:0] val,
    input  wire       blank,
    output reg  [6:0] seg
);
    always @* begin
        if (blank) seg = 7'b1111111;
        else case (val)
            4'd0: seg = 7'b1000000;
            4'd1: seg = 7'b1111001;
            4'd2: seg = 7'b0100100;
            4'd3: seg = 7'b0110000;
            4'd4: seg = 7'b0011001;
            4'd5: seg = 7'b0010010;
            4'd6: seg = 7'b0000010;
            4'd7: seg = 7'b1111000;
            4'd8: seg = 7'b0000000;
            4'd9: seg = 7'b0010000;
            default: seg = 7'b0111111;   // "-"
        endcase
    end
endmodule
