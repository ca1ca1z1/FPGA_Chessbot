// tb_bot.v
// Self-checking test for v1.2.0 part 1: game modes and the baseline bot.
//
// Part A: apply_move and evaluate on their own. Random games are played on the
//         reference model (chess_reference.vh); in every position, every legal
//         move is given to apply_move and the result is compared with the
//         reference (all squares and the game info). evaluate is compared with a
//         separately written reference score of the position after the move.
// Part B: hand-made positions through chess_board + chess_game + chess_bot:
//         the mode menu, the bot moving first as white, capturing a hanging
//         queen, promoting to a queen.
// Part C: whole games against the bot, both colours. The player side makes
//         random legal moves with the button pulses. After every bot move the
//         test checks that the move is legal and that its score is the best
//         score over all legal moves (the baseline searches one move deep), then
//         compares the whole game state with the reference model.
`timescale 1ns/1ps

module tb_bot;

    parameter UNIT_GAMES  = 6;      // part A
    parameter UNIT_PLIES  = 80;
    parameter BOT_GAMES   = 6;      // part C, colours alternate
    parameter MAX_PLIES   = 160;
    parameter SEED        = 1202;

    `include "chess_reference.vh"

    reg clk = 0;
    always #10 clk = ~clk;

    reg reset = 1;
    reg right_pulse = 0, up_pulse = 0, confirm_pulse = 0;
    reg passed = 0;

    localparam [1:0] MODE_PVP = 0, MODE_HUMAN_WHITE = 1, MODE_HUMAN_BLACK = 2;

    // ------------------------------------------------------------------
    // Part A units
    // ------------------------------------------------------------------
    reg  [255:0] unit_board;
    reg          unit_side;
    reg  [3:0]   unit_castle;
    reg  [7:0]   unit_half;
    reg  [5:0]   unit_from, unit_to;
    reg  [1:0]   unit_promo;
    wire [255:0] unit_new_board;
    wire         unit_new_side, unit_new_ep;
    wire [3:0]   unit_new_castle;
    wire [2:0]   unit_new_ep_file;
    wire [7:0]   unit_new_half;
    wire signed [15:0] unit_score;

    apply_move unit_move (
        .all_squares_flat(unit_board), .side_to_move(unit_side), .castling_rights(unit_castle),
        .halfmove_clock(unit_half), .from_square(unit_from), .to_square(unit_to),
        .promotion_choice(unit_promo),
        .new_squares_flat(unit_new_board), .new_side_to_move(unit_new_side),
        .new_castling_rights(unit_new_castle), .new_en_passant_available(unit_new_ep),
        .new_en_passant_file(unit_new_ep_file), .new_halfmove_clock(unit_new_half)
    );

    evaluate unit_evaluate (.all_squares_flat(unit_new_board), .score(unit_score));

    // ------------------------------------------------------------------
    // Game with the bot: the same wiring as chess.v, without the buttons.
    // ------------------------------------------------------------------
    wire [255:0] all_squares_flat;
    wire         side_to_move;
    wire [3:0]   castling_rights;
    wire         en_passant_available;
    wire [2:0]   en_passant_file;
    wire [7:0]   halfmove_clock;
    wire         write_square_enable;
    wire [5:0]   write_square_index;
    wire [3:0]   write_square_piece;
    wire         write_game_info_enable;
    wire         new_side_to_move;
    wire [3:0]   new_castling_rights;
    wire         new_en_passant_available;
    wire [2:0]   new_en_passant_file;
    wire [7:0]   new_halfmove_clock;

    wire [5:0]   cursor_square;
    wire         piece_selected;
    wire [5:0]   selected_square;
    wire         move_legal;
    wire [63:0]  legal_targets;
    wire         in_check;
    wire         promotion_pending;
    wire [1:0]   promotion_choice;
    wire         game_over;
    wire         winner;
    wire [2:0]   game_result;
    wire         busy;

    wire         mode_selecting;
    wire [1:0]   game_mode;
    wire [5:0]   last_move_from, last_move_to;
    wire         last_move_by_bot;
    wire         bot_start, bot_thinking, bot_error;
    wire         bot_done, bot_move_found;
    wire [5:0]   bot_move_from, bot_move_to;
    wire [1:0]   bot_move_promotion;
    wire signed [15:0] bot_move_score;

    chess_board board (
        .clock(clk), .reset(reset),
        .write_square_enable(write_square_enable), .write_square_index(write_square_index),
        .write_square_piece(write_square_piece),
        .write_game_info_enable(write_game_info_enable), .new_side_to_move(new_side_to_move),
        .new_castling_rights(new_castling_rights), .new_en_passant_available(new_en_passant_available),
        .new_en_passant_file(new_en_passant_file), .new_halfmove_clock(new_halfmove_clock),
        .read_square_index(6'd0), .read_square_piece(),
        .all_squares_flat(all_squares_flat), .side_to_move(side_to_move),
        .castling_rights(castling_rights), .en_passant_available(en_passant_available),
        .en_passant_file(en_passant_file), .halfmove_clock(halfmove_clock)
    );

    chess_game game (
        .clock(clk), .reset(reset),
        .move_right(right_pulse), .move_up(up_pulse), .confirm(confirm_pulse),
        .pointer_set(1'b0), .pointer_square(6'd0), .pointer_click(1'b0),
        .all_squares_flat(all_squares_flat), .side_to_move(side_to_move),
        .castling_rights(castling_rights), .en_passant_available(en_passant_available),
        .en_passant_file(en_passant_file), .halfmove_clock(halfmove_clock),
        .write_square_enable(write_square_enable), .write_square_index(write_square_index),
        .write_square_piece(write_square_piece),
        .write_game_info_enable(write_game_info_enable), .new_side_to_move(new_side_to_move),
        .new_castling_rights(new_castling_rights), .new_en_passant_available(new_en_passant_available),
        .new_en_passant_file(new_en_passant_file), .new_halfmove_clock(new_halfmove_clock),
        .cursor_square(cursor_square), .piece_selected(piece_selected), .selected_square(selected_square),
        .move_legal(move_legal), .legal_targets(legal_targets), .in_check(in_check),
        .promotion_pending(promotion_pending), .promotion_choice(promotion_choice),
        .game_over(game_over), .winner(winner), .game_result(game_result), .busy(busy),
        .mode_selecting(mode_selecting), .game_mode(game_mode),
        .last_move_from(last_move_from), .last_move_to(last_move_to), .last_move_by_bot(last_move_by_bot),
        .bot_start(bot_start), .bot_thinking(bot_thinking), .bot_error(bot_error),
        .bot_done(bot_done), .bot_move_found(bot_move_found),
        .bot_move_from(bot_move_from), .bot_move_to(bot_move_to), .bot_move_promotion(bot_move_promotion)
    );

    chess_bot bot (
        .clock(clk), .reset(reset), .start(bot_start), .search_depth(3'd0),
        .all_squares_flat(all_squares_flat), .side_to_move(side_to_move),
        .castling_rights(castling_rights), .en_passant_available(en_passant_available),
        .en_passant_file(en_passant_file), .halfmove_clock(halfmove_clock),
        .busy(), .done(bot_done), .move_found(bot_move_found),
        .move_from(bot_move_from), .move_to(bot_move_to), .move_promotion(bot_move_promotion),
        .move_score(bot_move_score)
    );

    // Longest time the bot needed, in clocks.
    integer think_clocks = 0, max_think_clocks = 0;
    always @(posedge clk) begin
        if (bot_start) think_clocks <= 0;
        else if (bot_thinking) begin
            think_clocks <= think_clocks + 1;
            if (think_clocks + 1 > max_think_clocks) max_think_clocks <= think_clocks + 1;
        end
    end

    task check;
        input ok; input [8*80-1:0] message;
        begin
            if (ok !== 1'b1) begin
                $display("FAIL: %0s (time %0t)", message, $time);
                print_board;
                $stop;
            end
        end
    endtask

    // ==================================================================
    // Reference score, written separately from evaluate.v
    // ==================================================================
    integer material [0:6];
    integer psq [0:6*64-1];   // (type-1)*64 + index; index 0 = a8 ... 63 = h1, as the tables are printed

    task set_row;
        input integer piece_type, rank_row_from_top, a, b, c, d, e, f, g, h;
        integer base;
        begin
            base = (piece_type - 1) * 64 + rank_row_from_top * 8;
            psq[base]   = a; psq[base+1] = b; psq[base+2] = c; psq[base+3] = d;
            psq[base+4] = e; psq[base+5] = f; psq[base+6] = g; psq[base+7] = h;
        end
    endtask

    initial begin
        material[0] = 0; material[1] = 100; material[2] = 320; material[3] = 330;
        material[4] = 500; material[5] = 900; material[6] = 0;
        // pawn
        set_row(1,0,  0,  0,  0,  0,  0,  0,  0,  0); set_row(1,1, 50, 50, 50, 50, 50, 50, 50, 50);
        set_row(1,2, 10, 10, 20, 30, 30, 20, 10, 10); set_row(1,3,  5,  5, 10, 25, 25, 10,  5,  5);
        set_row(1,4,  0,  0,  0, 20, 20,  0,  0,  0); set_row(1,5,  5, -5,-10,  0,  0,-10, -5,  5);
        set_row(1,6,  5, 10, 10,-20,-20, 10, 10,  5); set_row(1,7,  0,  0,  0,  0,  0,  0,  0,  0);
        // knight
        set_row(2,0,-50,-40,-30,-30,-30,-30,-40,-50); set_row(2,1,-40,-20,  0,  0,  0,  0,-20,-40);
        set_row(2,2,-30,  0, 10, 15, 15, 10,  0,-30); set_row(2,3,-30,  5, 15, 20, 20, 15,  5,-30);
        set_row(2,4,-30,  0, 15, 20, 20, 15,  0,-30); set_row(2,5,-30,  5, 10, 15, 15, 10,  5,-30);
        set_row(2,6,-40,-20,  0,  5,  5,  0,-20,-40); set_row(2,7,-50,-40,-30,-30,-30,-30,-40,-50);
        // bishop
        set_row(3,0,-20,-10,-10,-10,-10,-10,-10,-20); set_row(3,1,-10,  0,  0,  0,  0,  0,  0,-10);
        set_row(3,2,-10,  0,  5, 10, 10,  5,  0,-10); set_row(3,3,-10,  5,  5, 10, 10,  5,  5,-10);
        set_row(3,4,-10,  0, 10, 10, 10, 10,  0,-10); set_row(3,5,-10, 10, 10, 10, 10, 10, 10,-10);
        set_row(3,6,-10,  5,  0,  0,  0,  0,  5,-10); set_row(3,7,-20,-10,-10,-10,-10,-10,-10,-20);
        // rook
        set_row(4,0,  0,  0,  0,  0,  0,  0,  0,  0); set_row(4,1,  5, 10, 10, 10, 10, 10, 10,  5);
        set_row(4,2, -5,  0,  0,  0,  0,  0,  0, -5); set_row(4,3, -5,  0,  0,  0,  0,  0,  0, -5);
        set_row(4,4, -5,  0,  0,  0,  0,  0,  0, -5); set_row(4,5, -5,  0,  0,  0,  0,  0,  0, -5);
        set_row(4,6, -5,  0,  0,  0,  0,  0,  0, -5); set_row(4,7,  0,  0,  0,  5,  5,  0,  0,  0);
        // queen
        set_row(5,0,-20,-10,-10, -5, -5,-10,-10,-20); set_row(5,1,-10,  0,  0,  0,  0,  0,  0,-10);
        set_row(5,2,-10,  0,  5,  5,  5,  5,  0,-10); set_row(5,3, -5,  0,  5,  5,  5,  5,  0, -5);
        set_row(5,4,  0,  0,  5,  5,  5,  5,  0, -5); set_row(5,5,-10,  5,  5,  5,  5,  5,  0,-10);
        set_row(5,6,-10,  0,  5,  0,  0,  0,  0,-10); set_row(5,7,-20,-10,-10, -5, -5,-10,-10,-20);
        // king
        set_row(6,0,-30,-40,-40,-50,-50,-40,-40,-30); set_row(6,1,-30,-40,-40,-50,-50,-40,-40,-30);
        set_row(6,2,-30,-40,-40,-50,-50,-40,-40,-30); set_row(6,3,-30,-40,-40,-50,-50,-40,-40,-30);
        set_row(6,4,-20,-30,-30,-40,-40,-30,-30,-20); set_row(6,5,-10,-20,-20,-20,-20,-20,-20,-10);
        set_row(6,6, 20, 20,  0,  0,  0,  0, 20, 20); set_row(6,7, 20, 30, 10,  0,  0, 10, 30, 20);
    end

    // Score of the reference board rb, > 0 good for white.
    function integer ref_eval;
        input dummy;
        integer sq, row, col, t, index, value, total;
        begin
            total = 0;
            for (sq = 0; sq < 64; sq = sq + 1) begin
                t = rb[sq][2:0];
                if (t != 0) begin
                    row = sq / 8; col = sq % 8;
                    // White looks at the printed table with rank 1 at the bottom; black sees it mirrored.
                    index = rb[sq][3] ? row * 8 + col : (7 - row) * 8 + col;
                    value = material[t] + psq[(t - 1) * 64 + index];
                    total = rb[sq][3] ? total - value : total + value;
                end
            end
            ref_eval = total;
        end
    endfunction

    // ==================================================================
    // Driving the game
    // ==================================================================
    task wait_ready;
        begin
            @(negedge clk);
            while (busy) @(negedge clk);
        end
    endtask

    task pulse_right;   begin @(negedge clk); right_pulse = 1;   @(negedge clk); right_pulse = 0;   end endtask
    task pulse_up;      begin @(negedge clk); up_pulse = 1;      @(negedge clk); up_pulse = 0;      end endtask
    task pulse_confirm; begin @(negedge clk); confirm_pulse = 1; @(negedge clk); confirm_pulse = 0; wait_ready; end endtask

    task cursor_to;
        input [5:0] target;
        begin
            while (cursor_square[2:0] != target[2:0]) pulse_right;
            while (cursor_square[5:3] != target[5:3]) pulse_up;
        end
    endtask

    task print_board;
        integer r, c;
        reg [3:0] p;
        reg [8*8-1:0] line;
        begin
            $display("  DUT board (side %0d, castle %b, ep %0d/%0d, half %0d):",
                     side_to_move, castling_rights, en_passant_available, en_passant_file, halfmove_clock);
            for (r = 7; r >= 0; r = r - 1) begin
                for (c = 0; c < 8; c = c + 1) begin
                    p = board.board_squares[r*8 + c];
                    case (p)
                        4'h1: line[8*(7-c) +: 8] = "P"; 4'h2: line[8*(7-c) +: 8] = "N"; 4'h3: line[8*(7-c) +: 8] = "B";
                        4'h4: line[8*(7-c) +: 8] = "R"; 4'h5: line[8*(7-c) +: 8] = "Q"; 4'h6: line[8*(7-c) +: 8] = "K";
                        4'h9: line[8*(7-c) +: 8] = "p"; 4'hA: line[8*(7-c) +: 8] = "n"; 4'hB: line[8*(7-c) +: 8] = "b";
                        4'hC: line[8*(7-c) +: 8] = "r"; 4'hD: line[8*(7-c) +: 8] = "q"; 4'hE: line[8*(7-c) +: 8] = "k";
                        default: line[8*(7-c) +: 8] = ".";
                    endcase
                end
                $display("  %0d %s", r + 1, line);
            end
        end
    endtask

    task compare_state;
        integer sq;
        begin
            for (sq = 0; sq < 64; sq = sq + 1)
                check(board.board_squares[sq] === rb[sq], "board square matches reference");
            check(side_to_move === r_side,           "side to move matches reference");
            check(castling_rights === r_castle,      "castling rights match reference");
            check(en_passant_available === r_ep,     "en passant flag matches reference");
            if (r_ep) check(en_passant_file === r_ep_file, "en passant file matches reference");
            check(halfmove_clock === r_half,         "half-move clock matches reference");
            ref_result;
            check(in_check === r_in_check,           "in_check matches reference");
            check(game_over === exp_over,            "game_over matches reference");
            check(game_result === exp_result,        "game_result matches reference");
            if (exp_result == RESULT_CHECKMATE) check(winner === exp_winner, "winner matches reference");
            check(bot_error === 1'b0,                "the bot never failed");
        end
    endtask

    // Reset, load a position, choose a mode and start. The bot may move at once.
    task setup;
        input [8*64-1:0] layout;
        input            side;
        input [3:0]      castle;
        input [1:0]      mode;
        integer k, sq;
        reg [7:0] ch;
        reg [3:0] piece;
        begin
            @(negedge clk); reset = 1;
            repeat (3) @(negedge clk);
            reset = 0;
            for (k = 0; k < 64; k = k + 1) begin
                ch = layout[8*(63-k) +: 8];
                case (ch)
                    "P": piece = 4'h1; "N": piece = 4'h2; "B": piece = 4'h3;
                    "R": piece = 4'h4; "Q": piece = 4'h5; "K": piece = 4'h6;
                    "p": piece = 4'h9; "n": piece = 4'hA; "b": piece = 4'hB;
                    "r": piece = 4'hC; "q": piece = 4'hD; "k": piece = 4'hE;
                    default: piece = 4'h0;
                endcase
                sq = (7 - k/8) * 8 + k % 8;
                board.board_squares[sq] = piece;
                rb[sq] = piece;
            end
            board.side_to_move = side;          r_side = side;
            board.castling_rights = castle;     r_castle = castle;
            board.en_passant_available = 0;     r_ep = 0;
            board.en_passant_file = 0;          r_ep_file = 0;
            board.halfmove_clock = 0;           r_half = 0;
            ref_analyse;
            check(mode_selecting === 1'b1 && game_mode === MODE_PVP, "mode menu after reset, two players first");
            while (game_mode != mode) pulse_right;
            check(cursor_square === 6'd0, "KEY3 changes the mode, not the cursor");
            pulse_confirm;
            check(mode_selecting === 1'b0, "game started");
        end
    endtask

    task start_position;
        input [1:0] mode;
        begin
            setup({"rnbqkbnr", "pppppppp", "........", "........",
                   "........", "........", "PPPPPPPP", "RNBQKBNR"}, 0, 4'b1111, mode);
        end
    endtask

    // The DUT has just made a bot move from the reference position (bot to move).
    // It must be legal, have the best one-move score, and then the states must match.
    integer best_score, chosen_score, move_score_k, bot_moves;
    task check_bot_move;
        integer k, found;
        reg [5:0] from, to;
        begin
            check(last_move_by_bot === 1'b1, "the bot made the last move");
            from = last_move_from; to = last_move_to;
            ref_generate;
            check(list_count > 0, "the bot had a legal move");
            best_score = -100000; chosen_score = -100000; found = 0;
            for (k = 0; k < list_count; k = k + 1) begin
                ref_save;
                ref_make(list_from[k], list_to[k], 5);               // the baseline always takes a queen
                move_score_k = r_side ? ref_eval(0) : -ref_eval(0);  // r_side is now the opponent of the bot
                ref_restore;
                if (move_score_k > best_score) best_score = move_score_k;
                if (list_from[k] == from && list_to[k] == to) begin
                    found = 1;
                    chosen_score = move_score_k;
                end
            end
            if (!found || chosen_score != best_score || bot_move_score != best_score)
                $display("  bot move %0d -> %0d: score %0d, bot says %0d, best %0d, legal %0d",
                         from, to, chosen_score, bot_move_score, best_score, found);
            check(found === 1,                      "the bot's move is legal");
            check(chosen_score == best_score,       "the bot's move has the best one-move score");
            check(bot_move_score == best_score,     "move_score is that score");
            ref_make(from, to, 5);
            compare_state;
            bot_moves = bot_moves + 1;
        end
    endtask

    // The player moves with button pulses; the bot replies before wait_ready returns.
    task player_move;
        input [5:0]   from, to;
        input integer promo_steps;
        integer k;
        reg   [3:0] mover;
        begin
            mover = rb[from];
            cursor_to(from);
            pulse_confirm;
            check(piece_selected === 1'b1, "player's piece selected");
            cursor_to(to);
            check(move_legal === 1'b1, "move_legal is 1 on the destination");
            pulse_confirm;
            if (mover[2:0] == 1 && (to / 8 == 7 || to / 8 == 0)) begin
                for (k = 0; k < promo_steps; k = k + 1) pulse_right;
                pulse_confirm;
            end
            ref_make(from, to, 5 - promo_steps);
            ref_result;
            if (exp_over) begin
                check(last_move_by_bot === 1'b0, "no bot move after the game ended");
                compare_state;
            end else begin
                check_bot_move;
            end
        end
    endtask

    // ==================================================================
    // Tests
    // ==================================================================
    integer seed, game_number, ply, pick, k, tries, unit_moves, sq;
    integer bot_wins, player_wins, draws, unfinished;
    reg [255:0] packed_board;
    reg         player_color;

    initial begin
        seed = SEED;
        bot_moves = 0;

        // ---------------- Part A: apply_move and evaluate ----------------
        unit_moves = 0;
        for (game_number = 0; game_number < UNIT_GAMES; game_number = game_number + 1) begin
            for (sq = 0; sq < 64; sq = sq + 1) rb[sq] = 0;
            for (sq = 0; sq < 8; sq = sq + 1) begin
                rb[8 + sq] = 4'h1; rb[48 + sq] = 4'h9;
            end
            rb[0] = 4'h4; rb[1] = 4'h2; rb[2] = 4'h3; rb[3] = 4'h5; rb[4] = 4'h6; rb[5] = 4'h3; rb[6] = 4'h2; rb[7] = 4'h4;
            for (sq = 0; sq < 8; sq = sq + 1) rb[56 + sq] = rb[sq] | 4'h8;
            r_side = 0; r_castle = 4'b1111; r_ep = 0; r_ep_file = 0; r_half = 0;
            ref_analyse;
            ply = 0;
            ref_generate;
            while (list_count > 0 && ply < UNIT_PLIES) begin
                for (sq = 0; sq < 64; sq = sq + 1) packed_board[4*sq +: 4] = rb[sq];
                for (k = 0; k < list_count; k = k + 1) begin
                    unit_board = packed_board; unit_side = r_side; unit_castle = r_castle; unit_half = r_half;
                    unit_from = list_from[k]; unit_to = list_to[k]; unit_promo = {$random(seed)} % 4;
                    #1;
                    ref_save;
                    ref_make(list_from[k], list_to[k], 5 - unit_promo);
                    for (sq = 0; sq < 64; sq = sq + 1)
                        check(unit_new_board[4*sq +: 4] === rb[sq], "apply_move: square after the move");
                    check(unit_new_side === r_side,       "apply_move: side to move");
                    check(unit_new_castle === r_castle,   "apply_move: castling rights");
                    check(unit_new_ep === r_ep,           "apply_move: en passant flag");
                    if (r_ep) check(unit_new_ep_file === r_ep_file, "apply_move: en passant file");
                    check(unit_new_half === r_half,       "apply_move: half-move clock");
                    if (unit_score != ref_eval(0)) $display("  evaluate %0d, reference %0d", unit_score, ref_eval(0));
                    check(unit_score == ref_eval(0),      "evaluate matches the reference score");
                    ref_restore;
                    unit_moves = unit_moves + 1;
                end
                // Play a random move, captures preferred so material changes.
                pick = {$random(seed)} % list_count;
                for (tries = 0; tries < 10 && !list_capture[pick]; tries = tries + 1) pick = {$random(seed)} % list_count;
                ref_make(list_from[pick], list_to[pick], 5 - ({$random(seed)} % 4));
                ply = ply + 1;
                ref_generate;
            end
        end
        $display("Part A done: apply_move and evaluate checked on %0d moves", unit_moves);

        // ---------------- Part B: modes and hand-made positions ----------------
        // Mode menu: KEY3 cycles two players -> play white -> play black -> two players.
        @(negedge clk); reset = 1; repeat (3) @(negedge clk); reset = 0; @(negedge clk);
        check(mode_selecting === 1'b1 && game_mode === MODE_PVP && !busy, "menu after reset");
        pulse_right; check(game_mode === MODE_HUMAN_WHITE, "KEY3: play white");
        pulse_right; check(game_mode === MODE_HUMAN_BLACK, "KEY3: play black");
        pulse_right; check(game_mode === MODE_PVP,         "KEY3: back to two players");
        pulse_up;    check(game_mode === MODE_PVP && cursor_square === 6'd0, "KEY2 does nothing in the menu");

        // Two players: nobody moves by itself.
        start_position(MODE_PVP);
        check(!last_move_by_bot && side_to_move === 1'b0 && rb[12] == 4'h1 && board.board_squares[12] === 4'h1,
              "two players: white to move, no bot move");

        // Bot plays white from the start position: it moves first.
        start_position(MODE_HUMAN_BLACK);
        check_bot_move;
        check(side_to_move === 1'b1, "bot moved first as white, black (player) to move");

        // Bot (white) captures a hanging queen with the rook.
        setup({"....k...", "........", "........", "...q....",
               "........", "........", "........", "...RK..."}, 0, 4'b0000, MODE_HUMAN_BLACK);
        check(last_move_from === 6'd3 && last_move_to === 6'd35, "bot takes the hanging queen: Rxd5");
        check_bot_move;

        // Bot (black) promotes to a queen.
        setup({"....K...", "........", "........", "........",
               "........", "........", ".p......", "......k."}, 1, 4'b0000, MODE_HUMAN_WHITE);
        check(last_move_from === 6'd9 && last_move_to === 6'd1, "bot promotes: b1=Q");
        check_bot_move;
        check(board.board_squares[1] === 4'hD, "promoted to a black queen");

        // Player white, bot black from the start: the bot waits for the player.
        start_position(MODE_HUMAN_WHITE);
        check(!last_move_by_bot && side_to_move === 1'b0, "player white moves first");
        player_move(6'd12, 6'd28, 0);                          // 1. e4, the bot answers
        check(side_to_move === 1'b0, "after the bot's answer white is to move again");
        $display("Part B done: mode menu, bot moves first, hanging queen, promotion");

        // ---------------- Part C: whole games against the bot ----------------
        bot_wins = 0; player_wins = 0; draws = 0; unfinished = 0;
        for (game_number = 0; game_number < BOT_GAMES; game_number = game_number + 1) begin
            player_color = game_number % 2;                    // 0: player white
            start_position(player_color ? MODE_HUMAN_BLACK : MODE_HUMAN_WHITE);
            if (player_color) check_bot_move;                  // bot opened as white
            ply = 0;
            while (!game_over && ply < MAX_PLIES) begin
                ref_generate;
                pick = {$random(seed)} % list_count;
                for (tries = 0; tries < 6 && !list_capture[pick]; tries = tries + 1) pick = {$random(seed)} % list_count;
                player_move(list_from[pick], list_to[pick], {$random(seed)} % 4);
                ply = ply + 2;
            end
            if (!game_over) unfinished = unfinished + 1;
            else if (game_result == RESULT_CHECKMATE) begin
                if (winner == player_color) player_wins = player_wins + 1; else bot_wins = bot_wins + 1;
            end else draws = draws + 1;
            $display("  game %0d: player %0s, %0d plies, result %0d, winner %0d",
                     game_number, player_color ? "black" : "white", ply, game_result, winner);
        end
        $display("Part C done: %0d games, %0d bot moves checked; bot wins %0d, player wins %0d, draws %0d, unfinished %0d",
                 BOT_GAMES, bot_moves, bot_wins, player_wins, draws, unfinished);
        $display("  longest bot think: %0d clocks (%0d us at 50 MHz)", max_think_clocks, max_think_clocks / 50);

        passed = 1;
        $display("PASS tb_bot: modes, apply_move, evaluate and the baseline bot");
        $finish;
    end

endmodule
