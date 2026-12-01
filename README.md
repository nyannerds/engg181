# Pong+ on the Altera DE1

This is Pong for the DE1 board (Cyclone II EP2C20F484C7), written in Verilog-2001 and shown on a monitor over VGA at 640x480, 60 Hz. On top of classic Pong it adds:

- **Paddle spin:** where the ball hits the paddle sets the return angle, with a small random wobble on every return.
- **Rally speed-up:** the ball gets faster the longer a rally lasts.
- **2-player** head-to-head.
- **Power-ups:** Big Paddle, Shrink Opponent, Fast Ball and Slow Opponent.
- **Match flow:** title screen, serve, first to 7 wins, winner screen. After each point the ball waits at the centre until a button is pressed.
- **Scores** on screen and on the seven-segment displays.

## Controls

| Input | Function |
|---|---|
| PB3 / PB2 | P1 (left, blue) up / down |
| PB1 / PB0 | P2 (right, orange) up / down |
| SW0 | Run (up) / pause (down). Flipping it up on the title screen starts a match |
| SW1 | Power-ups on |
| SW9 | Reset |

| Output | Meaning |
|---|---|
| HEX3–2 / HEX1–0 | P1 score / P2 score |
| LEDR[0..2] / LEDG[0..2] | P1 / P2 effects: big, shrink, slow |
| LEDR9 | Fast ball active |
| LEDG[6:4] | Game state (debug): 0 title, 1 serve, 2 play, 3 point, 4 over, 5 ready |

## Power-ups

The first box appears 5 s into a match, then a new one every 8–12 s, up to 5 on the court at once. A box stays until the ball passes through it (it does not time out and survives points), and then the player who hit the ball last gets the power-up. Every effect ends as soon as the ball is hit again (a paddle effect ends when that paddle next returns the ball; a miss ends it too), and two boxes in a row are never the same type.

| Box colour | Effect |
|---|---|
| Green | Your paddle is 1.5x taller until it next hits the ball |
| Red | Opponent's paddle is half height until it next hits the ball |
| Yellow | Ball moves at double speed until the next paddle hit |
| Blue | Opponent's paddle moves at half speed until it next hits the ball |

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
- `tb_pong_game` plays two full matches, with a bot on each paddle. It checks pausing, that the ball and paddles stay inside the court, power-up spawning and collection, scoring and the winner.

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
| | `powerup_ctrl` | Power-up spawning, collection and effect timers |
| | `lfsr16` | Pseudo-random source |
| `pong_video.v` | `renderer` | Pixel colour priority mux |
| | `text_overlay`, `char_rom` | Scores and on-screen messages (8x8 font scaled x4) |
| `pong_params.vh` | | All tunable constants (sizes, speeds, timers, win score) |
