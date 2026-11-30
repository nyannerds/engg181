# Pong+ on the Altera DE1

This is Pong for the DE1 board (Cyclone II EP2C20F484C7), written in Verilog-2001 and shown on a monitor over VGA at 640x480, 60 Hz. On top of classic Pong it adds:

- **Paddle spin:** where the ball hits the paddle sets the return angle.
- **Rally speed-up:** the ball gets faster the longer a rally lasts.
- **1-player vs CPU mode** with 4 difficulty levels.
- **Power-ups:** Big Paddle, Shrink Opponent, Fast Ball and Slow Opponent.
- **Match flow:** title screen, serve, first to 7 wins, winner screen.
- **Scores** on screen and on the seven-segment displays.

## Controls

| Input | Function |
|---|---|
| KEY3 / KEY2 | P1 (left, blue) up / down |
| KEY1 / KEY0 | P2 (right, orange) up / down. Ignored in 1P mode |
| SW0 | Run (up) / pause (down). Flipping it up on the title screen starts a match |
| SW1 | 1 = 1 player vs CPU, 0 = 2 players |
| SW2 | Power-ups on |
| SW4–SW3 | CPU difficulty: 00 easy, 01 medium, 10 hard, 11 expert |
| SW9 | Reset |

| Output | Meaning |
|---|---|
| HEX3–2 / HEX1–0 | P1 score / P2 score |
| LEDR[0..2] / LEDG[0..2] | P1 / P2 effects: big, shrink, slow |
| LEDR9 | Fast ball active |
| LEDG[6:4] | Game state (debug): 0 title, 1 serve, 2 play, 3 point, 4 over |

## Power-ups

A box appears in the middle of the court every 8–12 s while the ball is in play. When the ball passes through the box, the player who hit the ball last gets the power-up.

| Box colour | Effect |
|---|---|
| Green | Your paddle is 1.5x taller for 6 s |
| Red | Opponent's paddle is half height for 6 s |
| Yellow | Ball moves at double speed until the next paddle hit |
| Blue | Opponent's paddle moves at half speed for 6 s |

## Build

Open `pong.qpf` in Quartus II 9.0 (or newer, as long as it supports Cyclone II). Run Compile, then program `pong.sof` with the Programmer (JTAG). Pin assignments are in `pong.qsf`.

## Simulate (ModelSim-Altera)

```
cd sim
vlib work
vlog +incdir+../src ../src/*.v tb_vga_sync.v tb_pong_game.v
vsim -c tb_vga_sync  -do "run -all; quit -f"
vsim -c tb_pong_game -do "run -all; quit -f"
```

- `tb_vga_sync` checks the VGA timing.
- `tb_pong_game` plays two full matches, with a bot on P1 against the CPU. It checks pausing, that the ball and paddles stay inside the court, power-up spawning and collection, scoring and the winner.

## Source layout (`src/`)

Each file holds several modules, grouped by layer.

| File | Module | Role |
|---|---|---|
| `pong_top.v` | `pong_top` | DE1 top level: clock divider, reset, input synchronisers, VGA output, HEX, LEDs |
| | `vga_sync` | 640x480 @ 60 Hz timing |
| | `seg7_decoder` | Seven-segment decoder |
| `pong_game.v` | `pong_game` | All game logic wired together (simulated on its own) |
| | `game_fsm` | Title, serve, play, point and game-over states; scores |
| | `ball_ctrl` | Ball motion, wall and paddle collisions, spin, speed-up |
| | `paddle_ctrl` | Paddle motion, height and speed |
| | `cpu_ai` | CPU opponent: reaction delay, speed cap, random aim error |
| | `powerup_ctrl` | Power-up spawning, collection and effect timers |
| | `lfsr16` | Pseudo-random source |
| `pong_video.v` | `renderer` | Pixel colour priority mux |
| | `text_overlay`, `char_rom` | Scores and on-screen messages (8x8 font scaled x4) |
| `pong_params.vh` | | All tunable constants (sizes, speeds, timers, win score) |
