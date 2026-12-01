// pong_params.vh
// Shared constants for the Pong design. `include this INSIDE a module body.
// All game coordinates are in VGA pixels (640x480), origin at top-left.

// ---- Screen / court -------------------------------------------------------
localparam SCREEN_W   = 640;
localparam SCREEN_H   = 480;
localparam WALL_T     = 4;     // wall thickness
localparam COURT_TOP  = 44;    // first playable row (top wall is 40..43)
localparam COURT_BOT  = 472;   // first row of bottom wall (472..475)

// ---- Paddles --------------------------------------------------------------
localparam PADDLE_W        = 8;
localparam P1_X            = 24;    // left edge of P1 (left) paddle
localparam P2_X            = 608;   // left edge of P2 (right) paddle
localparam PADDLE_H_SMALL  = 32;    // "Shrink" power-up
localparam PADDLE_H_NORMAL = 64;
localparam PADDLE_H_BIG    = 96;    // "Big Paddle" power-up
localparam PADDLE_SPEED    = 6;     // px per frame (halved by "Slow")

// ---- Ball -----------------------------------------------------------------
localparam BALL_SIZE        = 8;
localparam BALL_BASE_SPEED  = 3;    // horizontal px per frame at serve
localparam BALL_MAX_SPEED   = 8;    // cap for rally speed-up
localparam BALL_FAST_CAP    = 12;   // cap while "Fast Ball" is active
localparam HITS_PER_SPEEDUP = 4;    // +1 speed every N paddle hits
localparam MAX_DY           = 5;    // steepest vertical speed from spin

// ---- Power-ups ------------------------------------------------------------
localparam MAX_BOXES          = 5;    // boxes on court at once (ports are sized for 5)
localparam BOX_SIZE           = 40;   // big enough to be easy to hit
localparam SPAWN_BASE_FRAMES  = 480;  // a new box every 8..12 s (+ random 0..255) until MAX_BOXES
localparam FIRST_SPAWN_FRAMES = 300;  // first box 5 s into a match
localparam PU_BIG    = 2'd0;  // your paddle grows
localparam PU_SHRINK = 2'd1;  // opponent paddle shrinks
localparam PU_FAST   = 2'd2;  // ball speed x2 until next paddle hit
localparam PU_SLOW   = 2'd3;  // opponent paddle moves at half speed

// ---- Match flow -----------------------------------------------------------
localparam WIN_SCORE    = 5;
localparam SERVE_DELAY  = 60;   // frames before the ball launches
localparam POINT_DELAY  = 45;   // frames after a point before next serve
localparam OVER_LOCKOUT = 60;   // frames before game-over accepts a key

localparam S_TITLE = 3'd0;
localparam S_SERVE = 3'd1;
localparam S_PLAY  = 3'd2;
localparam S_POINT = 3'd3;
localparam S_OVER  = 3'd4;
localparam S_READY = 3'd5;   // after a point: waits for a key before the next serve
