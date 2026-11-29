# v1.3.0
Used a FSM to make a simple greedy algorithm for the chess bot. Works for the Bot being Black or White. Checks if each possible move is legal, then scores them (based on how much material you have and it's king safety). To check how much material you have, it adds the value of each piece. Pawns are 100, Knights are 320, Bishop 330, Rook 500, Queen 900, and a king in the corner is +30. 

# v1.2.3

Play with a PS/2 mouse. A pointer is drawn on the VGA board; clicking a square does what KEY[1] does there. The KEYs still work as before.

## Using the Mouse

- **Pointer:** a small white arrow with a black outline, drawn on top of the board. Its tip picks the square. Moving the mouse also moves the cursor, so HEX5 HEX4 and LEDR[3:0] show the square and piece under the pointer.
- **Left click:**

| Click on | Result |
|---|---|
| your own piece, nothing selected | selects it (HEX3 HEX2 show it) |
| the selected piece again | cancels the selection |
| another of your own pieces | selects that piece instead (new; KEY[1] does this too) |
| a legal destination | makes the move |
| any other square | nothing happens |

- **Promotion:** chosen with the KEYs as before (KEY[3] next piece, KEY[1] confirm, KEY[2] cancel). Clicks are ignored while the prompt is shown, and the cursor stays on the promotion square. The VGA draws the chosen piece.
- The mode menu after reset is still chosen with the KEYs. Clicks are also ignored while the bot thinks and after the game ends.

# v1.2.2
Bot partially complete
## Fixes

- **Merge conflict:** `rtl/chess.v` still contained four merge-conflict blocks (`<<<<<<<` … `>>>>>>>`), so Quartus and ModelSim could not compile it. They are resolved; the mode menu, bot and HEX code from v1.2.0 is kept.
- **VGA pins:** the 29 VGA signals had no pin location, so on the board they would have gone to random pins. `pins_de1_soc.qsf` now places `VGA_R/G/B[7:0]`, `VGA_HS`, `VGA_VS`, `VGA_BLANK_N`, `VGA_SYNC_N` and `VGA_CLK` on the DE1-SoC VGA pins.
- **Timing constraints:** `chess.sdc` now has `derive_pll_clocks`, so the 25 MHz pixel clock from the VGA adapter's PLL is checked. The VGA outputs are false paths, like the LEDs and HEX.
- **Start image:** the VGA adapter loaded `vga_adapter/black.mif`, which is 3-bit and 160x120, into a 9-bit, 320x240 frame buffer (Critical Warning). It now uses `MIF/black.mif`. The adapter's `y` port gets 8 bits instead of 9.
- **Tests:**
  - `scripts/verify.ps1` and `chess.mpf` now include the VGA adapter and the 26 sprite ROMs.
  - The simulations use the `altera_mf_ver` library, and `verify.ps1` copies the `MIF` folder so the ROMs load their pictures in simulation.

## Cleanup

- The 26 sprite ROMs (`rom_*.v`) moved from the project root to `rtl/vga_rom/`. Their pictures stay in `MIF/`.
- Removed unused files: `memory.v`, `memory_bb.v`, `memory.qip` (an old ROM that nothing used) and `vga_adapter/black.mif`.
- Removed `greybox_tmp/` (a temporary folder).

## Simulating the Top Level in ModelSim

The sprite ROMs and the VGA frame buffer are Intel `altsyncram` memories, so ModelSim needs the Intel library `altera_mf_ver`:

- Command: `vsim -L altera_mf_ver work.tb_moves`
- GUI: Simulate → Start Simulation → Libraries tab → add `altera_mf_ver`.

## Results

- `scripts/verify.ps1` passes: `tb_v101`, `tb_moves`, `tb_rules`, `tb_bot` and the board test, then the Quartus compile and the timing check.
- **Quartus Prime 18.1:** 5,661 / 32,070 ALMs (18 %), 110 / 397 RAM blocks (the frame buffer and the 26 sprite ROMs).
- **Timing (slow 85 °C model):**
  - CLOCK_50 meets 50 MHz with +6.306 ns setup and +0.338 ns hold slack.
  - The 25 MHz pixel clock has +32.010 ns setup and +0.406 ns hold slack.
  - No unconstrained paths and no critical warnings.
- **In simulation:** one frame of the drawing was dumped and checked: all 57,600 board pixels are written, a1 is a dark square, white is at the bottom, and after e2-e4 the pawn is drawn on e4.

# v1.2.1

VGA completely works. Added ROM files, edited the chess.v file to support VGA. Draws the board and updates once a piece is moved.

## Basic VGA

Drew all possible pieces and what board they would be on (White Rook on a Light square, White Rook on a Dark square, Black rook on a Dark square, Black rook on a Light Square). Converted all drawings to mif files. Tested the VGA on ModelSim and made sure it all makes sense. Should be able to display the board and the pieces.

# v1.2.0

Play against the computer. After every reset you choose two players (PVP) or a game against the bot (PVE) with the colour you want. This part adds the bot framework and a baseline bot that looks one move ahead.

## Choosing the Mode

After KEY[0] the game waits in a menu shown on HEX5–HEX0 (`U` stands for V):

| Display | Mode |
|---|---|
| `PUP` | two players |
| `PUE1St` | against the bot, you play white and move first |
| `PUE2nd` | against the bot, you play black; the bot opens as white |

KEY[3] shows the next mode, KEY[1] starts the game. The cursor does not move in the menu. Two players is shown first.

## Playing Against the Bot

- You move with the buttons as before. As soon as your move is made, the bot answers by itself; your buttons (except the cursor) are ignored while it thinks.
- **HEX1 HEX0:** `AI` while the bot thinks (about 20 µs, so it is barely visible).
- **HEX3–HEX0:** the bot's last move, for example `E7E5`, until you select a piece. After you select a piece, HEX3 HEX2 show your selection and HEX1 HEX0 show `CH` if you are in check.
- **`Er` on HEX1 HEX0:** the bot returned no move or an illegal one. This should never happen; the game then lets a person move for the bot.
- The bot always promotes to a queen. SW[2:0] is wired to the bot as the search depth, but the part 1 bot does not use it yet.

## How the Bot Plays (Part 1)

The bot tries every legal move, scores the position after each one and plays the best. Equal scores are broken by a pseudo-random bit, so games differ.

- **Score** (`evaluate`): material (pawn 100, knight 320, bishop 330, rook 500, queen 900) plus a small bonus or penalty for the square each piece stands on (centre knights, advanced pawns, a sheltered king …). Positive is good for white.
- It only looks one move ahead: it takes free material and promotes, but it does not see the opponent's reply.

# v1.1.3
Full chess rules: castling, en passant, promotion with a choice of piece, king safety, check, checkmate, stalemate, the 50-move rule and insufficient material.

- **Castling:** select the king and confirm on the square two columns away (g1/c1 or g8/c8); the rook moves by itself.
- **En passant:** select the pawn and confirm on the empty square behind the enemy pawn; the captured pawn is removed.

### Choosing the Promotion Piece

When a pawn is moved to the last row, the move is not made yet. HEX1 shows `P` and HEX0 shows the piece that will be chosen, starting with the queen:

| Button | Action |
|---|---|
| KEY[3] | next piece: `q` queen → `r` rook → `b` bishop → `n` knight → `q` queen |
| KEY[1] | make the move with the piece shown |
| KEY[2] | cancel the move; the pawn stays selected |

The cursor does not move while the prompt is shown.

## Display

- **HEX5 HEX4:** cursor square, for example `E2`.
- **HEX3 HEX2:** selected square, blank when nothing is selected.
- **HEX1 HEX0:** `CH` when the side to move is in check; `P` + `q`/`r`/`b`/`n` while choosing a promotion piece.
- **HEX3–HEX0 after the game ends:**

| Word | Result |
|---|---|
| `nAtE` | checkmate; LEDR[8] shows the winner |
| `StAL` | stalemate (draw) |
| `dr50` | draw by the 50-move rule |
| `drIn` | draw by insufficient material |

- **LEDR[3:0]:** piece on the cursor square. **LEDR[4]:** reset active. **LEDR[5]:** piece selected. **LEDR[6]:** `move_legal`. **LEDR[7]:** game over. **LEDR[8]:** winner (0 white, 1 black), only after checkmate. **LEDR[9]:** side to move.

# v1.1.2

- Added Milestone1.pdf.

# v1.1.1

- Fixed an issue where ModelSim failed to load the project.
- Fixed an issue where the properties of the chess.mpf file were incomplete and fields were missing.

# v1.1.0

Basic piece movement with the push buttons.

## Controls

- **KEY[3]:** move the cursor one column right; from column h it wraps back to a.
- **KEY[2]:** move the cursor one row up; from row 8 it wraps back to row 1.
- **KEY[1]:** confirm. With nothing selected it selects the piece under the cursor (only a piece of the side to move). On a legal destination it makes the move. On the selected square itself it cancels the selection. Anything else is ignored.
- **KEY[0]:** reset to a new game.

## Display

- **HEX5 HEX4:** cursor square, for example `E2`.
- **HEX3 HEX2:** selected square, blank when nothing is selected.
- **LEDR[3:0]:** piece on the cursor square. **LEDR[4]:** reset active. **LEDR[5]:** piece selected. **LEDR[6]:** `move_legal`. **LEDR[7]:** game over. **LEDR[8]:** winner (0 white, 1 black). **LEDR[9]:** side to move.

## Move Rules

- Every piece moves in its normal pattern. Bishops, rooks, queens and the pawn's double step cannot jump over pieces.
- A piece cannot land on a piece of its own colour; landing on an enemy piece captures it.
- Not implemented: castling, en passant, promotion, and check. A king can be left attacked; the game ends when a king is captured, and the capturing side is the winner.

## Signals for the VGA Display

`chess_game` outputs `cursor_square`, `piece_selected`, `selected_square`, `move_legal` (1 when the selected piece may move to the cursor square), `legal_targets` (64 bits, bit N = the selected piece may move to square N), `game_over` and `winner`.

## New Files

- `rtl/move_checker.v`: combinational legality check for one from/to pair.
- `rtl/chess_game.v`: cursor, selection, legal-target scan and move execution.
- `rtl/button_press.v`: synchronizer, debounce and one pulse per press.
- `sim/tb_moves.v`: self-checking test (random boards against a reference model, then a game played with the buttons).

# v1.0.1

- Added DE1-SoC pin assignments and 50 MHz timing constraints.
- Separated hardware sources (`rtl/`) from testbenches (`sim/`) and updated Quartus and ModelSim paths.
- Added an asynchronous-assert, synchronous-release reset synchronizer; LEDR[4] indicates active reset.
- Moved testbench reset release away from rising clock edges.

# v1.0.0

## Current Features

- Initialize and reset the board to the standard starting position.
- Read or write one square at a time, and output the full board as a 256-bit signal.
- Store the side to move, castling rights, en passant information, and halfmove counter.
- Select a square using switches and display its piece code on LEDs.
- Include ModelSim testbenches for board reads, writes, and reset.

## Board and Piece Representation

The board contains 64 squares, numbered from **A1 = 0** to **H8 = 63**:

`square_index = row * 8 + column`

Each square uses 4 bits:

- **Bit 3:** color — `0` for white, `1` for black.
- **Bits 2–0:** piece type — `0` empty, `1` pawn, `2` knight, `3` bishop, `4` rook, `5` queen, `6` king.

For example, a white pawn is `0001`, and a black king is `1110`.
