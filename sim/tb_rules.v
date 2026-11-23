// tb_rules.v
// Self-checking test for the full chess rules (v1.1.3).
//
// chess_board and chess_game are driven directly with one-clock button pulses
// (no debounce), so many moves can be played quickly. A separate behavioural
// reference model in this file knows the rules; after every move the test
// compares the DUT with it:
//   - every square, side to move, castling rights, en passant, half-move clock
//   - in_check, game_over, game_result, winner
//   - legal_targets of every piece of the side to move
//
// Part 1: hand-made positions (castling, en passant, promotion, checkmate,
//         stalemate, 50-move rule, insufficient material), with expected
//         results written out by hand as well as checked by the model.
// Part 2: random games from the starting position, captures preferred so that
//         games reach the endgame and finish.
`timescale 1ns/1ps

module tb_rules;

    parameter RANDOM_GAMES = 20;
    parameter MAX_PLIES    = 400;
    parameter SEED         = 241;

    localparam [2:0] RESULT_NONE = 0, RESULT_CHECKMATE = 1, RESULT_STALEMATE = 2,
                     RESULT_FIFTY_MOVES = 3, RESULT_INSUFFICIENT = 4;

    reg clk = 0;
    always #10 clk = ~clk;

    reg reset = 1;
    reg right_pulse = 0, up_pulse = 0, confirm_pulse = 0;
    reg passed = 0;

    // ------------------------------------------------------------------
    // Device under test: the same wiring as chess.v, without the buttons.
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
        .game_over(game_over), .winner(winner), .game_result(game_result), .busy(busy)
    );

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
    // Reference model
    // ==================================================================
    reg  [3:0] rb [0:63];        // reference board
    reg        r_side;
    reg  [3:0] r_castle;
    reg        r_ep;
    reg  [2:0] r_ep_file;
    integer    r_half;
    reg        r_att [0:63];     // squares attacked by the opponent of r_side
    reg        r_in_check;
    reg  [3:0] tmpb [0:63];      // scratch board

    integer knight_dr [0:7], knight_dc [0:7], dir_dr [0:7], dir_dc [0:7];
    initial begin
        knight_dr[0]= 1; knight_dc[0]= 2;  knight_dr[1]= 1; knight_dc[1]=-2;
        knight_dr[2]=-1; knight_dc[2]= 2;  knight_dr[3]=-1; knight_dc[3]=-2;
        knight_dr[4]= 2; knight_dc[4]= 1;  knight_dr[5]= 2; knight_dc[5]=-1;
        knight_dr[6]=-2; knight_dc[6]= 1;  knight_dr[7]=-2; knight_dc[7]=-1;
        dir_dr[0]= 1; dir_dc[0]= 0;  dir_dr[1]=-1; dir_dc[1]= 0;    // straight
        dir_dr[2]= 0; dir_dc[2]= 1;  dir_dr[3]= 0; dir_dc[3]=-1;
        dir_dr[4]= 1; dir_dc[4]= 1;  dir_dr[5]= 1; dir_dc[5]=-1;    // diagonal
        dir_dr[6]=-1; dir_dc[6]= 1;  dir_dr[7]=-1; dir_dc[7]=-1;
    end

    function on_board;
        input integer row, col;
        begin on_board = (row >= 0 && row < 8 && col >= 0 && col < 8); end
    endfunction

    // Is square sq attacked by colour `by` on the scratch board tmpb?
    function attacked_tmp;
        input integer sq;
        input         by;
        integer r, c, d, rr, cc;
        reg [3:0] p;
        reg found, stop;
        begin
            found = 0;
            r = sq / 8; c = sq % 8;
            // pawns: a white pawn attacks upwards, so it stands one row below
            rr = by ? r + 1 : r - 1;
            for (d = -1; d <= 1; d = d + 2)
                if (on_board(rr, c + d) && tmpb[rr*8 + c + d] == {by, 3'd1}) found = 1;
            for (d = 0; d < 8; d = d + 1) begin
                rr = r + knight_dr[d]; cc = c + knight_dc[d];
                if (on_board(rr, cc) && tmpb[rr*8 + cc] == {by, 3'd2}) found = 1;
                rr = r + dir_dr[d]; cc = c + dir_dc[d];
                if (on_board(rr, cc) && tmpb[rr*8 + cc] == {by, 3'd6}) found = 1;
            end
            // sliders: walk each ray until the first piece
            for (d = 0; d < 8; d = d + 1) begin
                rr = r + dir_dr[d]; cc = c + dir_dc[d]; stop = 0;
                while (!stop && on_board(rr, cc)) begin
                    p = tmpb[rr*8 + cc];
                    if (p[2:0] != 0) begin
                        stop = 1;
                        if (p[3] == by && (p[2:0] == 5 || (d < 4 ? p[2:0] == 4 : p[2:0] == 3))) found = 1;
                    end
                    rr = rr + dir_dr[d]; cc = cc + dir_dc[d];
                end
            end
            attacked_tmp = found;
        end
    endfunction

    // Recalculate r_att and r_in_check for the reference position.
    task ref_analyse;
        integer sq;
        begin
            for (sq = 0; sq < 64; sq = sq + 1) tmpb[sq] = rb[sq];
            r_in_check = 0;
            for (sq = 0; sq < 64; sq = sq + 1) begin
                r_att[sq] = attacked_tmp(sq, ~r_side);
                if (rb[sq] == {r_side, 3'd6} && r_att[sq]) r_in_check = 1;
            end
        end
    endtask

    // Piece rules only (needs ref_analyse for castling).
    function ref_pseudo;
        input integer from, to;
        integer fr, fc, tr, tc, dr, dc, forward, home, r, c, sr, sc;
        reg [3:0] mover, target;
        reg ok, empty_between;
        begin
            mover = rb[from]; target = rb[to];
            fr = from / 8; fc = from % 8; tr = to / 8; tc = to % 8;
            dr = tr - fr;  dc = tc - fc;
            ok = 0;
            if (mover[2:0] != 0 && mover[3] == r_side && from != to &&
                !(target[2:0] != 0 && target[3] == mover[3])) begin
                // squares strictly between from and to on a line
                sr = (dr > 0) ? 1 : (dr < 0) ? -1 : 0;
                sc = (dc > 0) ? 1 : (dc < 0) ? -1 : 0;
                empty_between = 1;
                if (dr == 0 || dc == 0 || dr == dc || dr == -dc) begin
                    r = fr + sr; c = fc + sc;
                    while (r != tr || c != tc) begin
                        if (rb[r*8 + c] != 0) empty_between = 0;
                        r = r + sr; c = c + sc;
                    end
                end
                case (mover[2:0])
                    3'd1: begin   // pawn
                        forward = mover[3] ? -1 : 1;
                        if (dc == 0 && dr == forward && target[2:0] == 0) ok = 1;
                        if (dc == 0 && dr == 2*forward && fr == (mover[3] ? 6 : 1) && target[2:0] == 0 && empty_between) ok = 1;
                        if ((dc == 1 || dc == -1) && dr == forward && target[2:0] != 0) ok = 1;
                        if ((dc == 1 || dc == -1) && dr == forward && target[2:0] == 0 && r_ep &&
                            tc == r_ep_file && tr == (mover[3] ? 2 : 5)) ok = 1;
                    end
                    3'd2: ok = (dr*dr + dc*dc == 5);
                    3'd3: ok = (dr == dc || dr == -dc) && empty_between;
                    3'd4: ok = (dr == 0 || dc == 0) && empty_between;
                    3'd5: ok = (dr == dc || dr == -dc || dr == 0 || dc == 0) && empty_between;
                    3'd6: begin
                        if (dr*dr <= 1 && dc*dc <= 1) ok = 1;
                        home = mover[3] ? 56 : 0;
                        if (from == home + 4 && dr == 0 && dc == 2 && r_castle[mover[3] ? 2 : 0] &&
                            rb[home+5] == 0 && rb[home+6] == 0 && rb[home+7] == {mover[3], 3'd4} &&
                            !r_in_check && !r_att[home+5] && !r_att[home+6]) ok = 1;
                        if (from == home + 4 && dr == 0 && dc == -2 && r_castle[mover[3] ? 3 : 1] &&
                            rb[home+3] == 0 && rb[home+2] == 0 && rb[home+1] == 0 && rb[home] == {mover[3], 3'd4} &&
                            !r_in_check && !r_att[home+3] && !r_att[home+2]) ok = 1;
                    end
                    default: ok = 0;
                endcase
            end
            ref_pseudo = ok;
        end
    endfunction

    // Full legality: piece rules, then the own king must be safe after the move.
    function ref_legal;
        input integer from, to;
        integer sq, king, fr, tr, fc, tc, home;
        reg [3:0] mover;
        begin
            if (!ref_pseudo(from, to)) ref_legal = 0;
            else begin
                for (sq = 0; sq < 64; sq = sq + 1) tmpb[sq] = rb[sq];
                mover = rb[from];
                fr = from / 8; fc = from % 8; tr = to / 8; tc = to % 8;
                tmpb[to] = mover; tmpb[from] = 0;
                if (mover[2:0] == 1 && fc != tc && rb[to] == 0) tmpb[fr*8 + tc] = 0;   // en passant
                if (mover[2:0] == 6 && (tc - fc == 2 || fc - tc == 2)) begin        // castling rook
                    home = fr * 8;
                    if (tc == 6) begin tmpb[home+7] = 0; tmpb[home+5] = {mover[3], 3'd4}; end
                    else         begin tmpb[home]   = 0; tmpb[home+3] = {mover[3], 3'd4}; end
                end
                king = -1;
                for (sq = 0; sq < 64; sq = sq + 1) if (tmpb[sq] == {r_side, 3'd6}) king = sq;
                ref_legal = (king < 0) ? 1 : !attacked_tmp(king, ~r_side);
            end
        end
    endfunction

    function [3:0] rights_lost;
        input integer sq;
        begin
            case (sq)
                4: rights_lost = 4'b0011;  7: rights_lost = 4'b0001;  0: rights_lost = 4'b0010;
                60: rights_lost = 4'b1100; 63: rights_lost = 4'b0100; 56: rights_lost = 4'b1000;
                default: rights_lost = 4'b0000;
            endcase
        end
    endfunction

    // On the board after a move (tmpb, filled by ref_legal): is the opponent's king attacked?
    function gives_check;
        input integer to;
        integer sq, king;
        begin
            king = -1;
            for (sq = 0; sq < 64; sq = sq + 1) if (tmpb[sq] == {~r_side, 3'd6}) king = sq;
            gives_check = (king >= 0) && attacked_tmp(king, r_side);
        end
    endfunction

    // Play a move on the reference model. promo_type: 5 queen, 4 rook, 3 bishop, 2 knight.
    task ref_make;
        input integer from, to, promo_type;
        integer fr, fc, tr, tc;
        reg [3:0] mover, target;
        begin
            mover = rb[from]; target = rb[to];
            fr = from / 8; fc = from % 8; tr = to / 8; tc = to % 8;
            rb[to] = mover; rb[from] = 0;
            if (mover[2:0] == 1 && fc != tc && target == 0) rb[fr*8 + tc] = 0;
            if (mover[2:0] == 1 && (tr == 7 || tr == 0)) rb[to] = {mover[3], promo_type[2:0]};
            if (mover[2:0] == 6 && tc - fc == 2)  begin rb[fr*8+7] = 0; rb[fr*8+5] = {mover[3], 3'd4}; end
            if (mover[2:0] == 6 && fc - tc == 2)  begin rb[fr*8]   = 0; rb[fr*8+3] = {mover[3], 3'd4}; end
            r_castle  = r_castle & ~rights_lost(from) & ~rights_lost(to);
            r_ep      = (mover[2:0] == 1) && (tr - fr == 2 || fr - tr == 2);
            r_ep_file = fc;
            r_half    = (mover[2:0] == 1 || target != 0) ? 0 : (r_half == 255 ? 255 : r_half + 1);
            r_side    = ~r_side;
            ref_analyse;
        end
    endtask

    // All legal moves of the side to move.
    reg [5:0] list_from [0:255];
    reg [5:0] list_to   [0:255];
    reg       list_capture [0:255];
    reg       list_check   [0:255];   // the move gives check
    integer   list_count;
    task ref_generate;
        integer from, to;
        begin
            list_count = 0;
            for (from = 0; from < 64; from = from + 1)
                if (rb[from][2:0] != 0 && rb[from][3] == r_side)
                    for (to = 0; to < 64; to = to + 1)
                        if (ref_legal(from, to)) begin
                            list_from[list_count]    = from;
                            list_to[list_count]      = to;
                            list_capture[list_count] = (rb[to] != 0) || (rb[from][2:0] == 1 && from % 8 != to % 8);
                            list_check[list_count]   = gives_check(to);   // tmpb still holds the board after the move
                            list_count = list_count + 1;
                        end
        end
    endtask

    function [63:0] ref_targets;
        input integer from;
        integer to;
        begin
            ref_targets = 0;
            for (to = 0; to < 64; to = to + 1) ref_targets[to] = ref_legal(from, to);
        end
    endfunction

    // Expected result of the current reference position.
    reg       exp_over, exp_winner;
    reg [2:0] exp_result;
    task ref_result;
        integer sq, knights, light, dark, heavy;
        begin
            ref_generate;
            knights = 0; light = 0; dark = 0; heavy = 0;
            for (sq = 0; sq < 64; sq = sq + 1) begin
                case (rb[sq][2:0])
                    1, 4, 5: heavy = heavy + 1;
                    2:       knights = knights + 1;
                    3:       if ((sq/8 + sq%8) % 2) light = light + 1; else dark = dark + 1;
                    default: ;
                endcase
            end
            exp_over = 1; exp_winner = 0;
            if (list_count == 0) begin
                exp_result = r_in_check ? RESULT_CHECKMATE : RESULT_STALEMATE;
                exp_winner = r_in_check ? ~r_side : 1'b0;
            end else if (r_half >= 100)
                exp_result = RESULT_FIFTY_MOVES;
            else if (heavy == 0 && (knights + light + dark <= 1 || (knights == 0 && (light == 0 || dark == 0))))
                exp_result = RESULT_INSUFFICIENT;
            else begin
                exp_result = RESULT_NONE;
                exp_over = 0;
            end
        end
    endtask

    // ==================================================================
    // Driving the DUT
    // ==================================================================
    task wait_ready;   // until the game is idle (or waiting for a promotion choice)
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

    // Load a position. layout: 64 characters, rank 8 first, "KQRBNP" white, "kqrbnp" black, "." empty.
    task setup;
        input [8*64-1:0] layout;
        input            side;
        input [3:0]      castle;
        input            ep;
        input [2:0]      ep_file;
        input integer    half;
        integer k, sq;
        reg [7:0] ch;
        reg [3:0] piece;
        begin
            @(negedge clk); reset = 1;
            repeat (3) @(negedge clk);
            reset = 0;
            // Overwrite the board registers before the first clock edge after reset.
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
            board.side_to_move = side;         r_side = side;
            board.castling_rights = castle;    r_castle = castle;
            board.en_passant_available = ep;   r_ep = ep;
            board.en_passant_file = ep_file;   r_ep_file = ep_file;
            board.halfmove_clock = half;       r_half = half;
            ref_analyse;
            wait_ready;
            compare_state;
        end
    endtask

    task start_position;
        begin
            setup({"rnbqkbnr", "pppppppp", "........", "........",
                   "........", "........", "PPPPPPPP", "RNBQKBNR"}, 0, 4'b1111, 0, 0, 0);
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

    // Board, game info and result must match the reference model.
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
            check(piece_selected === 1'b0 && promotion_pending === 1'b0, "nothing selected after a move");
        end
    endtask

    // Select a piece, compare its legal_targets, cancel the selection.
    task compare_targets;
        input [5:0] from;
        reg [63:0] expected;
        begin
            cursor_to(from);
            pulse_confirm;
            check(piece_selected === 1'b1 && selected_square === from, "own piece can be selected");
            expected = ref_targets(from);
            if (legal_targets !== expected) begin
                $display("  square %0d: DUT %h, reference %h", from, legal_targets, expected);
                check(0, "legal_targets matches reference");
            end
            pulse_confirm;
            check(piece_selected === 1'b0, "second confirm cancels the selection");
        end
    endtask

    task compare_all_targets;
        integer sq;
        begin
            for (sq = 0; sq < 64; sq = sq + 1)
                if (rb[sq][2:0] != 0 && rb[sq][3] == r_side) compare_targets(sq);
        end
    endtask

    // Check one piece against a hand-written mask too.
    task expect_targets;
        input [5:0]  from;
        input [63:0] expected;
        begin
            check(ref_targets(from) === expected, "reference model agrees with hand-written targets");
            compare_targets(from);
        end
    endtask

    // Play a move through the buttons. promo_steps: KEY3 presses at the promotion prompt (0 queen ... 3 knight).
    task play;
        input [5:0]   from, to;
        input integer promo_steps;
        integer k;
        reg   [3:0] mover;
        begin
            mover = rb[from];
            cursor_to(from);
            pulse_confirm;
            check(piece_selected === 1'b1, "piece selected before the move");
            cursor_to(to);
            check(move_legal === 1'b1, "move_legal is 1 on the destination");
            pulse_confirm;
            if (mover[2:0] == 1 && (to / 8 == 7 || to / 8 == 0)) begin
                check(promotion_pending === 1'b1 && promotion_choice === 2'd0, "promotion prompt starts at queen");
                for (k = 0; k < promo_steps; k = k + 1) pulse_right;
                check(promotion_choice === promo_steps, "promotion choice follows KEY3");
                pulse_confirm;
            end
            ref_make(from, to, 5 - promo_steps);
            compare_state;
        end
    endtask

    // Confirm on a square that is not a legal destination: nothing may change.
    task try_illegal;
        input [5:0] from, to;
        begin
            cursor_to(from);
            pulse_confirm;
            cursor_to(to);
            check(move_legal === 1'b0, "move_legal is 0 on an illegal destination");
            pulse_confirm;
            check(piece_selected === 1'b1 && side_to_move === r_side && board.board_squares[from] === rb[from],
                  "illegal destination is ignored");
            cursor_to(from);
            pulse_confirm;
        end
    endtask

    // Square names for readability.
    localparam [5:0] A1=0,  B1=1,  C1=2,  D1=3,  E1=4,  F1=5,  G1=6,  H1=7,
                     A2=8,  B2=9,  C2=10, D2=11, E2=12, F2=13, G2=14, H2=15,
                     A3=16, B3=17, C3=18, D3=19, E3=20, F3=21, G3=22, H3=23,
                     A4=24, B4=25, C4=26, D4=27, E4=28, F4=29, G4=30, H4=31,
                     A5=32, B5=33, C5=34, D5=35, E5=36, F5=37, G5=38, H5=39,
                     A6=40, B6=41, C6=42, D6=43, E6=44, F6=45, G6=46, H6=47,
                     A7=48, B7=49, C7=50, D7=51, E7=52, F7=53, G7=54, H7=55,
                     A8=56, B8=57, C8=58, D8=59, E8=60, F8=61, G8=62, H8=63;

    function [63:0] bits;   // mask with up to four squares set (64 = unused)
        input integer s0, s1, s2, s3;
        begin
            bits = 0;
            if (s0 < 64) bits[s0] = 1; if (s1 < 64) bits[s1] = 1;
            if (s2 < 64) bits[s2] = 1; if (s3 < 64) bits[s3] = 1;
        end
    endfunction

    // ==================================================================
    // Tests
    // ==================================================================
    integer seed, game_number, ply, pick, k, style, tries;
    integer total_plies, finished_games, castles, en_passants, promotions;
    integer result_count [0:4];

    initial begin
        seed = SEED;
        for (k = 0; k < 5; k = k + 1) result_count[k] = 0;

        // ---------------- Castling ----------------
        setup({"r...k..r", "pppppppp", "........", "........",
               "........", "........", "PPPPPPPP", "R...K..R"}, 0, 4'b1111, 0, 0, 0);
        expect_targets(E1, bits(C1, D1, F1, G1));
        play(E1, G1, 0);                                   // white O-O
        check(rb[G1] == 4'h6 && rb[F1] == 4'h4 && rb[H1] == 0 && castling_rights == 4'b1100, "white castled kingside");
        expect_targets(E8, bits(C8, D8, F8, G8));
        play(E8, C8, 0);                                   // black O-O-O
        check(rb[C8] == 4'hE && rb[D8] == 4'hC && rb[A8] == 0 && castling_rights == 4'b0000, "black castled queenside");

        // Kingside blocked: the king would cross f1, attacked by the rook on f3. Queenside still fine.
        setup({"....k...", "........", "........", "........",
               "........", ".....r..", "PPPPP.PP", "R...K..R"}, 0, 4'b0011, 0, 0, 0);
        expect_targets(E1, bits(C1, D1, 64, 64));

        // In check: no castling at all.
        setup({"....k...", "........", "........", "........",
               "....r...", "........", "PPPP.PPP", "R...K..R"}, 0, 4'b0011, 0, 0, 0);
        check(in_check === 1'b1, "white is in check from the rook on e4");
        expect_targets(E1, bits(D1, F1, 64, 64));          // e2 is still on the rook's file

        // A rook moving away and back loses that right for good.
        setup({"r...k..r", "pppppppp", "........", "........",
               "........", "........", "PPPPPPPP", "R...K..R"}, 0, 4'b1111, 0, 0, 0);
        play(H1, G1, 0); play(A8, B8, 0); play(G1, H1, 0); play(B8, A8, 0);
        check(castling_rights === 4'b0110, "rights lost after rook moves on h1 and a8");
        expect_targets(E1, bits(C1, D1, F1, 64));

        // Capturing a rook on its corner removes that right.
        setup({"....k...", ".b......", "........", "........",
               "........", "........", "........", "R...K..R"}, 1, 4'b0011, 0, 0, 0);
        play(B7, H1, 0);
        check(castling_rights === 4'b0010, "white loses kingside right when the h1 rook is captured");
        expect_targets(E1, bits(C1, D1, D2, 64) | bits(E2, F2, F1, 64));

        // ---------------- En passant ----------------
        setup({"....k...", "...p....", "........", "....P...",
               "........", "........", "........", "....K..."}, 1, 4'b0000, 0, 0, 0);
        play(D7, D5, 0);
        check(en_passant_available === 1'b1 && en_passant_file === 3'd3, "double step sets en passant on the d file");
        expect_targets(E5, bits(D6, E6, 64, 64));
        play(E5, D6, 0);
        check(rb[D5] == 0 && rb[D6] == 4'h1, "en passant removes the pawn on d5");

        // Only right after the double step.
        setup({"....k...", "...p....", "........", "....P...",
               "........", "........", "........", "....K..."}, 1, 4'b0000, 0, 0, 0);
        play(D7, D5, 0); play(E1, E2, 0); play(E8, E7, 0);
        expect_targets(E5, bits(E6, 64, 64, 64));

        // Illegal when it exposes the king along the row (both pawns leave row 5).
        setup({"....k...", "..p.....", "........", "KP.....r",
               "........", "........", "........", "........"}, 1, 4'b0000, 0, 0, 0);
        play(C7, C5, 0);
        expect_targets(B5, bits(B6, 64, 64, 64));

        // ---------------- Promotion ----------------
        setup({".n......", "P.P.....", "........", "........",
               "........", "........", "........", "....K..k"}, 0, 4'b0000, 0, 0, 0);
        // Choose, then cancel with KEY2: the pawn stays selected and nothing changes.
        cursor_to(A7); pulse_confirm;
        cursor_to(A8); pulse_confirm;
        check(promotion_pending === 1'b1 && promotion_choice === 2'd0 && !busy, "promotion prompt shown");
        pulse_right; pulse_right;
        check(promotion_choice === 2'd2 && cursor_square === A8, "KEY3 changes the choice, cursor stays");
        pulse_up;
        check(promotion_pending === 1'b0 && piece_selected === 1'b1 && board.board_squares[A7] === 4'h1
              && board.board_squares[A8] === 4'h0 && side_to_move === 1'b0, "KEY2 cancels the promotion move");
        cursor_to(A7); pulse_confirm;                      // deselect
        play(A7, A8, 1);                                   // a8 = rook
        check(rb[A8] == 4'h4, "promoted to a rook");
        play(H1, G1, 0);
        play(C7, B8, 3);                                   // cxb8 = knight, capturing
        check(rb[B8] == 4'h2 && rb[C7] == 0, "captured and promoted to a knight");
        // Black promotes to a queen (wraps from knight back to queen with four presses).
        setup({"....k...", "........", "........", "........",
               "........", "........", "......p.", "K......."}, 1, 4'b0000, 0, 0, 0);
        cursor_to(G2); pulse_confirm; cursor_to(G1); pulse_confirm;
        repeat (4) pulse_right;
        check(promotion_choice === 2'd0, "choice wraps from knight back to queen");
        pulse_confirm;
        ref_make(G2, G1, 5);
        compare_state;
        check(rb[G1] == 4'hD, "black promoted to a queen");

        // ---------------- Check, checkmate, stalemate ----------------
        start_position;
        try_illegal(E2, E5);
        play(F2, F3, 0); play(E7, E5, 0); play(G2, G4, 0);
        play(D8, H4, 0);                                   // fool's mate
        check(game_over && game_result == RESULT_CHECKMATE && winner == 1'b1 && in_check, "fool's mate: black wins");
        cursor_to(A2); pulse_confirm;
        check(piece_selected === 1'b0, "no selection after the game ended");

        // Pinned piece and king moves while in check.
        setup({"....k...", "....r...", "........", "........",
               "........", "........", "....B...", "....K..."}, 0, 4'b0000, 0, 0, 0);
        expect_targets(E2, 64'd0);                         // the bishop is pinned on the e file
        expect_targets(E1, bits(D1, F1, D2, F2));

        setup({"......k.", ".....ppp", "........", "........",
               "........", "........", "........", "R...K..."}, 0, 4'b0000, 0, 0, 99);
        play(A1, A8, 0);                                   // back-rank mate on the 100th half move: mate wins over the 50-move rule
        check(game_result == RESULT_CHECKMATE && winner == 1'b0, "back-rank mate: white wins");

        setup({"k.......", "...Q....", ".K......", "........",
               "........", "........", "........", "........"}, 0, 4'b0000, 0, 0, 0);
        play(D7, C7, 0);
        check(game_over && game_result == RESULT_STALEMATE && !in_check, "Qc7 is stalemate");

        // ---------------- 50-move rule ----------------
        setup({"....k...", "........", "........", "........",
               "........", "........", "P.......", "....K..R"}, 0, 4'b0000, 0, 0, 99);
        play(A2, A3, 0);
        check(!game_over && halfmove_clock == 0, "pawn move at 99 resets the clock");
        setup({"....k...", "........", "........", "........",
               "........", "........", "P.......", "....K..R"}, 0, 4'b0000, 0, 0, 99);
        play(H1, H2, 0);
        check(game_over && game_result == RESULT_FIFTY_MOVES, "quiet move at 99: draw by the 50-move rule");

        // ---------------- Insufficient material ----------------
        setup({"....k...", "........", "........", "....r...",
               "........", "........", "........", "B...K..."}, 0, 4'b0000, 0, 0, 0);
        play(A1, E5, 0);
        check(game_over && game_result == RESULT_INSUFFICIENT, "K+B v K after Bxe5");
        setup({"....kb..", "........", "........", "........",
               "........", "........", "........", "..B.K..."}, 0, 4'b0000, 0, 0, 0);
        check(game_over && game_result == RESULT_INSUFFICIENT, "K+B v K+B, bishops on the same colour");
        setup({"..b.k...", "........", "........", "........",
               "........", "........", "........", "..B.K..."}, 0, 4'b0000, 0, 0, 0);
        check(!game_over, "K+B v K+B, opposite colours: play on");
        setup({"....k...", "........", "........", "........",
               "........", "........", "........", ".NN.K..."}, 0, 4'b0000, 0, 0, 0);
        check(!game_over, "K+N+N v K: play on");
        setup({"....k...", "........", "........", "........",
               "........", "........", "........", ".N..K..."}, 0, 4'b0000, 0, 0, 0);
        check(game_over && game_result == RESULT_INSUFFICIENT, "K+N v K");
        setup({"....k...", "........", "........", "........",
               "........", "........", "........", "....K..."}, 0, 4'b0000, 0, 0, 0);
        check(game_over && game_result == RESULT_INSUFFICIENT, "K v K");

        $display("Part 1 done: castling, en passant, promotion, check, checkmate, stalemate, draws");

        // ---------------- Part 2: random games ----------------
        total_plies = 0; finished_games = 0; castles = 0; en_passants = 0; promotions = 0;
        for (game_number = 0; game_number < RANDOM_GAMES; game_number = game_number + 1) begin
            start_position;
            ply = 0;
            while (!game_over && ply < MAX_PLIES) begin
                compare_all_targets;
                ref_generate;
                // Move choice: half the time prefer checks (to reach checkmates),
                // otherwise prefer captures in even games (fast endings) or play
                // any move in odd games (long games, 50-move rule).
                pick = {$random(seed)} % list_count;
                style = {$random(seed)} % 4;
                for (tries = 0; tries < 40; tries = tries + 1)
                    if ((style < 2 && !list_check[pick]) ||
                        (style == 2 && game_number % 2 == 0 && !list_capture[pick]))
                        pick = {$random(seed)} % list_count;
                k = rb[list_from[pick]];
                if (k[2:0] == 6 && (list_to[pick] - list_from[pick] == 2 || list_from[pick] - list_to[pick] == 2))
                    castles = castles + 1;
                if (k[2:0] == 1 && list_from[pick] % 8 != list_to[pick] % 8 && rb[list_to[pick]] == 0)
                    en_passants = en_passants + 1;
                if (k[2:0] == 1 && (list_to[pick] / 8 == 7 || list_to[pick] / 8 == 0))
                    promotions = promotions + 1;
                if ({$random(seed)} % 8 == 0) begin          // sometimes try an illegal destination first
                    k = {$random(seed)} % 64;
                    if (k != list_from[pick] && !ref_legal(list_from[pick], k)) try_illegal(list_from[pick], k);
                end
                play(list_from[pick], list_to[pick], {$random(seed)} % 4);
                ply = ply + 1;
            end
            total_plies = total_plies + ply;
            result_count[game_result] = result_count[game_result] + 1;
            if (game_over) finished_games = finished_games + 1;
            $display("  game %0d: %0d plies, result %0d, winner %0d", game_number, ply, game_result, winner);
        end
        $display("Part 2 done: %0d random games, %0d plies, %0d castlings, %0d en passant, %0d promotions",
                 RANDOM_GAMES, total_plies, castles, en_passants, promotions);
        $display("  endings: checkmate %0d, stalemate %0d, 50-move %0d, insufficient %0d, unfinished %0d",
                 result_count[1], result_count[2], result_count[3], result_count[4], result_count[0]);

        passed = 1;
        $display("PASS tb_rules: full rules checked against the reference model");
        $finish;
    end

endmodule
