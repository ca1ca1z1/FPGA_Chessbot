// tb_moves.v
// Self-checking test for piece movement through the top level.
//
// Part 1: move_checker alone, on random boards (castling and en passant
//         switched off). Every from/to pair for both sides is compared against
//         a separately written reference model of the piece rules.
// Part 2: two short games played with the KEY buttons:
//         cursor wrap, select / cancel, illegal attempts, moves, captures,
//         check ("CH" on HEX1 HEX0), checkmate ("nAtE", LEDs) and reset.
// Part 3: positions loaded into the board registers, to check the promotion
//         prompt ("P" + q/r/b/n, KEY3 next, KEY2 cancel, KEY1 confirm) and the
//         result words "StAL", "dr50" and "drIn".
// Part 4: the mode menu after reset ("PUP", "PUE1St", "PUE2nd") and a short
//         game against the bot as black: "AI" while it thinks, its move on HEX3-HEX0.
// Parts 1-3 choose two players (KEY1 in the menu) after every reset.
// The full rules are tested in tb_rules.v, the bot in tb_bot.v.
`timescale 1ns/1ps

module tb_moves;

    reg clk = 0;
    always #10 clk = ~clk;

    reg  [3:0] keys = 4'b1111;
    wire [9:0] leds;
    wire [6:0] hex0, hex1, hex2, hex3, hex4, hex5;
    reg        passed = 0;
    tri1       ps2_clk, ps2_dat;                // PS/2 port with pull-ups, no mouse plugged in

    // Short debounce so a button press only needs a few clocks.
    chess #(.DEBOUNCE_BITS(2)) dut (
        .CLOCK_50(clk), .KEY(keys), .SW(10'd0), .LEDR(leds),
        .HEX0(hex0), .HEX1(hex1), .HEX2(hex2), .HEX3(hex3), .HEX4(hex4), .HEX5(hex5),
        .PS2_CLK(ps2_clk), .PS2_DAT(ps2_dat)
    );

    // Stand-alone move_checker for the random board test.
    reg  [255:0] unit_board = 0;
    reg  [5:0]   unit_from = 0, unit_to = 0;
    reg          unit_side = 0;
    wire         unit_legal;
    move_checker unit (
        .all_squares_flat(unit_board), .from_square(unit_from), .to_square(unit_to),
        .side_to_move(unit_side),
        .castling_rights(4'b0000), .castle_kingside_safe(1'b0), .castle_queenside_safe(1'b0),
        .en_passant_available(1'b0), .en_passant_file(3'd0),
        .pseudo_legal(unit_legal), .is_castle(), .is_en_passant()
    );

    // 7-segment patterns, {g,f,e,d,c,b,a}, 0 = lit.
    localparam [6:0] SEG_BLANK = 7'b1111111, SEG_A = 7'b0001000, SEG_b = 7'b0000011, SEG_C = 7'b1000110,
                     SEG_d = 7'b0100001, SEG_E = 7'b0000110, SEG_H = 7'b0001001, SEG_I = 7'b1001111,
                     SEG_L = 7'b1000111, SEG_n = 7'b0101011, SEG_P = 7'b0001100, SEG_q = 7'b0011000,
                     SEG_r = 7'b0101111, SEG_S = 7'b0010010, SEG_t = 7'b0000111, SEG_0 = 7'b1000000,
                     SEG_U = 7'b1000001, SEG_1 = 7'b1111001, SEG_2 = 7'b0100100;

    // Square shown on two digits, the same way as chess.v.
    function [13:0] square_segments;
        input [5:0] index;
        reg [6:0] letter, digit;
        begin
            case (index[2:0])
                3'd0: letter = 7'b0001000; 3'd1: letter = 7'b0000011; 3'd2: letter = 7'b1000110;
                3'd3: letter = 7'b0100001; 3'd4: letter = 7'b0000110; 3'd5: letter = 7'b0001110;
                3'd6: letter = 7'b1000010; default: letter = 7'b0001001;
            endcase
            case (index[5:3])
                3'd0: digit = 7'b1111001; 3'd1: digit = 7'b0100100; 3'd2: digit = 7'b0110000;
                3'd3: digit = 7'b0011001; 3'd4: digit = 7'b0010010; 3'd5: digit = 7'b0000010;
                3'd6: digit = 7'b1111000; default: digit = 7'b0000000;
            endcase
            square_segments = {letter, digit};
        end
    endfunction

    task check;
        input ok; input [511:0] message;
        begin if (ok !== 1'b1) begin $display("FAIL: %0s (time %0t)", message, $time); $stop; end end
    endtask

    // ---------------- Reference model ----------------
    reg [3:0] ref_board [0:63];

    function ref_legal;
        input integer from_sq, to_sq;
        input side;
        integer from_r, from_c, to_r, to_c, dr, dc, step_r, step_c, r, c, forward;
        reg [3:0] mover, target, between;
        reg ok, diagonal, straight;
        begin
            mover  = ref_board[from_sq];
            target = ref_board[to_sq];
            from_r = from_sq / 8;  from_c = from_sq % 8;
            to_r   = to_sq / 8;    to_c   = to_sq % 8;
            dr = to_r - from_r;    dc = to_c - from_c;
            ok = 0;
            if (mover[2:0] != 0 && mover[3] == side && from_sq != to_sq &&
                !(target[2:0] != 0 && target[3] == mover[3])) begin
                case (mover[2:0])
                    3'd1: begin   // pawn
                        forward = mover[3] ? -1 : 1;
                        if (dc == 0 && dr == forward && target[2:0] == 0) ok = 1;
                        if (dc == 0 && dr == 2*forward && from_r == (mover[3] ? 6 : 1) && target[2:0] == 0) begin
                            between = ref_board[from_sq + 8*forward];
                            if (between[2:0] == 0) ok = 1;
                        end
                        if ((dc == 1 || dc == -1) && dr == forward && target[2:0] != 0) ok = 1;
                    end
                    3'd2: if (dr*dr + dc*dc == 5) ok = 1;            // knight
                    3'd6: if (dr*dr <= 1 && dc*dc <= 1) ok = 1;      // king
                    3'd3, 3'd4, 3'd5: begin                          // bishop, rook, queen
                        diagonal = (dr*dr == dc*dc);
                        straight = (dr == 0 || dc == 0);
                        if ((mover[2:0] == 3'd3 && diagonal) || (mover[2:0] == 3'd4 && straight) ||
                            (mover[2:0] == 3'd5 && (diagonal || straight))) begin
                            step_r = (dr > 0) ? 1 : (dr < 0) ? -1 : 0;
                            step_c = (dc > 0) ? 1 : (dc < 0) ? -1 : 0;
                            ok = 1;
                            r = from_r + step_r;  c = from_c + step_c;
                            while (r != to_r || c != to_c) begin     // walk the squares in between
                                between = ref_board[r*8 + c];
                                if (between[2:0] != 0) ok = 0;
                                r = r + step_r;  c = c + step_c;
                            end
                        end
                    end
                    default: ok = 0;
                endcase
            end
            ref_legal = ok;
        end
    endfunction

    // ---------------- Helpers for the game test ----------------
    integer i, board_number, from_index, to_index, side_index, mismatches;
    reg [31:0] random_bits;
    reg [2:0]  random_type;

    function [3:0] square;                    // piece on a square of the real board
        input [5:0] index;
        begin square = dut.all_squares_flat[4*index +: 4]; end
    endfunction

    task press;                               // press and release one KEY
        input integer key_number;
        begin
            @(negedge clk); keys[key_number] = 0;
            repeat (12) @(negedge clk);
            keys[key_number] = 1;
            repeat (12) @(negedge clk);
        end
    endtask

    task wait_ready;                          // until the game has finished checking moves
        begin
            @(negedge clk);
            while (dut.game.busy) @(negedge clk);
        end
    endtask

    task confirm;                             // KEY[1], then wait for the move checks to finish
        begin wait_ready; press(1); wait_ready; end
    endtask

    task choose_two_players;                  // in the mode menu: KEY1 with "PUP" shown
        begin
            check(dut.game.mode_selecting === 1'b1, "mode menu after reset");
            check(hex5 === SEG_P && hex4 === SEG_U && hex3 === SEG_P && hex2 === SEG_BLANK,
                  "menu starts on PUP (two players)");
            press(1);
            wait_ready;
            check(dut.game.mode_selecting === 1'b0, "two-player game started");
        end
    endtask

    task reset_game;                          // press and release KEY[0], choose two players
        begin
            @(negedge clk); keys[0] = 0; repeat (3) @(negedge clk); keys[0] = 1;
            @(negedge dut.board_reset);
            wait_ready;
            choose_two_players;
        end
    endtask

    // Press KEY[0] and load a position into the board registers right after the
    // reset ends, before chess_game looks at the board. Same layout as tb_rules:
    // 64 characters, rank 8 first, "KQRBNP" white, "kqrbnp" black, "." empty.
    reg [3:0] loaded_piece;
    task load_position;
        input [8*64-1:0] layout;
        input            side;
        input integer    half;
        integer k;
        reg [7:0] ch;
        begin
            @(negedge clk); keys[0] = 0; repeat (3) @(negedge clk); keys[0] = 1;
            @(negedge dut.board_reset); @(negedge clk);
            for (k = 0; k < 64; k = k + 1) begin
                ch = layout[8*(63-k) +: 8];
                case (ch)
                    "P": loaded_piece = 4'h1; "N": loaded_piece = 4'h2; "B": loaded_piece = 4'h3;
                    "R": loaded_piece = 4'h4; "Q": loaded_piece = 4'h5; "K": loaded_piece = 4'h6;
                    "p": loaded_piece = 4'h9; "n": loaded_piece = 4'hA; "b": loaded_piece = 4'hB;
                    "r": loaded_piece = 4'hC; "q": loaded_piece = 4'hD; "k": loaded_piece = 4'hE;
                    default: loaded_piece = 4'h0;
                endcase
                dut.board.board_squares[(7 - k/8) * 8 + k % 8] = loaded_piece;
            end
            dut.board.side_to_move    = side;
            dut.board.castling_rights = 4'b0000;
            dut.board.halfmove_clock  = half;
            wait_ready;
            choose_two_players;
        end
    endtask

    task move_cursor_to;                      // only right / up exist, so wrap around
        input [5:0] target;
        begin
            while (dut.cursor_square[2:0] != target[2:0]) press(3);
            while (dut.cursor_square[5:3] != target[5:3]) press(2);
        end
    endtask

    task check_legal_targets;                 // compare the highlight mask with the reference
        begin
            for (i = 0; i < 64; i = i + 1) ref_board[i] = square(i[5:0]);
            for (i = 0; i < 64; i = i + 1)
                check(dut.legal_targets[i] === ref_legal(dut.selected_square, i, dut.side_to_move),
                      "legal_targets matches reference model");
        end
    endtask

    reg [3:0] piece_before;
    reg       side_before;
    task play;                                // select from_sq, move to to_sq, check the result
        input [5:0] from_sq, to_sq;
        begin
            side_before  = dut.side_to_move;
            piece_before = square(from_sq);
            move_cursor_to(from_sq);
            confirm;
            check(dut.piece_selected === 1'b1 && dut.selected_square === from_sq, "piece selected");
            // The basic model knows nothing about check, so only compare when not in check.
            if (!dut.game.in_check) check_legal_targets;
            move_cursor_to(to_sq);
            check(leds[6] === 1'b1, "move_legal is 1 on a legal destination");
            confirm;
            check(square(from_sq) === 4'd0,         "from square is empty after the move");
            check(square(to_sq)   === piece_before, "piece arrived on the to square");
            check(dut.side_to_move === ~side_before, "turn passed to the other side");
            check(dut.piece_selected === 1'b0 && dut.legal_targets === 64'd0, "selection cleared after the move");
        end
    endtask

    initial begin
        // ================= Part 1: random boards =================
        mismatches = 0;
        for (board_number = 0; board_number < 60; board_number = board_number + 1) begin
            for (i = 0; i < 64; i = i + 1) begin
                random_bits = $random;
                // About 40% of squares get a random piece of a random colour.
                random_type = 1 + random_bits[20:11] % 6;      // 1..6
                if (random_bits[9:0] < 10'd410)
                    ref_board[i] = {random_bits[10], random_type};
                else
                    ref_board[i] = 4'd0;
                unit_board[4*i +: 4] = ref_board[i];
            end
            for (side_index = 0; side_index < 2; side_index = side_index + 1)
                for (from_index = 0; from_index < 64; from_index = from_index + 1)
                    for (to_index = 0; to_index < 64; to_index = to_index + 1) begin
                        unit_side = side_index; unit_from = from_index; unit_to = to_index;
                        #1;
                        if (unit_legal !== ref_legal(from_index, to_index, unit_side)) begin
                            mismatches = mismatches + 1;
                            if (mismatches <= 10)
                                $display("MISMATCH board %0d side %0d from %0d (piece %h) to %0d (piece %h): checker %b",
                                         board_number, side_index, from_index, ref_board[from_index],
                                         to_index, ref_board[to_index], unit_legal);
                        end
                    end
        end
        check(mismatches == 0, "move_checker matches reference on random boards");
        $display("Part 1 done: 60 random boards, every from/to pair, both sides");

        // ================= Part 2: play through the top level =================
        reset_game;
        check(dut.cursor_square === 6'd0 && dut.piece_selected === 1'b0 && dut.game_over === 1'b0, "state after reset");
        check(leds === 10'b0000000100, "LEDs after reset: white rook under the cursor on a1");
        check(hex1 === SEG_BLANK && hex0 === SEG_BLANK, "HEX1 HEX0 blank at the start");

        // Cursor wrap-around.
        repeat (7) press(3);
        check(dut.cursor_square === 6'd7, "seven presses right: a1 -> h1");
        press(3);
        check(dut.cursor_square === 6'd0, "right from h1 wraps to a1");
        repeat (7) press(2);
        check(dut.cursor_square === 6'd56, "seven presses up: a1 -> a8");
        press(2);
        check(dut.cursor_square === 6'd0, "up from a8 wraps to a1");

        // Select the a1 rook: it is boxed in, so no targets. Confirm again cancels.
        confirm;
        check(dut.piece_selected === 1'b1 && dut.selected_square === 6'd0, "a1 rook selected");
        check(dut.legal_targets === 64'd0, "boxed-in rook has no legal targets");
        check(leds[5] === 1'b1, "LEDR[5] shows the selection");
        confirm;
        check(dut.piece_selected === 1'b0, "confirming the same square cancels");

        // Squares that must not be selectable for white.
        move_cursor_to(6'd28); confirm;
        check(dut.piece_selected === 1'b0, "empty square cannot be selected");
        move_cursor_to(6'd52); confirm;
        check(dut.piece_selected === 1'b0, "black piece cannot be selected on white's turn");

        // e2 pawn: exactly e3 and e4.
        move_cursor_to(6'd12);
        check(hex5 === 7'b0000110 && hex4 === 7'b0100100, "HEX5 HEX4 show E2");
        check(hex3 === SEG_BLANK && hex2 === SEG_BLANK, "HEX3 HEX2 blank with nothing selected");
        confirm;
        check(dut.legal_targets === ((64'd1 << 20) | (64'd1 << 28)), "e2 pawn may go to e3 and e4 only");
        check(hex3 === 7'b0000110 && hex2 === 7'b0100100, "HEX3 HEX2 show the selected square E2");
        check_legal_targets;

        // Illegal destination (e5): flag is 0, confirm does nothing, selection stays.
        move_cursor_to(6'd36);
        check(leds[6] === 1'b0, "move_legal is 0 on an illegal destination");
        confirm;
        check(dut.piece_selected === 1'b1 && square(6'd12) === 4'h1 && square(6'd36) === 4'h0 && dut.side_to_move === 1'b0,
              "illegal move is ignored");

        // Legal destination (e4).
        move_cursor_to(6'd28);
        check(leds[6] === 1'b1, "move_legal is 1 on e4");
        confirm;
        check(square(6'd12) === 4'h0 && square(6'd28) === 4'h1 && dut.side_to_move === 1'b1, "1. e4 played");

        // Black to move: white pieces are not selectable.
        move_cursor_to(6'd1); confirm;
        check(dut.piece_selected === 1'b0, "white piece cannot be selected on black's turn");

        // Game 1: check. 1... f6 2. Qh5+
        play(6'd53, 6'd45);                                   // 1... f6
        play(6'd3, 6'd39);                                    // 2. Qh5+
        check(dut.game.in_check === 1'b1, "black is in check");
        check(hex1 === SEG_C && hex0 === SEG_H, "HEX1 HEX0 show CH");
        move_cursor_to(6'd48); confirm;                       // a7 pawn: cannot stop the check
        check(dut.piece_selected === 1'b1 && dut.legal_targets === 64'd0, "a7 pawn has no legal move while in check");
        confirm;
        move_cursor_to(6'd54); confirm;                       // g7 pawn: only g6 blocks
        check(dut.legal_targets === (64'd1 << 46), "g7 pawn may only block on g6");
        confirm;
        play(6'd54, 6'd46);                                   // 2... g6
        check(dut.game.in_check === 1'b0 && hex1 === SEG_BLANK && hex0 === SEG_BLANK, "check is over");

        // Game 2: 1. e4 d5 2. exd5 Qxd5 3. Ke2 Qe4#
        reset_game;
        check(dut.game_over === 1'b0 && dut.side_to_move === 1'b0 && dut.cursor_square === 6'd0, "reset clears the game state");
        play(6'd12, 6'd28);                                   // 1. e4
        play(6'd51, 6'd35);                                   // 1... d5
        play(6'd28, 6'd35);                                   // 2. exd5  (pawn captures diagonally)
        check(square(6'd35) === 4'h1, "white pawn captured on d5");
        check(dut.halfmove_clock === 8'd0, "halfmove clock is 0 after a capture");
        play(6'd59, 6'd35);                                   // 2... Qxd5 (queen slides down the open d file)
        check(square(6'd35) === 4'hD, "black queen captured on d5");
        play(6'd4, 6'd12);                                    // 3. Ke2
        check(dut.halfmove_clock === 8'd1, "halfmove clock counts a quiet move");
        check(dut.game_over === 1'b0, "game still running");
        play(6'd35, 6'd28);                                   // 3... Qe4#  (the king is boxed in by its own pieces)
        check(dut.halfmove_clock === 8'd2, "halfmove clock counts a second quiet move");
        check(dut.game_over === 1'b1 && dut.winner === 1'b1 && dut.game.game_result === 3'd1, "checkmate, black wins");
        check(leds[7] === 1'b1 && leds[8] === 1'b1, "LEDs show game over and black as winner");
        check(hex3 === SEG_n && hex2 === SEG_A && hex1 === SEG_t && hex0 === SEG_E, "HEX3-HEX0 show nAtE");

        // Nothing can be selected after the game ended.
        move_cursor_to(6'd16); confirm;
        check(dut.piece_selected === 1'b0, "no selection after game over");

        // KEY[0] starts a new game.
        reset_game;
        check(dut.game_over === 1'b0 && dut.side_to_move === 1'b0 && dut.cursor_square === 6'd0, "reset clears the game state");
        check(square(6'd12) === 4'h1 && square(6'd28) === 4'h0 && square(6'd4) === 4'h6 && square(6'd59) === 4'hD,
              "reset restores the starting position");
        check(hex3 === SEG_BLANK && hex0 === SEG_BLANK, "result word cleared by reset");
        $display("Part 2 done: two games with the buttons, check and checkmate");

        // ================= Part 3: promotion prompt and result words =================
        load_position({".......k", "P.......", "........", "........",
                       "........", "........", "........", "....K..."}, 0, 0);
        move_cursor_to(6'd48); confirm;                       // a7 pawn
        move_cursor_to(6'd56); confirm;                       // a8: promotion prompt
        check(dut.game.promotion_pending === 1'b1, "promotion pending");
        check(hex1 === SEG_P && hex0 === SEG_q, "prompt shows P q");
        press(3); check(hex0 === SEG_r, "KEY3: rook");
        press(3); check(hex0 === SEG_b, "KEY3: bishop");
        press(3); check(hex0 === SEG_n, "KEY3: knight");
        press(3); check(hex0 === SEG_q, "KEY3: back to queen");
        check(dut.cursor_square === 6'd56, "cursor does not move during the prompt");
        press(2);                                             // KEY2 cancels
        check(dut.game.promotion_pending === 1'b0 && hex1 === SEG_BLANK && square(6'd48) === 4'h1 &&
              dut.piece_selected === 1'b1, "KEY2 cancels, the pawn stays selected");
        confirm;                                              // still on a8: prompt again
        check(hex1 === SEG_P && hex0 === SEG_q, "prompt starts at queen again");
        press(3);                                             // rook
        confirm;
        check(square(6'd56) === 4'h4 && square(6'd48) === 4'h0, "a8 is a white rook");
        check(hex1 === SEG_C && hex0 === SEG_H, "the new rook gives check");

        load_position({"k.......", "..Q.....", ".K......", "........",
                       "........", "........", "........", "........"}, 1, 0);
        check(hex3 === SEG_S && hex2 === SEG_t && hex1 === SEG_A && hex0 === SEG_L, "stalemate shows StAL");
        check(leds[7] === 1'b1 && leds[8] === 1'b0, "game over, no winner");
        load_position({"....k...", "........", "........", "........",
                       "........", "........", "........", "....K..R"}, 0, 100);
        check(hex3 === SEG_d && hex2 === SEG_r && hex1 === SEG_S && hex0 === SEG_0, "50-move rule shows dr50");
        load_position({"....k...", "........", "........", "........",
                       "........", "........", "........", "....K..."}, 0, 0);
        check(hex3 === SEG_d && hex2 === SEG_r && hex1 === SEG_I && hex0 === SEG_n, "insufficient material shows drIn");

        // ================= Part 4: mode menu and a game against the bot =================
        @(negedge clk); keys[0] = 0; repeat (3) @(negedge clk); keys[0] = 1;
        @(negedge dut.board_reset); wait_ready;
        check(hex5 === SEG_P && hex4 === SEG_U && hex3 === SEG_P &&
              hex2 === SEG_BLANK && hex1 === SEG_BLANK && hex0 === SEG_BLANK, "menu shows PUP");
        press(3);
        check(hex5 === SEG_P && hex4 === SEG_U && hex3 === SEG_E &&
              hex2 === SEG_1 && hex1 === SEG_S && hex0 === SEG_t, "KEY3: PUE1St (play white)");
        press(3);
        check(hex5 === SEG_P && hex4 === SEG_U && hex3 === SEG_E &&
              hex2 === SEG_2 && hex1 === SEG_n && hex0 === SEG_d, "KEY3: PUE2nd (play black)");
        check(dut.cursor_square === 6'd0, "the cursor does not move in the menu");
        press(1);                                             // start: the bot is white and moves first
        while (!dut.game.bot_thinking) @(negedge clk);
        check(hex1 === SEG_A && hex0 === SEG_I, "HEX1 HEX0 show AI while the bot thinks");
        wait_ready;
        check(dut.side_to_move === 1'b1 && dut.game.last_move_by_bot === 1'b1, "the bot opened, black to move");
        check({hex3, hex2} === square_segments(dut.game.last_move_from) &&
              {hex1, hex0} === square_segments(dut.game.last_move_to), "HEX3-HEX0 show the bot's move");
        check(square(dut.game.last_move_from) === 4'h0, "the bot's piece left its square");
        move_cursor_to(6'd52); confirm;                       // select e7
        check({hex3, hex2} === square_segments(6'd52), "a selection replaces the bot's move on HEX3 HEX2");
        move_cursor_to(6'd44); confirm;                       // ... e6, the bot answers
        check(square(6'd44) === 4'h9 && dut.side_to_move === 1'b1 && dut.game.last_move_by_bot === 1'b1,
              "player moved e7-e6, the bot answered");
        check({hex3, hex2} === square_segments(dut.game.last_move_from) &&
              {hex1, hex0} === square_segments(dut.game.last_move_to), "HEX3-HEX0 show the bot's answer");
        check(dut.game.bot_error === 1'b0, "no bot error");
        $display("Part 4 done: mode menu, AI, bot moves shown on HEX3-HEX0");

        passed = 1;
        $display("PASS tb_moves: buttons, displays, check, checkmate, promotion prompt, result words and modes");
        $finish;
    end

    initial begin #100000000; $display("FAIL watchdog"); $stop; end

endmodule
