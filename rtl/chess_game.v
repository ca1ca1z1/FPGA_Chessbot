module chess_game (
    input  wire         clock,
    input  wire         reset,

    input  wire         move_right,
    input  wire         move_up,
    input  wire         confirm,

    // Mouse (mouse_decoder): the pointer moves the cursor, a left click works like confirm.
    input  wire         pointer_set,        // 1-clock pulse: cursor_square <= pointer_square
    input  wire [5:0]   pointer_square,
    input  wire         pointer_click,      // 1-clock pulse, one clock after pointer_set

    // Board state read from chess_board.
    input  wire [255:0] all_squares_flat,
    input  wire         side_to_move,
    input  wire [3:0]   castling_rights,
    input  wire         en_passant_available,
    input  wire [2:0]   en_passant_file,
    input  wire [7:0]   halfmove_clock,

    // Writes into chess_board.
    output reg          write_square_enable,
    output reg  [5:0]   write_square_index,
    output reg  [3:0]   write_square_piece,
    output wire         write_game_info_enable,
    output wire         new_side_to_move,
    output wire [3:0]   new_castling_rights,
    output wire         new_en_passant_available,
    output wire [2:0]   new_en_passant_file,
    output wire [7:0]   new_halfmove_clock,

    // Status, for LEDs and 7-segment displays now and the VGA display later.
    output reg  [5:0]   cursor_square,
    output reg          piece_selected,     // 1 = a piece is picked up
    output reg  [5:0]   selected_square,    // only meaningful when piece_selected = 1
    output wire         move_legal,         // 1 = selected piece may move to the cursor square
    output reg  [63:0]  legal_targets,      // bit N = selected piece may move to square N
    output reg          in_check,           // side to move is in check
    output reg          promotion_pending,  // waiting for the promotion piece to be chosen
    output reg  [1:0]   promotion_choice,   // 0 queen, 1 rook, 2 bishop, 3 knight
    output reg          game_over,
    output reg          winner,             // 0 = white, 1 = black; only meaningful after checkmate
    output reg  [2:0]   game_result,        // see RESULT_* below
    output wire         busy,               // 1 = checking moves, writing a move or waiting for the bot;
                                            //     buttons except the cursor are ignored

    // Game mode, chosen after every reset.
    output wire         mode_selecting,     // 1 = waiting for the player to choose the mode
    output reg  [1:0]   game_mode,          // see MODE_* below

    // Last move made (for the displays: shows the bot's reply).
    output reg  [5:0]   last_move_from,
    output reg  [5:0]   last_move_to,
    output reg          last_move_by_bot,   // 1 = the last move was made by the bot

    // Handshake with chess_bot. The board does not change while the bot thinks.
    output reg          bot_start,          // 1-clock pulse: find a move for the side to move
    output wire         bot_thinking,       // 1 = waiting for the bot or checking its move
    output reg          bot_error,          // 1 = the bot gave no move or an illegal one; a person must move for it
    input  wire         bot_done,           // 1-clock pulse from the bot, with the move below
    input  wire         bot_move_found,
    input  wire [5:0]   bot_move_from,
    input  wire [5:0]   bot_move_to,
    input  wire [1:0]   bot_move_promotion  // 0 queen, 1 rook, 2 bishop, 3 knight
);

    localparam [2:0] PIECE_EMPTY  = 3'd0;
    localparam [2:0] PIECE_PAWN   = 3'd1;
    localparam [2:0] PIECE_KNIGHT = 3'd2;
    localparam [2:0] PIECE_BISHOP = 3'd3;
    localparam [2:0] PIECE_ROOK   = 3'd4;
    localparam [2:0] PIECE_QUEEN  = 3'd5;
    localparam [2:0] PIECE_KING   = 3'd6;

    localparam [2:0] RESULT_NONE         = 3'd0;
    localparam [2:0] RESULT_CHECKMATE    = 3'd1;
    localparam [2:0] RESULT_STALEMATE    = 3'd2;
    localparam [2:0] RESULT_FIFTY_MOVES  = 3'd3;
    localparam [2:0] RESULT_INSUFFICIENT = 3'd4;

    localparam [3:0] STATE_IDLE        = 4'd0;   // waiting for buttons
    localparam [3:0] STATE_SCAN        = 4'd1;   // checking the 64 destinations of the selected piece
    localparam [3:0] STATE_SCAN_LAST   = 4'd2;   // collecting the last result of the scan
    localparam [3:0] STATE_PROMOTE     = 4'd3;   // choosing the promotion piece
    localparam [3:0] STATE_MOVE        = 4'd4;   // writing the move, four steps
    localparam [3:0] STATE_SETTLE      = 4'd5;   // let the position analysis registers catch up
    localparam [3:0] STATE_SEARCH      = 4'd6;   // looking for any legal move of the side to move
    localparam [3:0] STATE_SEARCH_LAST = 4'd7;   // collecting the last result of the search
    localparam [3:0] STATE_DECIDE      = 4'd8;   // checkmate / stalemate / draw?
    localparam [3:0] STATE_SETUP       = 4'd9;   // choosing PVP / PVE after reset
    localparam [3:0] STATE_BOT_THINK   = 4'd10;  // waiting for chess_bot
    localparam [3:0] STATE_BOT_CHECK   = 4'd11;  // giving the bot's move to move_validator
    localparam [3:0] STATE_BOT_VERIFY  = 4'd12;  // reading the validator's answer

    // Game modes.
    localparam [1:0] MODE_PVP         = 2'd0;   // two players
    localparam [1:0] MODE_HUMAN_WHITE = 2'd1;   // player is white and moves first, the bot is black
    localparam [1:0] MODE_HUMAN_BLACK = 2'd2;   // player is black, the bot is white and moves first

    reg [3:0] state;
    reg [1:0] move_step;          // STATE_MOVE step 0-3
    reg       settle_count;
    reg [5:0] scan_from;          // move being given to move_validator
    reg [5:0] scan_to;
    reg       legal_move_found;   // STATE_SEARCH found at least one legal move

    reg [5:0] move_to;            // destination of the move in progress (from = selected_square)
    reg [3:0] moving_piece;
    reg [3:0] captured_piece;     // what stood on the destination (empty for en passant)
    reg       bot_moving;         // the move in progress comes from the bot

    // Position analysis, recalculated every clock from the board (registered).
    wire position_in_check;
    wire castle_kingside_safe;
    wire castle_queenside_safe;
    wire insufficient_material;

    position_info analysis (
        .clock(clock),
        .all_squares_flat(all_squares_flat),
        .side_to_move(side_to_move),
        .in_check(position_in_check),
        .castle_kingside_safe(castle_kingside_safe),
        .castle_queenside_safe(castle_queenside_safe),
        .insufficient_material(insufficient_material)
    );

    // Move validator, shared by the destination scan, the game-end search and the bot's move check.
    wire [3:0] scan_from_piece   = all_squares_flat[4*scan_from +: 4];
    wire       scan_from_is_own  = (scan_from_piece[2:0] != PIECE_EMPTY) && (scan_from_piece[3] == side_to_move);

    wire       validator_in_valid = (state == STATE_SCAN) || ((state == STATE_SEARCH) && scan_from_is_own)
                                    || (state == STATE_BOT_CHECK);
    wire       result_valid;
    wire [5:0] result_from;
    wire [5:0] result_to;
    wire       result_legal;

    move_validator validator (
        .clock(clock),
        .all_squares_flat(all_squares_flat),
        .side_to_move(side_to_move),
        .castling_rights(castling_rights),
        .castle_kingside_safe(castle_kingside_safe),
        .castle_queenside_safe(castle_queenside_safe),
        .en_passant_available(en_passant_available),
        .en_passant_file(en_passant_file),
        .halfmove_clock(halfmove_clock),
        .in_valid(validator_in_valid),
        .from_square(scan_from),
        .to_square(scan_to),
        .promotion_choice(2'd0),
        .out_valid(result_valid),
        .out_from_square(result_from),
        .out_to_square(result_to),
        .out_legal(result_legal),
        .out_squares_flat(),
        .out_side_to_move(),
        .out_castling_rights(),
        .out_en_passant_available(),
        .out_en_passant_file(),
        .out_halfmove_clock()
    );

    // The move in progress.
    wire [3:0] cursor_piece   = all_squares_flat[4*cursor_square   +: 4];
    wire [3:0] selected_piece = all_squares_flat[4*selected_square +: 4];
    wire [3:0] move_to_piece  = all_squares_flat[4*move_to         +: 4];

    wire cursor_has_own_piece = (cursor_piece[2:0] != PIECE_EMPTY) && (cursor_piece[3] == side_to_move);

    // A pawn arriving on row 8 (white) or row 1 (black). Pawns only move forward,
    // so reaching either end row means promotion.
    wire cursor_move_promotes = (selected_piece[2:0] == PIECE_PAWN) &&
                                ((cursor_square[5:3] == 3'd7) || (cursor_square[5:3] == 3'd0));

    wire [5:0] move_from    = selected_square;
    wire       moving_pawn  = (moving_piece[2:0] == PIECE_PAWN);
    wire       moving_king  = (moving_piece[2:0] == PIECE_KING);
    wire       is_capture   = (captured_piece[2:0] != PIECE_EMPTY);
    wire       is_promotion = moving_pawn && ((move_to[5:3] == 3'd7) || (move_to[5:3] == 3'd0));
    // A pawn changing column onto an empty square can only be en passant.
    wire       is_en_passant = moving_pawn && (move_to[2:0] != move_from[2:0]) && !is_capture;
    wire       is_double_step = moving_pawn && ((move_to[5:3] == move_from[5:3] + 3'd2) ||
                                                (move_from[5:3] == move_to[5:3] + 3'd2));
    // The king moving two columns from the e file can only be castling.
    wire       is_castle    = moving_king && (move_from[2:0] == 3'd4) &&
                              ((move_to[2:0] == 3'd6) || (move_to[2:0] == 3'd2));
    wire       castle_kingside = (move_to[2:0] == 3'd6);

    // Promotion piece: queen 5, rook 4, bishop 3, knight 2.
    wire [2:0] promoted_type = PIECE_QUEEN - {1'b0, promotion_choice};
    wire [3:0] placed_piece  = is_promotion ? {moving_piece[3], promoted_type} : moving_piece;

    // Castling rights lost when a piece leaves or arrives on these squares
    // (a king or rook moves, or a rook is captured on its corner).
    function [3:0] rights_lost;
        input [5:0] square;
        begin
            case (square)
                6'd4:    rights_lost = 4'b0011;   // e1: white king
                6'd7:    rights_lost = 4'b0001;   // h1
                6'd0:    rights_lost = 4'b0010;   // a1
                6'd60:   rights_lost = 4'b1100;   // e8: black king
                6'd63:   rights_lost = 4'b0100;   // h8
                6'd56:   rights_lost = 4'b1000;   // a8
                default: rights_lost = 4'b0000;
            endcase
        end
    endfunction

    // Writes into chess_board.
    always @(*) begin
        write_square_enable = 1'b0;
        write_square_index  = 6'd0;
        write_square_piece  = 4'd0;
        if (state == STATE_MOVE) begin
            case (move_step)
                2'd0: begin                                   // empty the "from" square
                    write_square_enable = 1'b1;
                    write_square_index  = move_from;
                    write_square_piece  = 4'd0;
                end
                2'd1: begin                                   // piece onto the "to" square
                    write_square_enable = 1'b1;
                    write_square_index  = move_to;
                    write_square_piece  = placed_piece;
                end
                2'd2: begin
                    if (is_en_passant) begin                  // captured pawn beside the "from" square
                        write_square_enable = 1'b1;
                        write_square_index  = {move_from[5:3], move_to[2:0]};
                    end else if (is_castle) begin             // rook leaves its corner
                        write_square_enable = 1'b1;
                        write_square_index  = castle_kingside ? {move_from[5:3], 3'd7} : {move_from[5:3], 3'd0};
                    end
                    write_square_piece = 4'd0;
                end
                default: begin                                // castling: rook next to the king
                    if (is_castle) begin
                        write_square_enable = 1'b1;
                        write_square_index  = castle_kingside ? {move_from[5:3], 3'd5} : {move_from[5:3], 3'd3};
                        write_square_piece  = {moving_piece[3], PIECE_ROOK};
                    end
                end
            endcase
        end
    end

    // Game info changes together with the last step.
    assign write_game_info_enable   = (state == STATE_MOVE) && (move_step == 2'd3);
    assign new_side_to_move         = ~side_to_move;
    assign new_castling_rights      = castling_rights & ~rights_lost(move_from) & ~rights_lost(move_to);
    assign new_en_passant_available = is_double_step;
    assign new_en_passant_file      = move_from[2:0];
    assign new_halfmove_clock       = (moving_pawn || is_capture)      ? 8'd0 :
                                      (halfmove_clock == 8'd255) ? 8'd255 : halfmove_clock + 8'd1;

    assign move_legal     = piece_selected && (state == STATE_IDLE) && legal_targets[cursor_square];
    assign busy           = (state != STATE_IDLE) && (state != STATE_PROMOTE) && (state != STATE_SETUP);
    assign mode_selecting = (state == STATE_SETUP);
    assign bot_thinking   = (state == STATE_BOT_THINK) || (state == STATE_BOT_CHECK) || (state == STATE_BOT_VERIFY);

    // Is it the bot's turn in the current position?
    wire bot_to_move = ((game_mode == MODE_HUMAN_WHITE) &&  side_to_move) ||
                       ((game_mode == MODE_HUMAN_BLACK) && !side_to_move);

    // DECIDE: does the game end now?
    wire game_ends_now = !legal_move_found || (halfmove_clock >= 8'd100) || insufficient_material;

    // State machine.
    //   reset -> SETUP --KEY1--> SETTLE -> SEARCH -> DECIDE -> IDLE (player's turn)
    //                                                       -> BOT_THINK (bot's turn)
    //   IDLE --KEY1 on own piece--> SCAN (64 clocks) -> SCAN_LAST -> IDLE
    //        (also with a piece selected: the other own piece becomes the selected one)
    //   a left click is the same as KEY1 at the square under the mouse pointer
    //   IDLE --KEY1 on a legal square--> MOVE (4 clocks) -> SETTLE (2) -> SEARCH -> DECIDE
    //        (pawn to the last row: PROMOTE first; KEY1 -> MOVE, KEY2 -> back to IDLE)
    //   BOT_THINK --bot_done--> BOT_CHECK -> BOT_VERIFY --legal--> MOVE -> ... -> DECIDE -> IDLE
    //   (no move or an illegal move from the bot: bot_error, IDLE, a person moves for the bot)
    always @(posedge clock) begin
        if (reset) begin
            state             <= STATE_SETUP;       // choose the mode first
            game_mode         <= MODE_PVP;
            last_move_from    <= 6'd0;
            last_move_to      <= 6'd0;
            last_move_by_bot  <= 1'b0;
            bot_start         <= 1'b0;
            bot_error         <= 1'b0;
            bot_moving        <= 1'b0;
            settle_count      <= 1'b0;
            move_step         <= 2'd0;
            cursor_square     <= 6'd0;
            piece_selected    <= 1'b0;
            selected_square   <= 6'd0;
            legal_targets     <= 64'd0;
            in_check          <= 1'b0;
            promotion_pending <= 1'b0;
            promotion_choice  <= 2'd0;
            game_over         <= 1'b0;
            winner            <= 1'b0;
            game_result       <= RESULT_NONE;
            scan_from         <= 6'd0;
            scan_to           <= 6'd0;
            legal_move_found  <= 1'b0;
            move_to           <= 6'd0;
            moving_piece      <= 4'd0;
            captured_piece    <= 4'd0;
        end else begin
            bot_start <= 1'b0;                          // one-clock pulse

            // The cursor can move at any time except while choosing a promotion piece or the mode.
            // Adding 1 to a 3-bit value wraps 7 -> 0. The mouse pointer puts it on a square directly.
            if ((state != STATE_PROMOTE) && (state != STATE_SETUP)) begin
                if (pointer_set) begin
                    cursor_square <= pointer_square;
                end else begin
                    if (move_right) cursor_square[2:0] <= cursor_square[2:0] + 3'd1;
                    if (move_up)    cursor_square[5:3] <= cursor_square[5:3] + 3'd1;
                end
            end

            case (state)
                STATE_SETUP: begin
                    if (confirm) begin
                        settle_count <= 1'b0;
                        state        <= STATE_SETTLE;   // analyse the position, the bot may move first
                    end else if (move_right) begin
                        game_mode <= (game_mode == MODE_HUMAN_BLACK) ? MODE_PVP : game_mode + 2'd1;
                    end
                end

                STATE_IDLE: begin
                    // KEY[1] or a left click (the click comes after the pointer moved the cursor).
                    if ((confirm || pointer_click) && !game_over) begin
                        if (!piece_selected) begin
                            if (cursor_has_own_piece) begin
                                piece_selected  <= 1'b1;
                                selected_square <= cursor_square;
                                legal_targets   <= 64'd0;
                                scan_from       <= cursor_square;
                                scan_to         <= 6'd0;
                                state           <= STATE_SCAN;
                            end
                        end else if (cursor_square == selected_square) begin
                            piece_selected <= 1'b0;             // confirm twice = cancel
                            legal_targets  <= 64'd0;
                        end else if (cursor_has_own_piece) begin
                            selected_square <= cursor_square;   // another own piece: select it instead
                            legal_targets   <= 64'd0;
                            scan_from       <= cursor_square;
                            scan_to         <= 6'd0;
                            state           <= STATE_SCAN;
                        end else if (legal_targets[cursor_square]) begin
                            move_to        <= cursor_square;
                            moving_piece   <= selected_piece;
                            captured_piece <= cursor_piece;
                            move_step      <= 2'd0;
                            if (cursor_move_promotes) begin
                                promotion_pending <= 1'b1;
                                promotion_choice  <= 2'd0;      // queen first
                                state             <= STATE_PROMOTE;
                            end else begin
                                state <= STATE_MOVE;
                            end
                        end
                    end
                end

                STATE_SCAN: begin
                    if (result_valid)
                        legal_targets[result_to] <= result_legal;
                    scan_to <= scan_to + 6'd1;
                    if (scan_to == 6'd63)
                        state <= STATE_SCAN_LAST;
                end

                STATE_SCAN_LAST: begin
                    if (result_valid)
                        legal_targets[result_to] <= result_legal;
                    state <= STATE_IDLE;
                end

                STATE_PROMOTE: begin
                    if (confirm) begin
                        promotion_pending <= 1'b0;
                        state             <= STATE_MOVE;
                    end else if (move_up) begin                 // cancel: back to the selected pawn
                        promotion_pending <= 1'b0;
                        state             <= STATE_IDLE;
                    end else if (move_right) begin
                        promotion_choice  <= promotion_choice + 2'd1;
                    end
                end

                STATE_MOVE: begin
                    move_step <= move_step + 2'd1;
                    if (move_step == 2'd3) begin
                        piece_selected   <= 1'b0;
                        legal_targets    <= 64'd0;
                        last_move_from   <= move_from;
                        last_move_to     <= move_to;
                        last_move_by_bot <= bot_moving;
                        bot_moving       <= 1'b0;
                        settle_count     <= 1'b0;
                        state            <= STATE_SETTLE;
                    end
                end

                STATE_SETTLE: begin
                    settle_count <= 1'b1;
                    if (settle_count) begin
                        scan_from        <= 6'd0;
                        scan_to          <= 6'd0;
                        legal_move_found <= 1'b0;
                        state            <= STATE_SEARCH;
                    end
                end

                STATE_SEARCH: begin
                    if (result_valid && result_legal) begin
                        legal_move_found <= 1'b1;               // one legal move is enough
                        state            <= STATE_DECIDE;
                    end else if (!scan_from_is_own || scan_to == 6'd63) begin
                        // Next "from" square. Squares without an own piece are skipped in one clock.
                        scan_to <= 6'd0;
                        if (scan_from == 6'd63)
                            state <= STATE_SEARCH_LAST;
                        else
                            scan_from <= scan_from + 6'd1;
                    end else begin
                        scan_to <= scan_to + 6'd1;
                    end
                end

                STATE_SEARCH_LAST: begin
                    if (result_valid && result_legal)
                        legal_move_found <= 1'b1;
                    state <= STATE_DECIDE;
                end

                STATE_BOT_THINK: begin
                    if (bot_done) begin
                        if (bot_move_found) begin
                            selected_square  <= bot_move_from;   // the MOVE steps use selected_square as "from"
                            move_to          <= bot_move_to;
                            promotion_choice <= bot_move_promotion;
                            scan_from        <= bot_move_from;
                            scan_to          <= bot_move_to;
                            state            <= STATE_BOT_CHECK;
                        end else begin
                            bot_error <= 1'b1;
                            state     <= STATE_IDLE;
                        end
                    end
                end

                STATE_BOT_CHECK: begin                       // the validator sees scan_from / scan_to now
                    moving_piece   <= selected_piece;
                    captured_piece <= move_to_piece;
                    state          <= STATE_BOT_VERIFY;
                end

                STATE_BOT_VERIFY: begin
                    if (result_valid && result_legal) begin
                        bot_moving <= 1'b1;
                        move_step  <= 2'd0;
                        state      <= STATE_MOVE;
                    end else begin
                        bot_error <= 1'b1;
                        state     <= STATE_IDLE;
                    end
                end

                default: begin   // STATE_DECIDE
                    in_check <= position_in_check;
                    if (!legal_move_found) begin
                        game_over <= 1'b1;
                        if (position_in_check) begin
                            game_result <= RESULT_CHECKMATE;
                            winner      <= ~side_to_move;        // the side that just moved
                        end else begin
                            game_result <= RESULT_STALEMATE;
                        end
                    end else if (halfmove_clock >= 8'd100) begin
                        game_over   <= 1'b1;
                        game_result <= RESULT_FIFTY_MOVES;
                    end else if (insufficient_material) begin
                        game_over   <= 1'b1;
                        game_result <= RESULT_INSUFFICIENT;
                    end
                    if (!game_ends_now && bot_to_move && !bot_error) begin
                        bot_start <= 1'b1;
                        state     <= STATE_BOT_THINK;
                    end else begin
                        state <= STATE_IDLE;
                    end
                end
            endcase
        end
    end

endmodule
