// pong_game.v - all game logic (no video), updated once per frame.
// Modules: pong_game (wiring), game_fsm, ball_ctrl, paddle_ctrl,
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
    input  wire               sw_pu,     // SW1: power-ups on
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
    output wire [4:0]         box_on,    // one bit per box slot (5 slots)
    output wire [49:0]        box_x,     // 5 x 10 bits, slot i at [10*i +: 10]
    output wire [49:0]        box_y,
    output wire [9:0]         box_type,  // 5 x 2 bits, slot i at [2*i +: 2]
    output wire [2:0]         p1_fx,     // {slow, shrink, big}
    output wire [2:0]         p2_fx
);
`include "pong_params.vh"

    wire [15:0] rnd;
    wire out_left, out_right, ball_serve, ball_launch, launch_dir, clear_fx, clear_box;
    wire ball_dir, last_hitter, fast_pulse, hit_p1, hit_p2;

    lfsr16 u_lfsr (.clk(clk), .rst(rst), .q(rnd));

    game_fsm u_fsm (
        .clk(clk), .rst(rst), .tick(tick), .run(sw_run), .any_key(|key),
        .out_left(out_left), .out_right(out_right),
        .state(state), .score1(score1), .score2(score2), .winner(winner),
        .ball_serve(ball_serve), .ball_launch(ball_launch),
        .launch_dir(launch_dir), .clear_fx(clear_fx), .clear_box(clear_box)
    );

    wire in_match = (state == S_SERVE) || (state == S_PLAY) || (state == S_POINT) || (state == S_READY);
    wire live     = in_match && sw_run;             // paddles may move
    wire playing  = (state == S_PLAY) && sw_run;    // ball / power-ups advance

    // ---- paddle size from effects: big beats normal, shrink beats normal --
    wire [1:0] p1_size = (p1_fx[0] && !p1_fx[1]) ? 2'd2 :
                         (p1_fx[1] && !p1_fx[0]) ? 2'd0 : 2'd1;
    wire [1:0] p2_size = (p2_fx[0] && !p2_fx[1]) ? 2'd2 :
                         (p2_fx[1] && !p2_fx[0]) ? 2'd0 : 2'd1;

    // ---- paddles --------------------------------------------------------
    wire [3:0] p1_speed  = p1_fx[2] ? PADDLE_SPEED / 2 : PADDLE_SPEED;
    wire [3:0] p2_speed  = p2_fx[2] ? PADDLE_SPEED / 2 : PADDLE_SPEED;

    paddle_ctrl u_p1 (
        .clk(clk), .rst(rst), .tick(tick), .enable(live),
        .up(key[3]), .down(key[2]), .size(p1_size), .speed(p1_speed),
        .y(p1_y), .height(p1_h)
    );

    paddle_ctrl u_p2 (
        .clk(clk), .rst(rst), .tick(tick), .enable(live),
        .up(key[1]), .down(key[0]),
        .size(p2_size), .speed(p2_speed),
        .y(p2_y), .height(p2_h)
    );

    // ---- ball -----------------------------------------------------------
    ball_ctrl u_ball (
        .clk(clk), .rst(rst), .tick(tick),
        .serve(ball_serve), .launch(ball_launch), .launch_dir(launch_dir),
        .run(playing), .fast_pulse(fast_pulse), .rnd(rnd[12:11]),
        .p1_y(p1_y), .p1_h(p1_h), .p2_y(p2_y), .p2_h(p2_h),
        .x(ball_x), .y(ball_y), .dir(ball_dir), .last_hitter(last_hitter),
        .fast(ball_fast), .out_left(out_left), .out_right(out_right),
        .hit_p1(hit_p1), .hit_p2(hit_p2)
    );

    // ---- power-ups ------------------------------------------------------
    powerup_ctrl u_pu (
        .clk(clk), .rst(rst), .tick(tick), .enable(sw_pu), .active(playing),
        .clear(clear_fx), .clear_box(clear_box), .rnd(rnd),
        .hit_p1(hit_p1), .hit_p2(hit_p2),
        .ball_x(ball_x), .ball_y(ball_y), .last_hitter(last_hitter),
        .box_on(box_on), .box_x(box_x), .box_y(box_y), .box_type(box_type),
        .p1_fx(p1_fx), .p2_fx(p2_fx), .fast_pulse(fast_pulse)
    );
endmodule

// ======================================================================
// ====== game_fsm ======
// ======================================================================

// Match flow:  TITLE -> SERVE -> PLAY -> POINT -> (READY -> SERVE ... | OVER) -> TITLE
//   TITLE : start with any KEY (while SW0 is up) or by flipping SW0 up
//   SERVE : ball parked at centre for SERVE_DELAY frames, then launched
//   PLAY  : until the ball leaves the court -> point to the other player
//   POINT : short pause; first to WIN_SCORE goes to OVER
//   READY : ball parked at centre until any KEY is pressed (SW0 up), then SERVE
//   OVER  : winner shown; any KEY (after a short lockout) returns to TITLE
// SW0 low pauses SERVE / PLAY / POINT / READY (all timers freeze, keys ignored).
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
    output reg        clear_fx,     // pulse: reset power-up effects (every serve)
    output reg        clear_box     // pulse: remove the power-up box (new match)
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
        clear_box   <= 1'b0;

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
            clear_box  <= 1'b1;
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
                        clear_box  <= 1'b1;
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
                            ball_serve <= 1'b1;      // park the ball, wipe the effects
                            clear_fx   <= 1'b1;
                            state      <= S_READY;   // ...and wait for a key
                        end
                    end

                S_READY:
                    if (tick && run && key_edge) begin
                        timer <= SERVE_DELAY;
                        state <= S_SERVE;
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
    input  wire [1:0]         rnd,         // random bits for the return-angle jitter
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
    output reg                out_right,   // pulse: ball left the court on P2's side
    output reg                hit_p1,      // pulse: P1's paddle returned the ball
    output reg                hit_p2       // pulse: P2's paddle returned the ball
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

    // Slight random change to the return angle: -1, 0, 0 or +1 px/frame of
    // vertical speed on top of the spin, kept within +-MAX_DY.
    function signed [3:0] jitter;
        input signed [3:0] d;
        input        [1:0] r;
        reg   signed [4:0] s;
        begin
            s = d;
            if (r == 2'b00)      s = s - 5'sd1;
            else if (r == 2'b11) s = s + 5'sd1;
            if (s > MAX_DY)       jitter = MAX_DY;
            else if (s < -MAX_DY) jitter = -MAX_DY;
            else                  jitter = s[3:0];
        end
    endfunction

    // ---- state update ---------------------------------------------------
    always @(posedge clk) begin
        out_left  <= 1'b0;
        out_right <= 1'b0;
        hit_p1    <= 1'b0;
        hit_p2    <= 1'b0;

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
                    dy          <= jitter(spin(rel1, p1_h), rnd);
                    last_hitter <= 1'b0;
                    fast        <= 1'b0;
                    hit_p1      <= 1'b1;
                    if (hits == HITS_PER_SPEEDUP - 1) begin
                        hits <= 2'd0;
                        if (speed < BALL_MAX_SPEED) speed <= speed + 4'd1;
                    end else hits <= hits + 2'd1;
                end else if (cross_p2 && p2_overlap) begin
                    x           <= P2_FACE - BALL_SIZE;
                    dir         <= 1'b0;
                    dy          <= jitter(spin(rel2, p2_h), rnd);
                    last_hitter <= 1'b1;
                    fast        <= 1'b0;
                    hit_p2      <= 1'b1;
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
// ====== powerup_ctrl ======
// ======================================================================

// Spawns power-up boxes at random spots (a new one every 8-12 s, up to
// MAX_BOXES on the court at once), detects when the ball passes through a
// box, and runs the effect timers for both players. A box stays until it is
// used. The player who LAST HIT the ball gets the power-up.
//
// Every effect lasts only until the ball is hit again:
//   type      colour  effect                                   ends
//   BIG       green   collector's paddle 1.5x taller           when that paddle next hits the ball
//   SHRINK    red     opponent's paddle half height            when that paddle next hits the ball
//   FAST      yellow  ball speed x2                            at the next paddle hit (either side)
//   SLOW      blue    opponent's paddle moves at half speed    when that paddle next hits the ball
// Two boxes spawned one after the other are never the same type.
//
// Box slot i: box_on[i], box_x[10*i +: 10], box_y[10*i +: 10], box_type[2*i +: 2].
// The port widths are fixed for MAX_BOXES = 5.
module powerup_ctrl (
    input  wire               clk,
    input  wire               rst,
    input  wire               tick,
    input  wire               enable,      // SW1: power-ups on/off
    input  wire               active,      // ball in play and not paused
    input  wire               clear,       // pulse: new point, wipe the effects
    input  wire               hit_p1,      // pulse: P1's paddle hit the ball
    input  wire               hit_p2,      // pulse: P2's paddle hit the ball
    input  wire               clear_box,   // pulse: new match, also remove the boxes
    input  wire [15:0]        rnd,
    input  wire signed [10:0] ball_x,
    input  wire [9:0]         ball_y,
    input  wire               last_hitter, // 0 = P1, 1 = P2
    output reg  [4:0]         box_on,
    output reg  [49:0]        box_x,
    output reg  [49:0]        box_y,
    output reg  [9:0]         box_type,
    output wire [2:0]         p1_fx,       // {slow, shrink, big}
    output wire [2:0]         p2_fx,
    output reg                fast_pulse
);
`include "pong_params.vh"

    reg       p1_big, p1_shr, p1_slow;    // effect flags, cleared by that paddle's next hit
    reg       p2_big, p2_shr, p2_slow;
    reg [9:0] spawn_t;
    reg [1:0] last_type;                 // type of the box spawned last
    reg       last_valid;
    integer   i, k, ci;

    assign p1_fx = {p1_slow, p1_shr, p1_big};
    assign p2_fx = {p2_slow, p2_shr, p2_big};

    // ---- which boxes the ball is touching ---------------------------------
    wire [9:0] bx = ball_x[9:0];
    reg  [4:0] hit;
    always @* begin
        for (i = 0; i < MAX_BOXES; i = i + 1)
            hit[i] = box_on[i] && (ball_x >= 0) &&
                     (bx < box_x[i*10 +: 10] + BOX_SIZE) && (bx + BALL_SIZE > box_x[i*10 +: 10]) &&
                     (ball_y < box_y[i*10 +: 10] + BOX_SIZE) && (ball_y + BALL_SIZE > box_y[i*10 +: 10]);
    end
    wire hit_box = |hit;

    // ---- candidate spot for the next box ------------------------------------
    wire [9:0] cand_x     = 10'd192 + rnd[7:0];                 // 192..447
    wire [9:0] cand_y     = 10'd80 + rnd[15:8] + rnd[13:8];     // 80..398
    // random type, but never the same as the box spawned just before
    wire [1:0] type_raw   = rnd[9:8] ^ rnd[1:0];
    wire [1:0] type_off   = (rnd[11:10] == 2'd3) ? 2'd1 : rnd[11:10] + 2'd1;   // 1..3
    wire [1:0] cand_type  = (last_valid && type_raw == last_type) ? last_type + type_off
                                                                   : type_raw;
    wire [9:0] next_spawn = SPAWN_BASE_FRAMES + rnd[7:0];

    // first free slot, and whether the candidate would overlap a live box
    reg       have_free, overlap;
    reg [2:0] free_idx;
    always @* begin
        have_free = 1'b0;
        overlap   = 1'b0;
        free_idx  = 3'd0;
        for (k = 0; k < MAX_BOXES; k = k + 1) begin
            if (box_on[k]) begin
                if ((cand_x < box_x[k*10 +: 10] + BOX_SIZE) && (cand_x + BOX_SIZE > box_x[k*10 +: 10]) &&
                    (cand_y < box_y[k*10 +: 10] + BOX_SIZE) && (cand_y + BOX_SIZE > box_y[k*10 +: 10]))
                    overlap = 1'b1;
            end else if (!have_free) begin
                have_free = 1'b1;
                free_idx  = k[2:0];
            end
        end
    end

    always @(posedge clk) begin
        fast_pulse <= 1'b0;

        if (rst || clear_box || !enable) begin
            p1_big <= 1'b0; p1_shr <= 1'b0; p1_slow <= 1'b0;
            p2_big <= 1'b0; p2_shr <= 1'b0; p2_slow <= 1'b0;
            box_on     <= 5'd0;
            spawn_t    <= FIRST_SPAWN_FRAMES;
            last_valid <= 1'b0;
            last_type  <= 2'd0;
        end else if (clear) begin
            // new point: effects end, but boxes nobody has used stay put
            p1_big <= 1'b0; p1_shr <= 1'b0; p1_slow <= 1'b0;
            p2_big <= 1'b0; p2_shr <= 1'b0; p2_slow <= 1'b0;
        end else begin
            // a paddle's effects end when that paddle hits the ball
            if (hit_p1) begin p1_big <= 1'b0; p1_shr <= 1'b0; p1_slow <= 1'b0; end
            if (hit_p2) begin p2_big <= 1'b0; p2_shr <= 1'b0; p2_slow <= 1'b0; end

            if (tick && active) begin
                // collect every box the ball touches
                for (ci = 0; ci < MAX_BOXES; ci = ci + 1) begin
                    if (hit[ci]) begin
                        box_on[ci] <= 1'b0;
                        case (box_type[ci*2 +: 2])
                            PU_BIG:
                                if (!last_hitter) begin p1_big <= 1'b1; p1_shr <= 1'b0; end
                                else              begin p2_big <= 1'b1; p2_shr <= 1'b0; end
                            PU_SHRINK:
                                if (!last_hitter) begin p2_shr <= 1'b1; p2_big <= 1'b0; end
                                else              begin p1_shr <= 1'b1; p1_big <= 1'b0; end
                            PU_FAST:
                                fast_pulse <= 1'b1;
                            default: // PU_SLOW
                                if (!last_hitter) p2_slow <= 1'b1;
                                else              p1_slow <= 1'b1;
                        endcase
                    end
                end

                // spawn interval: one new box each time the timer runs out
                if (spawn_t != 10'd0) begin
                    spawn_t <= spawn_t - 10'd1;
                end else if (!have_free) begin
                    spawn_t <= next_spawn;               // court full: skip this interval
                end else if (!overlap) begin             // else try another spot next frame
                    box_on[free_idx]          <= 1'b1;
                    box_x[free_idx*10 +: 10]  <= cand_x;
                    box_y[free_idx*10 +: 10]  <= cand_y;
                    box_type[free_idx*2 +: 2] <= cand_type;
                    last_type                 <= cand_type;
                    last_valid                <= 1'b1;
                    spawn_t                   <= next_spawn;
                end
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
