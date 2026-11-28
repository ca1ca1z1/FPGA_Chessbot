// chess.v   (Quartus top-level entity)
//
//to connects chess_board to the DE1-SoC's physical pins.

//controls:
//   after reset: choose the mode, KEY[3] next ("PUP" two players, "PUE1St" play white
//              against the bot, "PUE2nd" play black against the bot), KEY[1] start
//   KEY[3]     move the cursor one column right (h wraps back to a)
//   KEY[2]     move the cursor one row up (row 8 wraps back to row 1)
//   KEY[1]     confirm: select a piece / move it to the cursor / cancel on the same square
//   KEY[0]     reset the board (pressed = reset)
//   promotion: KEY[3] next piece (queen, rook, bishop, knight), KEY[1] confirm, KEY[2] cancel the move
//
//display:
//   HEX5 HEX4  cursor square, for example "E2"
//   HEX3 HEX2  selected square (blank when nothing is selected)
//   HEX1 HEX0  "CH" = side to move is in check, "P" + q/r/b/n = choosing the promotion piece,
//              "AI" = the bot is thinking, "Er" = the bot failed (a person must move for it)
//   HEX3-HEX0  after the bot moved and nothing is selected: the bot's move, for example "E7E5"
//   HEX5-HEX0  while choosing the mode: "PUP   ", "PUE1St" or "PUE2nd" (U stands for V)
//   HEX3-HEX0  after the game ends: "nAtE" checkmate, "StAL" stalemate,
//              "dr50" draw by the 50-move rule, "drIn" draw by insufficient material
//   LEDR[3:0]  piece on the cursor square: {colour, type}
//   LEDR[4]    reset is active
//   LEDR[5]    a piece is selected
//   LEDR[6]    the selected piece may move to the cursor square
//   LEDR[7]    game over
//   LEDR[8]    winner (0 = white, 1 = black), valid after checkmate
//   LEDR[9]    side to move (0 = white)
module chess #(
    parameter DEBOUNCE_BITS = 20   // made small in simulation so button presses are quick
) (
    input  wire        CLOCK_50,   // 50 MHz clock on the board
    input  wire [3:0]  KEY,        // push buttons (active low)
    input  wire [9:0]  SW,         // SW[2:0] = bot search depth (not used by the v1.2.0 part 1 bot)
    output wire [9:0]  LEDR,
    output wire [6:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5   // 7-segment displays (active low)
);

    wire board_reset;
    reset_sync reset_control (.clk(CLOCK_50), .reset_request(~KEY[0]), .reset_out(board_reset));

    // One clean pulse per button press.
    wire right_pressed, up_pressed, confirm_pressed;
    button_press #(.DEBOUNCE_BITS(DEBOUNCE_BITS)) right_button
        (.clock(CLOCK_50), .reset(board_reset), .button_n(KEY[3]), .pressed(right_pressed));
    button_press #(.DEBOUNCE_BITS(DEBOUNCE_BITS)) up_button
        (.clock(CLOCK_50), .reset(board_reset), .button_n(KEY[2]), .pressed(up_pressed));
    button_press #(.DEBOUNCE_BITS(DEBOUNCE_BITS)) confirm_button
        (.clock(CLOCK_50), .reset(board_reset), .button_n(KEY[1]), .pressed(confirm_pressed));

    // Board <-> game connections.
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

    // Game status. legal_targets is not shown anywhere yet; it is for the VGA highlight later.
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

    // Mode and bot.
    wire         mode_selecting;
    wire [1:0]   game_mode;
    wire [5:0]   last_move_from;
    wire [5:0]   last_move_to;
    wire         last_move_by_bot;
    wire         bot_start;
    wire         bot_thinking;
    wire         bot_error;
    wire         bot_done;
    wire         bot_move_found;
    wire [5:0]   bot_move_from;
    wire [5:0]   bot_move_to;
    wire [1:0]   bot_move_promotion;

    wire [3:0]   piece_on_cursor_square;

    chess_board board (
        .clock(CLOCK_50),
        .reset(board_reset),  // synchronized release; board reset remains synchronous

        .write_square_enable(write_square_enable),
        .write_square_index(write_square_index),
        .write_square_piece(write_square_piece),
        .write_game_info_enable(write_game_info_enable),
        .new_side_to_move(new_side_to_move),
        .new_castling_rights(new_castling_rights),
        .new_en_passant_available(new_en_passant_available),
        .new_en_passant_file(new_en_passant_file),
        .new_halfmove_clock(new_halfmove_clock),

        //the cursor chooses the square, board tells us the piece on it.
        .read_square_index(cursor_square),
        .read_square_piece(piece_on_cursor_square),

        .all_squares_flat(all_squares_flat),
        .side_to_move(side_to_move),
        .castling_rights(castling_rights),
        .en_passant_available(en_passant_available),
        .en_passant_file(en_passant_file),
        .halfmove_clock(halfmove_clock)
    );

    chess_game game (
        .clock(CLOCK_50),
        .reset(board_reset),

        .move_right(right_pressed),
        .move_up(up_pressed),
        .confirm(confirm_pressed),

        .all_squares_flat(all_squares_flat),
        .side_to_move(side_to_move),
        .castling_rights(castling_rights),
        .en_passant_available(en_passant_available),
        .en_passant_file(en_passant_file),
        .halfmove_clock(halfmove_clock),

        .write_square_enable(write_square_enable),
        .write_square_index(write_square_index),
        .write_square_piece(write_square_piece),
        .write_game_info_enable(write_game_info_enable),
        .new_side_to_move(new_side_to_move),
        .new_castling_rights(new_castling_rights),
        .new_en_passant_available(new_en_passant_available),
        .new_en_passant_file(new_en_passant_file),
        .new_halfmove_clock(new_halfmove_clock),

        .cursor_square(cursor_square),
        .piece_selected(piece_selected),
        .selected_square(selected_square),
        .move_legal(move_legal),
        .legal_targets(legal_targets),
        .in_check(in_check),
        .promotion_pending(promotion_pending),
        .promotion_choice(promotion_choice),
        .game_over(game_over),
        .winner(winner),
        .game_result(game_result),
        .busy(),

        .mode_selecting(mode_selecting),
        .game_mode(game_mode),
        .last_move_from(last_move_from),
        .last_move_to(last_move_to),
        .last_move_by_bot(last_move_by_bot),
        .bot_start(bot_start),
        .bot_thinking(bot_thinking),
        .bot_error(bot_error),
        .bot_done(bot_done),
        .bot_move_found(bot_move_found),
        .bot_move_from(bot_move_from),
        .bot_move_to(bot_move_to),
        .bot_move_promotion(bot_move_promotion)
    );

    // The computer player. It reads the same board as the game.
    chess_bot bot (
        .clock(CLOCK_50),
        .reset(board_reset),
        .start(bot_start),
        .search_depth(SW[2:0]),
        .all_squares_flat(all_squares_flat),
        .side_to_move(side_to_move),
        .castling_rights(castling_rights),
        .en_passant_available(en_passant_available),
        .en_passant_file(en_passant_file),
        .halfmove_clock(halfmove_clock),
        .busy(),
        .done(bot_done),
        .move_found(bot_move_found),
        .move_from(bot_move_from),
        .move_to(bot_move_to),
        .move_promotion(bot_move_promotion),
        .move_score()
    );

    assign LEDR[3:0] = piece_on_cursor_square;
    assign LEDR[4]   = board_reset;             // reset active indicator
    assign LEDR[5]   = piece_selected;
    assign LEDR[6]   = move_legal;
    assign LEDR[7]   = game_over;
    assign LEDR[8]   = winner;
    assign LEDR[9]   = side_to_move;

    // ---- 7-segment displays: segments are {g,f,e,d,c,b,a}, 0 = lit ----
    localparam [6:0] SEGMENTS_BLANK = 7'b1111111;

    // Column 0-7 shown as A b C d E F G H.
    function [6:0] file_letter_segments;
        input [2:0] file_column;
        begin
            case (file_column)
                3'd0: file_letter_segments = 7'b0001000;   // A
                3'd1: file_letter_segments = 7'b0000011;   // b
                3'd2: file_letter_segments = 7'b1000110;   // C
                3'd3: file_letter_segments = 7'b0100001;   // d
                3'd4: file_letter_segments = 7'b0000110;   // E
                3'd5: file_letter_segments = 7'b0001110;   // F
                3'd6: file_letter_segments = 7'b1000010;   // G
                default: file_letter_segments = 7'b0001001; // H
            endcase
        end
    endfunction

    // Row 0-7 shown as 1-8.
    function [6:0] rank_digit_segments;
        input [2:0] rank_row;
        begin
            case (rank_row)
                3'd0: rank_digit_segments = 7'b1111001;    // 1
                3'd1: rank_digit_segments = 7'b0100100;    // 2
                3'd2: rank_digit_segments = 7'b0110000;    // 3
                3'd3: rank_digit_segments = 7'b0011001;    // 4
                3'd4: rank_digit_segments = 7'b0010010;    // 5
                3'd5: rank_digit_segments = 7'b0000010;    // 6
                3'd6: rank_digit_segments = 7'b1111000;    // 7
                default: rank_digit_segments = 7'b0000000; // 8
            endcase
        end
    endfunction

    // Letters that the 7-segment displays can show.
    localparam [6:0] SEGMENTS_A = 7'b0001000;
    localparam [6:0] SEGMENTS_b = 7'b0000011;
    localparam [6:0] SEGMENTS_C = 7'b1000110;
    localparam [6:0] SEGMENTS_d = 7'b0100001;
    localparam [6:0] SEGMENTS_E = 7'b0000110;
    localparam [6:0] SEGMENTS_H = 7'b0001001;
    localparam [6:0] SEGMENTS_I = 7'b1001111;   // left segments, so it does not look like a 1
    localparam [6:0] SEGMENTS_L = 7'b1000111;
    localparam [6:0] SEGMENTS_n = 7'b0101011;
    localparam [6:0] SEGMENTS_P = 7'b0001100;
    localparam [6:0] SEGMENTS_q = 7'b0011000;
    localparam [6:0] SEGMENTS_r = 7'b0101111;
    localparam [6:0] SEGMENTS_S = 7'b0010010;   // also the digit 5
    localparam [6:0] SEGMENTS_t = 7'b0000111;
    localparam [6:0] SEGMENTS_0 = 7'b1000000;
    localparam [6:0] SEGMENTS_U = 7'b1000001;   // stands for V in "PUP" / "PUE"
    localparam [6:0] SEGMENTS_1 = 7'b1111001;
    localparam [6:0] SEGMENTS_2 = 7'b0100100;

    // Same codes as chess_game.
    localparam [1:0] MODE_PVP         = 2'd0;
    localparam [1:0] MODE_HUMAN_WHITE = 2'd1;
    localparam [2:0] RESULT_CHECKMATE    = 3'd1;
    localparam [2:0] RESULT_STALEMATE    = 3'd2;
    localparam [2:0] RESULT_FIFTY_MOVES  = 3'd3;

    // Promotion piece letter: 0 queen, 1 rook, 2 bishop, 3 knight.
    reg [6:0] promotion_letter;
    always @(*) begin
        case (promotion_choice)
            2'd0:    promotion_letter = SEGMENTS_q;
            2'd1:    promotion_letter = SEGMENTS_r;
            2'd2:    promotion_letter = SEGMENTS_b;
            default: promotion_letter = SEGMENTS_n;
        endcase
    end

    // Four-letter result word on HEX3..HEX0 once the game is over.
    reg [27:0] result_word;
    always @(*) begin
        case (game_result)
            RESULT_CHECKMATE:   result_word = {SEGMENTS_n, SEGMENTS_A, SEGMENTS_t, SEGMENTS_E};   // "nAtE"
            RESULT_STALEMATE:   result_word = {SEGMENTS_S, SEGMENTS_t, SEGMENTS_A, SEGMENTS_L};   // "StAL"
            RESULT_FIFTY_MOVES: result_word = {SEGMENTS_d, SEGMENTS_r, SEGMENTS_S, SEGMENTS_0};   // "dr50"
            default:            result_word = {SEGMENTS_d, SEGMENTS_r, SEGMENTS_I, SEGMENTS_n};   // "drIn"
        endcase
    end

    // Six-letter mode word on HEX5..HEX0 while choosing the mode.
    reg [41:0] mode_word;
    always @(*) begin
        case (game_mode)
            MODE_PVP:         mode_word = {SEGMENTS_P, SEGMENTS_U, SEGMENTS_P,
                                           SEGMENTS_BLANK, SEGMENTS_BLANK, SEGMENTS_BLANK};   // "PUP   "
            MODE_HUMAN_WHITE: mode_word = {SEGMENTS_P, SEGMENTS_U, SEGMENTS_E,
                                           SEGMENTS_1, SEGMENTS_S, SEGMENTS_t};               // "PUE1St"
            default:          mode_word = {SEGMENTS_P, SEGMENTS_U, SEGMENTS_E,
                                           SEGMENTS_2, SEGMENTS_n, SEGMENTS_d};               // "PUE2nd"
        endcase
    end

    // The bot's last move is shown while nothing is selected.
    wire show_bot_move = last_move_by_bot && !piece_selected;

    // Two-letter status on HEX1 HEX0 while the game is running.
    wire [13:0] status_word = promotion_pending ? {SEGMENTS_P, promotion_letter} :
                              bot_error         ? {SEGMENTS_E, SEGMENTS_r} :
                              bot_thinking      ? {SEGMENTS_A, SEGMENTS_I} :
                              show_bot_move     ? {file_letter_segments(last_move_to[2:0]),
                                                   rank_digit_segments(last_move_to[5:3])} :
                              in_check          ? {SEGMENTS_C, SEGMENTS_H} :
                                                  {SEGMENTS_BLANK, SEGMENTS_BLANK};

    // HEX3 HEX2: the selected square, or where the bot's last move came from.
    wire [13:0] square_word = piece_selected ? {file_letter_segments(selected_square[2:0]),
                                                rank_digit_segments(selected_square[5:3])} :
                              show_bot_move  ? {file_letter_segments(last_move_from[2:0]),
                                                rank_digit_segments(last_move_from[5:3])} :
                                               {SEGMENTS_BLANK, SEGMENTS_BLANK};

    assign HEX5 = mode_selecting ? mode_word[41:35] : file_letter_segments(cursor_square[2:0]);
    assign HEX4 = mode_selecting ? mode_word[34:28] : rank_digit_segments(cursor_square[5:3]);
    assign HEX3 = mode_selecting ? mode_word[27:21] : game_over ? result_word[27:21] : square_word[13:7];
    assign HEX2 = mode_selecting ? mode_word[20:14] : game_over ? result_word[20:14] : square_word[6:0];
    assign HEX1 = mode_selecting ? mode_word[13:7]  : game_over ? result_word[13:7]  : status_word[13:7];
    assign HEX0 = mode_selecting ? mode_word[6:0]   : game_over ? result_word[6:0]   : status_word[6:0];

endmodule
