// pong_game.v - all game logic (no video), updated once per frame.
// Modules: pong_game (wiring), game_fsm, ball_ctrl, paddle_ctrl, cpu_ai,
//          powerup_ctrl, lfsr16

// ======================================================================
// ====== pong_game ======
// ======================================================================

// All game logic (no video). Updated once per frame on `tick`.
// Kept separate from pong_top so it can be simulated with a fast tick.
module pong_game (
    input  wire               clk,
    input  wire               rst,
    input  wire               tick,
    input  wire [3:0]         key,       // 1 = pressed. [3] P1 up, [2] P1 down,
                                         //              [1] P2 up, [0] P2 down
    input  wire               sw_run,    // SW0: run / pause
    input  wire               sw_1p,     // SW1: 1 = vs CPU
    input  wire               sw_pu,     // SW2: power-ups on
    input  wire [1:0]         sw_diff,   // SW4..3: CPU difficulty
    output wire [2:0]         state,
    output wire [3:0]         score1,
    output wire [3:0]         score2,
    output wire               winner,
    output wire signed [10:0] ball_x,
    output wire [9:0]         ball_y,
    output wire               ball_fast,
    output wire [9:0]         p1_y,
    output wire [6:0]         p1_h,
    output wire [9:0]         p2_y,
    output wire [6:0]         p2_h,
    output wire               box_on,
    output wire [9:0]         box_x,
    output wire [9:0]         box_y,
    output wire [1:0]         box_type,
    output wire [2:0]         p1_fx,     // {slow, shrink, big}
    output wire [2:0]         p2_fx
);
`include "pong_params.vh"

    wire [15:0] rnd;
    wire out_left, out_right, ball_serve, ball_launch, launch_dir, clear_fx;
    wire ball_dir, last_hitter, fast_pulse;

    lfsr16 u_lfsr (.clk(clk), .rst(rst), .q(rnd));

    game_fsm u_fsm (
        .clk(clk), .rst(rst), .tick(tick), .run(sw_run), .any_key(|key),
        .out_left(out_left), .out_right(out_right),
        .state(state), .score1(score1), .score2(score2), .winner(winner),
        .ball_serve(ball_serve), .ball_launch(ball_launch),
        .launch_dir(launch_dir), .clear_fx(clear_fx)
    );

    wire in_match = (state == S_SERVE) || (state == S_PLAY) || (state == S_POINT);
    wire live     = in_match && sw_run;             // paddles may move
    wire playing  = (state == S_PLAY) && sw_run;    // ball / power-ups advance

    // ---- paddle size from effects: big beats normal, shrink beats normal --
    wire [1:0] p1_size = (p1_fx[0] && !p1_fx[1]) ? 2'd2 :
                         (p1_fx[1] && !p1_fx[0]) ? 2'd0 : 2'd1;
    wire [1:0] p2_size = (p2_fx[0] && !p2_fx[1]) ? 2'd2 :
                         (p2_fx[1] && !p2_fx[0]) ? 2'd0 : 2'd1;

    // ---- CPU opponent ---------------------------------------------------
    wire       cpu_up, cpu_down;
    wire [3:0] cpu_speed;

    cpu_ai u_cpu (
        .clk(clk), .rst(rst), .tick(tick), .difficulty(sw_diff),
        .tracking((state == S_PLAY) && ball_dir), .rnd(rnd),
        .ball_y(ball_y), .paddle_y(p2_y), .paddle_h(p2_h),
        .up(cpu_up), .down(cpu_down), .speed(cpu_speed)
    );

    // ---- paddles --------------------------------------------------------
    wire [3:0] p1_speed  = p1_fx[2] ? PADDLE_SPEED / 2 : PADDLE_SPEED;
    wire [3:0] p2_base   = sw_1p ? cpu_speed : PADDLE_SPEED;
    wire [3:0] p2_speed  = p2_fx[2] ? {1'b0, p2_base[3:1]} : p2_base;

    paddle_ctrl u_p1 (
        .clk(clk), .rst(rst), .tick(tick), .enable(live),
        .up(key[3]), .down(key[2]), .size(p1_size), .speed(p1_speed),
        .y(p1_y), .height(p1_h)
    );

    paddle_ctrl u_p2 (
        .clk(clk), .rst(rst), .tick(tick), .enable(live),
        .up(sw_1p ? cpu_up : key[1]), .down(sw_1p ? cpu_down : key[0]),
        .size(p2_size), .speed(p2_speed),
        .y(p2_y), .height(p2_h)
    );

    // ---- ball -----------------------------------------------------------
    ball_ctrl u_ball (
        .clk(clk), .rst(rst), .tick(tick),
        .serve(ball_serve), .launch(ball_launch), .launch_dir(launch_dir),
        .run(playing), .fast_pulse(fast_pulse),
        .p1_y(p1_y), .p1_h(p1_h), .p2_y(p2_y), .p2_h(p2_h),
        .x(ball_x), .y(ball_y), .dir(ball_dir), .last_hitter(last_hitter),
        .fast(ball_fast), .out_left(out_left), .out_right(out_right)
    );

    // ---- power-ups ------------------------------------------------------
    powerup_ctrl u_pu (
        .clk(clk), .rst(rst), .tick(tick), .enable(sw_pu), .active(playing),
        .clear(clear_fx), .rnd(rnd),
        .ball_x(ball_x), .ball_y(ball_y), .last_hitter(last_hitter),
        .box_on(box_on), .box_x(box_x), .box_y(box_y), .box_type(box_type),
        .p1_fx(p1_fx), .p2_fx(p2_fx), .fast_pulse(fast_pulse)
    );
endmodule

// ======================================================================
// ====== game_fsm ======
// ======================================================================

// Match flow:  TITLE -> SERVE -> PLAY -> POINT -> (SERVE ... | OVER) -> TITLE
//   TITLE : start with any KEY (while SW0 is up) or by flipping SW0 up
//   SERVE : ball parked at centre for SERVE_DELAY frames, then launched
//   PLAY  : until the ball leaves the court -> point to the other player
//   POINT : short pause; first to WIN_SCORE goes to OVER
//   OVER  : winner shown; any KEY (after a short lockout) returns to TITLE
// SW0 low pauses SERVE / PLAY / POINT (all timers freeze).
module game_fsm (
    input  wire       clk,
    input  wire       rst,
    input  wire       tick,
    input  wire       run,          // SW0
    input  wire       any_key,      // any KEY pressed
    input  wire       out_left,     // ball left on P1 side -> P2 point
    input  wire       out_right,    // ball left on P2 side -> P1 point
    output reg  [2:0] state,
    output reg  [3:0] score1,
    output reg  [3:0] score2,
    output reg        winner,       // 0 = P1, 1 = P2
    output reg        ball_serve,   // pulse
    output reg        ball_launch,  // pulse
    output reg        launch_dir,   // 0 = toward P1, 1 = toward P2
    output reg        clear_fx      // pulse: reset power-ups
);
`include "pong_params.vh"

    reg [6:0] timer;
    reg       key_prev, run_prev, first_dir;

    // edges are evaluated once per frame
    wire key_edge = any_key & ~key_prev;
    wire run_rise = run & ~run_prev;

    always @(posedge clk) begin
        ball_serve  <= 1'b0;
        ball_launch <= 1'b0;
        clear_fx    <= 1'b0;

        if (rst) begin
            state      <= S_TITLE;
            score1     <= 4'd0;
            score2     <= 4'd0;
            winner     <= 1'b0;
            timer      <= 7'd0;
            key_prev   <= 1'b1;   // a key held through reset must be released first
            run_prev   <= 1'b1;   // SW0 already up at reset does not auto-start
            launch_dir <= 1'b0;
            first_dir  <= 1'b0;
            ball_serve <= 1'b1;
            clear_fx   <= 1'b1;
        end else begin
            if (tick) begin
                key_prev <= any_key;
                run_prev <= run;
            end

            case (state)
                S_TITLE:
                    if (tick && ((key_edge && run) || run_rise)) begin
                        score1     <= 4'd0;
                        score2     <= 4'd0;
                        launch_dir <= first_dir;     // alternate who serves first
                        first_dir  <= ~first_dir;
                        ball_serve <= 1'b1;
                        clear_fx   <= 1'b1;
                        timer      <= SERVE_DELAY;
                        state      <= S_SERVE;
                    end

                S_SERVE:
                    if (tick && run) begin
                        if (timer == 7'd0) begin
                            ball_launch <= 1'b1;
                            state       <= S_PLAY;
                        end else timer <= timer - 7'd1;
                    end

                S_PLAY:
                    if (out_left) begin
                        score2     <= score2 + 4'd1;
                        launch_dir <= 1'b0;          // next serve goes to the loser
                        timer      <= POINT_DELAY;
                        state      <= S_POINT;
                    end else if (out_right) begin
                        score1     <= score1 + 4'd1;
                        launch_dir <= 1'b1;
                        timer      <= POINT_DELAY;
                        state      <= S_POINT;
                    end

                S_POINT:
                    if (tick && run) begin
                        if (timer != 7'd0) begin
                            timer <= timer - 7'd1;
                        end else if (score1 == WIN_SCORE || score2 == WIN_SCORE) begin
                            winner <= (score2 == WIN_SCORE);
                            timer  <= OVER_LOCKOUT;
                            state  <= S_OVER;
                        end else begin
                            ball_serve <= 1'b1;
                            clear_fx   <= 1'b1;
                            timer      <= SERVE_DELAY;
                            state      <= S_SERVE;
                        end
                    end

                S_OVER:
                    if (tick) begin
                        if (timer != 7'd0) timer <= timer - 7'd1;
                        else if (key_edge) state <= S_TITLE;
                    end

                default: state <= S_TITLE;
            endcase
        end
    end
endmodule

// ======================================================================
// ====== ball_ctrl ======
// ======================================================================

// Ball position, velocity, wall bounces, paddle hits and scoring detection.
//
// * Paddle "spin": the new vertical speed depends on where the ball hits the
//   paddle (centre = flat, edges = steep). The scale is adjusted to the
//   paddle height so big/small paddles still give the full range of angles.
// * Rally speed-up: +1 px/frame horizontal speed every HITS_PER_SPEEDUP hits.
// * Fast Ball power-up: doubles horizontal speed until the next paddle hit.
// * Swept collision: a hit is detected when the ball CROSSES the paddle face
//   during a frame, so a fast ball cannot tunnel through the 8-px paddle.
module ball_ctrl (
    input  wire               clk,
    input  wire               rst,
    input  wire               tick,
    input  wire               serve,       // pulse: park ball at centre
    input  wire               launch,      // pulse: start moving
    input  wire               launch_dir,  // 0 = toward P1 (left), 1 = toward P2
    input  wire               run,         // advance only when 1 (PLAY, not paused)
    input  wire               fast_pulse,  // from power-up controller
    input  wire [9:0]         p1_y,
    input  wire [6:0]         p1_h,
    input  wire [9:0]         p2_y,
    input  wire [6:0]         p2_h,
    output reg  signed [10:0] x,           // left edge (can go off-screen)
    output reg  [9:0]         y,           // top edge
    output reg                dir,         // 1 = moving right
    output reg                last_hitter, // 0 = P1, 1 = P2
    output reg                fast,
    output reg                out_left,    // pulse: ball left the court on P1's side
    output reg                out_right    // pulse: ball left the court on P2's side
);
`include "pong_params.vh"

    localparam X_CENTER = (SCREEN_W - BALL_SIZE) / 2;
    localparam Y_CENTER = (COURT_TOP + COURT_BOT - BALL_SIZE) / 2;
    localparam P1_FACE  = P1_X + PADDLE_W;   // ball's left edge bounces here
    localparam P2_FACE  = P2_X;              // ball's right edge bounces here

    reg              moving;
    reg signed [3:0] dy;
    reg        [3:0] speed;
    reg        [1:0] hits;
    reg        [2:0] serve_cnt;

    // ---- next position --------------------------------------------------
    wire [4:0] hspd_raw = fast ? {speed, 1'b0} : {1'b0, speed};
    wire [4:0] hspd     = (hspd_raw > BALL_FAST_CAP) ? BALL_FAST_CAP : hspd_raw;

    wire signed [10:0] hstep  = $signed({6'd0, hspd});
    wire signed [10:0] nx     = dir ? x + hstep : x - hstep;
    wire signed [10:0] y_s    = $signed({1'b0, y});
    wire signed [10:0] ny_raw = y_s + dy;

    wire wall_top = (ny_raw < COURT_TOP);
    wire wall_bot = (ny_raw > COURT_BOT - BALL_SIZE);
    wire signed [10:0] ny = wall_top ? COURT_TOP :
                            wall_bot ? COURT_BOT - BALL_SIZE : ny_raw;

    // ---- paddle overlap / crossing --------------------------------------
    wire signed [10:0] p1_top = $signed({1'b0, p1_y});
    wire signed [10:0] p2_top = $signed({1'b0, p2_y});
    wire signed [10:0] p1_bot = p1_top + $signed({4'd0, p1_h});
    wire signed [10:0] p2_bot = p2_top + $signed({4'd0, p2_h});

    wire p1_overlap = (ny + BALL_SIZE > p1_top) && (ny < p1_bot);
    wire p2_overlap = (ny + BALL_SIZE > p2_top) && (ny < p2_bot);

    wire cross_p1 = !dir && (x >= P1_FACE) && (nx < P1_FACE);
    wire cross_p2 =  dir && (x + BALL_SIZE <= P2_FACE) && (nx + BALL_SIZE > P2_FACE);

    // offset of ball centre from paddle centre (negative = above centre)
    wire signed [10:0] ball_c = ny + BALL_SIZE / 2;
    wire signed [10:0] rel1   = ball_c - (p1_top + $signed({5'd0, p1_h[6:1]}));
    wire signed [10:0] rel2   = ball_c - (p2_top + $signed({5'd0, p2_h[6:1]}));

    function signed [3:0] spin;
        input signed [10:0] rel;
        input        [6:0]  h;
        reg   signed [10:0] s;
        begin
            if (h == PADDLE_H_SMALL)    s = rel >>> 2;
            else if (h == PADDLE_H_BIG) s = (rel >>> 4) + (rel >>> 5);
            else                        s = rel >>> 3;
            if (s > MAX_DY)       spin = MAX_DY;
            else if (s < -MAX_DY) spin = -MAX_DY;
            else                  spin = s[3:0];
        end
    endfunction

    // ---- state update ---------------------------------------------------
    always @(posedge clk) begin
        out_left  <= 1'b0;
        out_right <= 1'b0;

        if (rst) begin
            moving      <= 1'b0;
            x           <= X_CENTER;
            y           <= Y_CENTER;
            dir         <= 1'b0;
            dy          <= 4'sd0;
            speed       <= BALL_BASE_SPEED;
            hits        <= 2'd0;
            fast        <= 1'b0;
            last_hitter <= 1'b0;
            serve_cnt   <= 3'd0;
        end else if (serve) begin
            moving <= 1'b0;
            x      <= X_CENTER;
            y      <= Y_CENTER;
            dy     <= 4'sd0;
            speed  <= BALL_BASE_SPEED;
            hits   <= 2'd0;
            fast   <= 1'b0;
        end else if (launch) begin
            moving      <= 1'b1;
            dir         <= launch_dir;
            last_hitter <= ~launch_dir;   // "owned" by the side it leaves from
            serve_cnt   <= (serve_cnt == 3'd5) ? 3'd0 : serve_cnt + 3'd1;
            case (serve_cnt)              // vary the serve angle
                3'd0:    dy <=  4'sd2;
                3'd1:    dy <= -4'sd3;
                3'd2:    dy <=  4'sd1;
                3'd3:    dy <= -4'sd2;
                3'd4:    dy <=  4'sd3;
                default: dy <= -4'sd1;
            endcase
        end else begin
            if (fast_pulse) fast <= 1'b1;

            if (tick && run && moving) begin
                y <= ny[9:0];
                if (wall_top || wall_bot) dy <= -dy;

                if (cross_p1 && p1_overlap) begin
                    x           <= P1_FACE;
                    dir         <= 1'b1;
                    dy          <= spin(rel1, p1_h);
                    last_hitter <= 1'b0;
                    fast        <= 1'b0;
                    if (hits == HITS_PER_SPEEDUP - 1) begin
                        hits <= 2'd0;
                        if (speed < BALL_MAX_SPEED) speed <= speed + 4'd1;
                    end else hits <= hits + 2'd1;
                end else if (cross_p2 && p2_overlap) begin
                    x           <= P2_FACE - BALL_SIZE;
                    dir         <= 1'b0;
                    dy          <= spin(rel2, p2_h);
                    last_hitter <= 1'b1;
                    fast        <= 1'b0;
                    if (hits == HITS_PER_SPEEDUP - 1) begin
                        hits <= 2'd0;
                        if (speed < BALL_MAX_SPEED) speed <= speed + 4'd1;
                    end else hits <= hits + 2'd1;
                end else if (nx < -BALL_SIZE) begin
                    x        <= nx;
                    moving   <= 1'b0;
                    out_left <= 1'b1;     // P2 scores
                end else if (nx > SCREEN_W) begin
                    x         <= nx;
                    moving    <= 1'b0;
                    out_right <= 1'b1;    // P1 scores
                end else begin
                    x <= nx;
                end
            end
        end
    end
endmodule

// ======================================================================
// ====== paddle_ctrl ======
// ======================================================================

// One paddle: moves up/down by `speed` px per frame, height set by `size`,
// always kept inside the court (including when it grows at the bottom wall).
module paddle_ctrl (
    input  wire       clk,
    input  wire       rst,
    input  wire       tick,       // one pulse per frame
    input  wire       enable,     // 0 = frozen (title / paused)
    input  wire       up,
    input  wire       down,
    input  wire [1:0] size,       // 0 = small, 1 = normal, 2 = big
    input  wire [3:0] speed,      // px per frame
    output reg  [9:0] y,          // top edge
    output wire [6:0] height
);
`include "pong_params.vh"

    assign height = (size == 2'd0) ? PADDLE_H_SMALL :
                    (size == 2'd2) ? PADDLE_H_BIG   : PADDLE_H_NORMAL;

    wire [9:0] max_y = COURT_BOT - height;

    reg [9:0] ny;
    always @* begin
        ny = y;
        if (enable && up && !down)
            ny = (y < COURT_TOP + speed) ? COURT_TOP : y - speed;
        else if (enable && down && !up)
            ny = y + speed;
        if (ny > max_y)
            ny = max_y;
    end

    always @(posedge clk) begin
        if (rst)       y <= (COURT_TOP + COURT_BOT) / 2 - PADDLE_H_NORMAL / 2;
        else if (tick) y <= ny;
    end
endmodule

// ======================================================================
// ====== cpu_ai ======
// ======================================================================

// Computer opponent for the right paddle in 1-player mode.
// It is beatable on purpose:
//  * it only re-decides every few frames (reaction delay),
//  * its paddle speed is capped,
//  * every time the ball heads toward it, it picks a random aim error.
//    A small error just changes the return angle; a big one makes it miss.
//   difficulty | re-decide every | speed      | aim error up to
//      00      |   10 frames     | 3 px/frame | +-63 px
//      01      |    6 frames     | 4 px/frame | +-47 px
//      10      |    3 frames     | 5 px/frame | +-39 px
//      11      |    1 frame      | 6 px/frame | +-31 px
module cpu_ai (
    input  wire        clk,
    input  wire        rst,
    input  wire        tick,
    input  wire [1:0]  difficulty,
    input  wire        tracking,    // ball in play and heading toward the CPU
    input  wire [15:0] rnd,
    input  wire [9:0]  ball_y,
    input  wire [9:0]  paddle_y,
    input  wire [6:0]  paddle_h,
    output reg         up,
    output reg         down,
    output wire [3:0]  speed
);
`include "pong_params.vh"

    localparam DEAD_ZONE = 6;   // don't jitter when already lined up

    reg  [3:0] wait_cnt;
    reg        tracking_d;
    reg  signed [7:0] aim;       // added to the ball position it chases

    wire [3:0] delay = (difficulty == 2'd0) ? 4'd9 :
                       (difficulty == 2'd1) ? 4'd5 :
                       (difficulty == 2'd2) ? 4'd2 : 4'd0;

    assign speed = 4'd3 + {2'b00, difficulty};

    // random error magnitude, range set by difficulty
    wire [5:0] err_mag = (difficulty == 2'd0) ? rnd[5:0] :
                         (difficulty == 2'd1) ? (rnd[4:0] + rnd[3:0]) :
                         (difficulty == 2'd2) ? (rnd[4:0] + rnd[2:0]) :
                                                {1'b0, rnd[4:0]};
    wire signed [7:0] new_aim = rnd[15] ? -$signed({2'b00, err_mag})
                                        :  $signed({2'b00, err_mag});

    // Follow the ball (plus aim error) when it is coming; else go to the middle.
    wire signed [11:0] chase  = $signed({2'b00, ball_y}) + BALL_SIZE / 2 + aim;
    wire signed [11:0] target = tracking ? chase : (COURT_TOP + COURT_BOT) / 2;
    wire signed [11:0] center = $signed({2'b00, paddle_y}) + $signed({5'd0, paddle_h[6:1]});

    always @(posedge clk) begin
        if (rst) begin
            up         <= 1'b0;
            down       <= 1'b0;
            wait_cnt   <= 4'd0;
            tracking_d <= 1'b0;
            aim        <= 8'sd0;
        end else if (tick) begin
            tracking_d <= tracking;
            if (tracking && !tracking_d) aim <= new_aim;   // new approach

            if (wait_cnt == 4'd0) begin
                wait_cnt <= delay;
                up       <= (target + DEAD_ZONE < center);
                down     <= (target > center + DEAD_ZONE);
            end else begin
                wait_cnt <= wait_cnt - 4'd1;
            end
        end
    end
endmodule

// ======================================================================
// ====== powerup_ctrl ======
// ======================================================================

// Spawns a power-up box at a random spot, detects when the ball passes
// through it, and runs the effect timers for both players.
// The player who LAST HIT the ball gets the power-up.
//
//   type      colour  effect                                   duration
//   BIG       green   collector's paddle 1.5x taller           6 s
//   SHRINK    red     opponent's paddle half height            6 s
//   FAST      yellow  ball speed x2 until the next paddle hit  -
//   SLOW      blue    opponent's paddle moves at half speed    6 s
module powerup_ctrl (
    input  wire               clk,
    input  wire               rst,
    input  wire               tick,
    input  wire               enable,      // SW2: power-ups on/off
    input  wire               active,      // ball in play and not paused
    input  wire               clear,       // pulse: new point, wipe everything
    input  wire [15:0]        rnd,
    input  wire signed [10:0] ball_x,
    input  wire [9:0]         ball_y,
    input  wire               last_hitter, // 0 = P1, 1 = P2
    output reg                box_on,
    output reg  [9:0]         box_x,
    output reg  [9:0]         box_y,
    output reg  [1:0]         box_type,
    output wire [2:0]         p1_fx,       // {slow, shrink, big}
    output wire [2:0]         p2_fx,
    output reg                fast_pulse
);
`include "pong_params.vh"

    reg [8:0] p1_big_t, p1_shr_t, p1_slow_t;
    reg [8:0] p2_big_t, p2_shr_t, p2_slow_t;
    reg [9:0] spawn_t, life_t;

    assign p1_fx = {|p1_slow_t, |p1_shr_t, |p1_big_t};
    assign p2_fx = {|p2_slow_t, |p2_shr_t, |p2_big_t};

    wire [9:0] bx = ball_x[9:0];
    wire hit_box = box_on && (ball_x >= 0) &&
                   (bx < box_x + BOX_SIZE) && (bx + BALL_SIZE > box_x) &&
                   (ball_y < box_y + BOX_SIZE) && (ball_y + BALL_SIZE > box_y);

    wire [9:0] next_spawn = SPAWN_BASE_FRAMES + rnd[7:0];

    always @(posedge clk) begin
        fast_pulse <= 1'b0;

        if (rst || clear || !enable) begin
            p1_big_t <= 9'd0; p1_shr_t <= 9'd0; p1_slow_t <= 9'd0;
            p2_big_t <= 9'd0; p2_shr_t <= 9'd0; p2_slow_t <= 9'd0;
            box_on   <= 1'b0;
            spawn_t  <= FIRST_SPAWN_FRAMES;
            life_t   <= 10'd0;
        end else if (tick && active) begin
            // effect timers count down
            if (p1_big_t  != 0) p1_big_t  <= p1_big_t  - 9'd1;
            if (p1_shr_t  != 0) p1_shr_t  <= p1_shr_t  - 9'd1;
            if (p1_slow_t != 0) p1_slow_t <= p1_slow_t - 9'd1;
            if (p2_big_t  != 0) p2_big_t  <= p2_big_t  - 9'd1;
            if (p2_shr_t  != 0) p2_shr_t  <= p2_shr_t  - 9'd1;
            if (p2_slow_t != 0) p2_slow_t <= p2_slow_t - 9'd1;

            if (box_on) begin
                if (hit_box) begin
                    box_on  <= 1'b0;
                    spawn_t <= next_spawn;
                    case (box_type)
                        PU_BIG:
                            if (!last_hitter) begin p1_big_t <= EFFECT_FRAMES; p1_shr_t <= 9'd0; end
                            else              begin p2_big_t <= EFFECT_FRAMES; p2_shr_t <= 9'd0; end
                        PU_SHRINK:
                            if (!last_hitter) begin p2_shr_t <= EFFECT_FRAMES; p2_big_t <= 9'd0; end
                            else              begin p1_shr_t <= EFFECT_FRAMES; p1_big_t <= 9'd0; end
                        PU_FAST:
                            fast_pulse <= 1'b1;
                        default: // PU_SLOW
                            if (!last_hitter) p2_slow_t <= EFFECT_FRAMES;
                            else              p1_slow_t <= EFFECT_FRAMES;
                    endcase
                end else if (life_t == 0) begin
                    box_on  <= 1'b0;          // nobody took it in time
                    spawn_t <= next_spawn;
                end else begin
                    life_t <= life_t - 10'd1;
                end
            end else if (spawn_t == 0) begin
                box_on   <= 1'b1;
                life_t   <= BOX_LIFE_FRAMES;
                box_x    <= 10'd192 + rnd[7:0];                // 192..447
                box_y    <= 10'd80 + rnd[15:8] + rnd[13:8];    // 80..398
                box_type <= rnd[9:8] ^ rnd[1:0];
            end else begin
                spawn_t <= spawn_t - 10'd1;
            end
        end
    end
endmodule

// ======================================================================
// ====== lfsr16 ======
// ======================================================================

// Free-running 16-bit maximal-length LFSR (x^16 + x^14 + x^13 + x^11 + 1).
// It advances every clock, so the value sampled at a game event depends on
// exactly when players did things -> good enough "randomness" for a game.
module lfsr16 (
    input  wire        clk,
    input  wire        rst,
    output reg  [15:0] q
);
    wire fb = q[15] ^ q[13] ^ q[12] ^ q[10];

    always @(posedge clk) begin
        if (rst || q == 16'd0) q <= 16'hACE1;   // never allow the all-zero lock-up
        else                   q <= {q[14:0], fb};
    end
endmodule
