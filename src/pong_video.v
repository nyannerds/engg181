// pong_video.v - per-pixel drawing.
// Modules: renderer (colour priority mux), text_overlay, char_rom

// ======================================================================
// ====== renderer ======
// ======================================================================

// Decides the colour of the current pixel from object positions.
// No framebuffer: everything is computed on the fly while the beam scans.
// Priority (top to bottom): text, scores, effect icons, ball, power-up box,
// paddles, centre line, walls, background.
module renderer (
    input  wire [9:0]         x,
    input  wire [9:0]         y,
    input  wire               show_ball,   // ball + box visible (in a match)
    input  wire signed [10:0] ball_x,
    input  wire [9:0]         ball_y,
    input  wire               ball_fast,
    input  wire [9:0]         p1_y,
    input  wire [6:0]         p1_h,
    input  wire [9:0]         p2_y,
    input  wire [6:0]         p2_h,
    input  wire [4:0]         box_on,      // 5 power-up box slots
    input  wire [49:0]        box_x,       // slot i at [10*i +: 10]
    input  wire [49:0]        box_y,
    input  wire [9:0]         box_type,    // slot i at [2*i +: 2]
    input  wire [2:0]         p1_fx,       // {slow, shrink, big}
    input  wire [2:0]         p2_fx,
    input  wire               text_on,
    input  wire               score_on,
    output reg  [11:0]        rgb          // {R[3:0], G[3:0], B[3:0]}
);
`include "pong_params.vh"

    // ---- colours --------------------------------------------------------
    localparam C_BG      = 12'h002;
    localparam C_WALL    = 12'hAAA;
    localparam C_CENTER  = 12'h556;
    localparam C_P1      = 12'h4AF;   // blue
    localparam C_P1_SLOW = 12'h246;
    localparam C_P2      = 12'hF62;   // orange
    localparam C_P2_SLOW = 12'h631;
    localparam C_BALL    = 12'hFFF;
    localparam C_FAST    = 12'hFF0;
    localparam C_TEXT    = 12'hFFF;
    localparam C_BIG     = 12'h0F0;
    localparam C_SHRINK  = 12'hF22;
    localparam C_FASTPU  = 12'hFF0;
    localparam C_SLOW    = 12'h28F;

    // ---- court ----------------------------------------------------------
    wire wall = ((y >= COURT_TOP - WALL_T) && (y < COURT_TOP)) ||
                ((y >= COURT_BOT) && (y < COURT_BOT + WALL_T));

    wire [9:0] cy = y - COURT_TOP;
    wire center = (x >= 318) && (x < 322) &&
                  (y >= COURT_TOP) && (y < COURT_BOT) && !cy[3];

    // ---- paddles --------------------------------------------------------
    wire pad1 = (x >= P1_X) && (x < P1_X + PADDLE_W) &&
                (y >= p1_y) && (y < p1_y + p1_h);
    wire pad2 = (x >= P2_X) && (x < P2_X + PADDLE_W) &&
                (y >= p2_y) && (y < p2_y + p2_h);

    // ---- ball -----------------------------------------------------------
    wire signed [10:0] xs = $signed({1'b0, x});
    wire ball = show_ball && (xs >= ball_x) && (xs < ball_x + BALL_SIZE) &&
                (y >= ball_y) && (y < ball_y + BALL_SIZE);

    // ---- power-up boxes (square ring with a dot in the middle) ---------
    localparam BOX_RING = 8;                    // ring thickness
    localparam BOX_MID  = BOX_SIZE / 2;         // dot is 8x8 around the centre
    reg        box;
    reg [11:0] box_col;
    reg [9:0]  bxr, byr;
    integer    bi;
    always @* begin
        box     = 1'b0;
        box_col = C_BG;
        for (bi = 0; bi < MAX_BOXES; bi = bi + 1) begin
            bxr = x - box_x[bi*10 +: 10];
            byr = y - box_y[bi*10 +: 10];
            if (show_ball && box_on[bi] &&
                (x >= box_x[bi*10 +: 10]) && (bxr < BOX_SIZE) &&
                (y >= box_y[bi*10 +: 10]) && (byr < BOX_SIZE) &&
                !((bxr >= BOX_RING) && (bxr < BOX_SIZE - BOX_RING) &&
                  (byr >= BOX_RING) && (byr < BOX_SIZE - BOX_RING) &&
                  !((bxr >= BOX_MID - 4) && (bxr < BOX_MID + 4) &&
                    (byr >= BOX_MID - 4) && (byr < BOX_MID + 4)))) begin
                box = 1'b1;
                case (box_type[bi*2 +: 2])
                    PU_BIG:    box_col = C_BIG;
                    PU_SHRINK: box_col = C_SHRINK;
                    PU_FAST:   box_col = C_FASTPU;
                    default:   box_col = C_SLOW;
                endcase
            end
        end
    end

    // ---- active-effect icons in the top bar -----------------------------
    // slot 0 = big (green), 1 = shrink (red), 2 = slow (blue)
    wire icon_row = (y >= 12) && (y < 24);
    wire [2:0] p1_slot, p2_slot;
    assign p1_slot[0] = icon_row && (x >= 40)  && (x < 52);
    assign p1_slot[1] = icon_row && (x >= 56)  && (x < 68);
    assign p1_slot[2] = icon_row && (x >= 72)  && (x < 84);
    assign p2_slot[0] = icon_row && (x >= 556) && (x < 568);
    assign p2_slot[1] = icon_row && (x >= 572) && (x < 584);
    assign p2_slot[2] = icon_row && (x >= 588) && (x < 600);
    wire [2:0] slot   = (p1_slot & p1_fx) | (p2_slot & p2_fx);

    // ---- priority mux ---------------------------------------------------
    always @* begin
        if (text_on)        rgb = C_TEXT;
        else if (score_on)  rgb = C_TEXT;
        else if (slot[0])   rgb = C_BIG;
        else if (slot[1])   rgb = C_SHRINK;
        else if (slot[2])   rgb = C_SLOW;
        else if (ball)      rgb = ball_fast ? C_FAST : C_BALL;
        else if (box)       rgb = box_col;
        else if (pad1)      rgb = p1_fx[2] ? C_P1_SLOW : C_P1;
        else if (pad2)      rgb = p2_fx[2] ? C_P2_SLOW : C_P2;
        else if (center)    rgb = C_CENTER;
        else if (wall)      rgb = C_WALL;
        else                rgb = C_BG;
    end
endmodule

// ======================================================================
// ====== text_overlay ======
// ======================================================================

// Draws the scores (top bar) and the centred messages (title, paused,
// winner). Characters are 8x8 font cells scaled x4 -> 32x32 pixels.
module text_overlay (
    input  wire [9:0] x,
    input  wire [9:0] y,
    input  wire [2:0] state,
    input  wire       run,       // SW0
    input  wire       winner,
    input  wire [3:0] score1,
    input  wire [3:0] score2,
    output wire       text_on,   // message pixel
    output wire       score_on   // score digit pixel
);
`include "pong_params.vh"

    // ---- messages -------------------------------------------------------
    localparam M_NONE = 4'd0,  M_PONG = 4'd1,  M_PRESS = 4'd2, M_SW0  = 4'd3,
               M_2P   = 4'd4,  M_P1W  = 4'd5,  M_P2W   = 4'd6, M_PAUSE = 4'd7;

    function [95:0] msg_str;   // right-aligned: last char in bits [7:0]
        input [3:0] id;
        case (id)
            M_PONG:  msg_str = "PONG";
            M_PRESS: msg_str = "PRESS A KEY";
            M_SW0:   msg_str = "SW0 UP";
            M_2P:    msg_str = "2 PLAYER";
            M_P1W:   msg_str = "P1 WINS";
            M_P2W:   msg_str = "P2 WINS";
            M_PAUSE: msg_str = "PAUSED";
            default: msg_str = 96'd0;
        endcase
    endfunction

    function [3:0] msg_len;
        input [3:0] id;
        case (id)
            M_PONG:  msg_len = 4'd4;
            M_PRESS: msg_len = 4'd11;
            M_SW0:   msg_len = 4'd6;
            M_2P:    msg_len = 4'd8;
            M_P1W:   msg_len = 4'd7;
            M_P2W:   msg_len = 4'd7;
            M_PAUSE: msg_len = 4'd6;
            default: msg_len = 4'd0;
        endcase
    endfunction

    // which message goes on each of the three lines
    reg [3:0] m_a, m_b, m_c;
    always @* begin
        m_a = M_NONE; m_b = M_NONE; m_c = M_NONE;
        case (state)
            S_TITLE: begin
                m_a = M_PONG;
                m_b = run ? M_PRESS : M_SW0;
                m_c = M_2P;
            end
            S_OVER: begin
                m_a = winner ? M_P2W : M_P1W;
                m_b = M_PRESS;
            end
            S_READY: begin
                m_c = run ? M_PRESS : M_PAUSE;   // below the parked ball
            end
            default:
                if (!run) m_b = M_PAUSE;
        endcase
    end

    // ---- switch hints (title screen only) --------------------------------
    // Smaller text: the 8x8 font scaled x2 -> 16x16 cells, up to 40 per line.
    function [191:0] hint_str;   // right-aligned, like msg_str
        input [1:0] id;
        case (id)
            2'd1:    hint_str = "SW0 UP RUN DOWN PAUSE";
            2'd2:    hint_str = "SW1 UP POWER UPS ON";
            2'd3:    hint_str = "SW9 UP RESET";
            default: hint_str = 192'd0;
        endcase
    endfunction

    function [4:0] hint_len;
        input [1:0] id;
        case (id)
            2'd1:    hint_len = 5'd21;
            2'd2:    hint_len = 5'd19;
            2'd3:    hint_len = 5'd12;
            default: hint_len = 5'd0;
        endcase
    endfunction

    // hint bands: 384..399, 408..423, 432..447
    wire       title  = (state == S_TITLE);
    wire       in_h1  = title && (y >= 384) && (y < 400);
    wire       in_h2  = title && (y >= 408) && (y < 424);
    wire       in_h3  = title && (y >= 432) && (y < 448);
    wire [1:0] hid    = in_h1 ? 2'd1 : in_h2 ? 2'd2 : in_h3 ? 2'd3 : 2'd0;
    wire [9:0] hly    = in_h1 ? y - 10'd384 : in_h2 ? y - 10'd408 : y - 10'd432;

    wire [4:0]   hlen    = hint_len(hid);
    wire [191:0] hstr    = hint_str(hid);
    wire [9:0]   hx0     = 10'd320 - {2'b00, hlen, 3'b000};     // centred
    wire [9:0]   hx1     = hx0 + {1'b0, hlen, 4'b0000};
    wire         in_hint = (hid != 2'd0) && (x >= hx0) && (x < hx1);
    wire [9:0]   hmx     = x - hx0;
    wire [4:0]   hcpos   = hlen - 5'd1 - hmx[8:4];              // index from the right
    wire [7:0]   hint_ch = hstr[{hcpos, 3'b000} +: 8];

    // line bands: A 160..191, B 240..271, C 320..351
    wire in_a = (y >= 160) && (y < 192);
    wire in_b = (y >= 240) && (y < 272);
    wire in_c = (y >= 320) && (y < 352);

    reg [3:0] msg;
    reg [9:0] ly;
    always @* begin
        if (in_a)      begin msg = m_a;    ly = y - 10'd160; end
        else if (in_b) begin msg = m_b;    ly = y - 10'd240; end
        else if (in_c) begin msg = m_c;    ly = y - 10'd320; end
        else           begin msg = M_NONE; ly = 10'd0;       end
    end

    wire [3:0]  len    = msg_len(msg);
    wire [95:0] str    = msg_str(msg);
    wire [9:0]  xstart = 10'd320 - {2'b00, len, 4'b0000};   // centred
    wire [9:0]  xend   = xstart + {1'b0, len, 5'b00000};
    wire        in_msg = (msg != M_NONE) && (x >= xstart) && (x < xend);
    wire [9:0]  mx     = x - xstart;
    wire [3:0]  idx    = mx[8:5];
    wire [3:0]  cpos   = len - 4'd1 - idx;          // index from the right
    wire [7:0]  msg_ch = str[{cpos, 3'b000} +: 8];

    // ---- scores ---------------------------------------------------------
    // P1 at x 224..287, P2 at x 352..415, y 4..35 (two characters each)
    wire in_sband = (y >= 4) && (y < 36);
    wire in_s1    = in_sband && (x >= 224) && (x < 288);
    wire in_s2    = in_sband && (x >= 352) && (x < 416);
    wire [9:0] sx = in_s1 ? x - 10'd224 : x - 10'd352;
    wire [9:0] sy = y - 10'd4;
    wire [3:0] sc = in_s1 ? score1 : score2;
    wire       sc_tens = (sc >= 4'd10);
    wire [3:0] sc_ones = sc_tens ? sc - 4'd10 : sc;
    wire [7:0] score_ch = sx[5] ? (8'h30 + {4'd0, sc_ones})   // "0" + ones
                                : (sc_tens ? "1" : " ");

    // ---- one shared font ROM -------------------------------------------
    wire       use_score = in_s1 || in_s2;
    wire [7:0] ch  = use_score ? score_ch : in_hint ? hint_ch : msg_ch;
    wire [2:0] row = use_score ? sy[4:2]  : in_hint ? hly[3:1] : ly[4:2];
    wire [2:0] col = use_score ? sx[4:2]  : in_hint ? hmx[3:1] : mx[4:2];
    wire [7:0] bits;

    char_rom u_font (.ch(ch), .row(row), .bits(bits));

    wire pix = bits[3'd7 - col];
    assign text_on  = (in_msg || in_hint) && pix;
    assign score_on = use_score && pix;
endmodule

// ======================================================================
// ====== char_rom ======
// ======================================================================

// 5x7 font in an 8x8 cell, only the characters the game needs.
// Input is the ASCII code; output row bit 7 is the leftmost pixel.
// Each glyph is 7 rows x 5 bits, written top row first.
module char_rom (
    input  wire [7:0] ch,
    input  wire [2:0] row,
    output wire [7:0] bits
);
    reg [34:0] g;

    always @* begin
        case (ch)
            "0": g = 35'b01110_10001_10011_10101_11001_10001_01110;
            "1": g = 35'b00100_01100_00100_00100_00100_00100_01110;
            "2": g = 35'b01110_10001_00001_00010_00100_01000_11111;
            "3": g = 35'b11111_00010_00100_00010_00001_10001_01110;
            "4": g = 35'b00010_00110_01010_10010_11111_00010_00010;
            "5": g = 35'b11111_10000_11110_00001_00001_10001_01110;
            "6": g = 35'b00110_01000_10000_11110_10001_10001_01110;
            "7": g = 35'b11111_00001_00010_00100_01000_01000_01000;
            "8": g = 35'b01110_10001_10001_01110_10001_10001_01110;
            "9": g = 35'b01110_10001_10001_01111_00001_00010_01100;
            "A": g = 35'b01110_10001_10001_11111_10001_10001_10001;
            "C": g = 35'b01110_10001_10000_10000_10000_10001_01110;
            "D": g = 35'b11100_10010_10001_10001_10001_10010_11100;
            "E": g = 35'b11111_10000_10000_11110_10000_10000_11111;
            "G": g = 35'b01110_10001_10000_10111_10001_10001_01111;
            "I": g = 35'b01110_00100_00100_00100_00100_00100_01110;
            "K": g = 35'b10001_10010_10100_11000_10100_10010_10001;
            "L": g = 35'b10000_10000_10000_10000_10000_10000_11111;
            "N": g = 35'b10001_10001_11001_10101_10011_10001_10001;
            "O": g = 35'b01110_10001_10001_10001_10001_10001_01110;
            "P": g = 35'b11110_10001_10001_11110_10000_10000_10000;
            "R": g = 35'b11110_10001_10001_11110_10100_10010_10001;
            "S": g = 35'b01111_10000_10000_01110_00001_00001_11110;
            "T": g = 35'b11111_00100_00100_00100_00100_00100_00100;
            "U": g = 35'b10001_10001_10001_10001_10001_10001_01110;
            "V": g = 35'b10001_10001_10001_10001_10001_01010_00100;
            "W": g = 35'b10001_10001_10001_10101_10101_10101_01010;
            "Y": g = 35'b10001_10001_01010_00100_00100_00100_00100;
            default: g = 35'd0;   // space and anything unknown
        endcase
    end

    reg [4:0] r5;
    always @* begin
        case (row)
            3'd0: r5 = g[34:30];
            3'd1: r5 = g[29:25];
            3'd2: r5 = g[24:20];
            3'd3: r5 = g[19:15];
            3'd4: r5 = g[14:10];
            3'd5: r5 = g[9:5];
            3'd6: r5 = g[4:0];
            default: r5 = 5'd0;
        endcase
    end

    assign bits = {1'b0, r5, 2'b00};
endmodule
