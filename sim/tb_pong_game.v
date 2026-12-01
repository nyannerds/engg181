// tb_pong_game.v - plays whole matches of the game logic with a fast tick.
// Both paddles are driven by simple bots that track the ball (P2 is slower).
// Checks: title -> start, pause freezes the ball, ball and paddles stay in
// the court, rallies happen (paddle hits), power-ups spawn, the match ends
// at WIN_SCORE, and game over returns to the title on a key press.
module tb_pong_game;
`include "pong_params.vh"

    reg clk = 0;
    always #5 clk = ~clk;

    // a "frame" every 8 clocks keeps the simulation fast
    reg [2:0] div = 0;
    always @(posedge clk) div <= div + 1;
    wire tick = (div == 0);

    reg        rst = 1;
    reg [3:0]  key = 0;
    reg        sw_run = 1, sw_pu = 1;
    integer    bot2_period = 7;   // P2 bot reacts every N frames
    reg        bot_on = 0;

    wire [2:0] state;
    wire [3:0] score1, score2;
    wire winner, ball_fast;
    wire [4:0] box_on;
    wire signed [10:0] ball_x;
    wire [9:0] ball_y, p1_y, p2_y;
    wire [49:0] box_x, box_y;
    wire [6:0] p1_h, p2_h;
    wire [9:0] box_type;
    wire [2:0] p1_fx, p2_fx;

    pong_game dut (
        .clk(clk), .rst(rst), .tick(tick), .key(key),
        .sw_run(sw_run), .sw_pu(sw_pu),
        .state(state), .score1(score1), .score2(score2), .winner(winner),
        .ball_x(ball_x), .ball_y(ball_y), .ball_fast(ball_fast),
        .p1_y(p1_y), .p1_h(p1_h), .p2_y(p2_y), .p2_h(p2_h),
        .box_on(box_on), .box_x(box_x), .box_y(box_y), .box_type(box_type),
        .p1_fx(p1_fx), .p2_fx(p2_fx)
    );

    // ---- P1 bot: follow the ball, but aim with the paddle edge so it puts
    // spin on returns (a flat return is too easy to catch) -------------
    integer bot_cnt = 0;
    integer aim;
    always @(posedge clk) if (tick && bot_on) begin
        bot_cnt = bot_cnt + 1;
        aim = (dut.u_ball.serve_cnt[0] ? 1 : -1) * (p1_h / 2 - 6);
        if (bot_cnt % 3 == 0) begin
            if (ball_y + 4 + 4 < p1_y + p1_h/2 + aim)      key[3:2] <= 2'b10;
            else if (ball_y + 4 > p1_y + p1_h/2 + aim + 4) key[3:2] <= 2'b01;
            else                                           key[3:2] <= 2'b00;
        end
    end

    // ---- P2 bot: plain tracking, slower than P1 so points get decided ----
    integer bot2_cnt = 0;
    always @(posedge clk) if (tick && bot_on) begin
        bot2_cnt = bot2_cnt + 1;
        if (bot2_cnt % bot2_period == 0) begin
            if (ball_y + 4 + 4 < p2_y + p2_h/2)      key[1:0] <= 2'b10;
            else if (ball_y + 4 > p2_y + p2_h/2 + 4) key[1:0] <= 2'b01;
            else                                     key[1:0] <= 2'b00;
        end
    end

    // ---- monitors -------------------------------------------------------
    integer steep = 0, errors = 0, hits = 0, spawns = 0, collects = 0, fx_seen = 0, fast_seen = 0;
    integer j, nb, max_boxes = 0;
    reg dir_d = 0;
    reg [4:0] box_d = 0;
    always @(posedge clk) if (!rst) begin
        dir_d <= dut.ball_dir;
        box_d <= box_on;
        if (state == S_PLAY && dut.u_ball.moving && dir_d != dut.ball_dir) begin
            hits = hits + 1;
            if (dut.u_ball.dy >= 3 || dut.u_ball.dy <= -3) steep = steep + 1;
        end
        nb = 0;
        for (j = 0; j < 5; j = j + 1) begin
            if (box_on[j] && !box_d[j]) spawns = spawns + 1;
            if (box_on[j]) nb = nb + 1;
        end
        if (nb > max_boxes) max_boxes = nb;
        if (tick && dut.playing && dut.u_pu.hit_box) collects = collects + 1;
        if (p1_fx != 0 || p2_fx != 0) fx_seen = 1;
        if (ball_fast) fast_seen = 1;
        if (ball_y < COURT_TOP || ball_y > COURT_BOT - BALL_SIZE) begin
            $display("FAIL ball_y out of court: %0d", ball_y); errors = errors + 1;
        end
        if (p1_y < COURT_TOP || p1_y + p1_h > COURT_BOT || p2_y < COURT_TOP || p2_y + p2_h > COURT_BOT) begin
            $display("FAIL paddle out of court p1=%0d/%0d p2=%0d/%0d", p1_y, p1_h, p2_y, p2_h);
            errors = errors + 1;
        end
    end

    task wait_ticks(input integer n);
        integer i;
        begin
            for (i = 0; i < 8 * n; i = i + 1) @(posedge clk);
        end
    endtask

    task press_key;
        begin
            key[3] = 1; wait_ticks(3); key[3] = 0; wait_ticks(3);
        end
    endtask

    integer t, match, ready_waits = 0;
    reg signed [10:0] bx_saved;

    initial begin
        repeat (20) @(posedge clk);
        rst = 0;
        wait_ticks(5);
        if (state !== S_TITLE) begin $display("FAIL not in TITLE after reset"); errors = errors + 1; end

        for (match = 0; match < 2; match = match + 1) begin
            // ---- start a match --------------------------------------------
            press_key;
            if (state !== S_SERVE) begin $display("FAIL key did not start match (state %0d)", state); errors = errors + 1; end
            bot_on = 1;

            // ---- pause test (first match only) ----------------------------
            if (match == 0) begin
                wait (state == S_PLAY);
                wait_ticks(10);
                sw_run = 0;
                wait_ticks(2);
                bx_saved = ball_x;
                wait_ticks(100);
                if (ball_x !== bx_saved) begin $display("FAIL ball moved while paused"); errors = errors + 1; end
                sw_run = 1;
            end

            // ---- play until game over -------------------------------------
            t = 0;
            while (state != S_OVER && t < 400000) begin
                if (state == S_READY) begin
                    // after a point the game must wait for a key press
                    bot_on = 0; key = 0;
                    bx_saved = ball_x;
                    wait_ticks(120);
                    if (state !== S_READY || ball_x !== bx_saved) begin
                        $display("FAIL next point started without a key press"); errors = errors + 1;
                    end
                    press_key;
                    bot_on = 1;
                    ready_waits = ready_waits + 1;
                end else begin
                    wait_ticks(1); t = t + 1;
                end
            end
            bot_on = 0; key = 0;
            if (state !== S_OVER) begin
                $display("FAIL match %0d did not finish (score %0d-%0d)", match, score1, score2); errors = errors + 1;
            end else begin
                $display("match %0d over: P1 %0d - P2 %0d, winner P%0d, %0d frames",
                         match, score1, score2, winner + 1, t);
                if (!((score1 == WIN_SCORE && winner == 0) || (score2 == WIN_SCORE && winner == 1))) begin
                    $display("FAIL winner/score mismatch"); errors = errors + 1;
                end
            end

            // ---- back to title --------------------------------------------
            wait_ticks(OVER_LOCKOUT + 5);
            press_key;
            if (state !== S_TITLE) begin $display("FAIL game over did not return to TITLE"); errors = errors + 1; end
            bot2_period = 4;    // second match: faster P2 bot
        end

        $display("steep returns=%0d  paddle hits=%0d  box spawns=%0d  max boxes at once=%0d  collected=%0d  effect seen=%0d  fast seen=%0d",
                 steep, hits, spawns, max_boxes, collects, fx_seen, fast_seen);
        if (hits < 10)   begin $display("FAIL too few paddle hits"); errors = errors + 1; end
        $display("points waited for a key press=%0d", ready_waits);
        if (ready_waits == 0) begin $display("FAIL READY state never reached"); errors = errors + 1; end
        if (spawns == 0) begin $display("FAIL no power-up ever spawned"); errors = errors + 1; end

        if (errors == 0) $display("PASS tb_pong_game");
        else             $display("FAILED with %0d errors", errors);
        $finish;
    end
endmodule
