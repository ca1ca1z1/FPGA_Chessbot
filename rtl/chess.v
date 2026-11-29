// chess.v   (Quartus top-level entity)
//
//to connects chess_board to the DE1-SoC's physical pins, and draws the board on a VGA monitor.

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
//   mouse      PS/2 mouse on the PS/2 port: the pointer (an arrow on the VGA board) moves the
//              cursor, a left click works like KEY[1]. Promotion is still chosen with the KEYs.
//   VGA        320x240, 9-bit colour: the board (30x30 pixels per square) in the middle,
//              white at the bottom; redrawn continuously from the board registers
module chess #(
    parameter DEBOUNCE_BITS       = 20,     // made small in simulation so button presses are quick
    // PS/2 timing, made small in simulation (see mouse_decoder / ps2_controller).
    parameter PS2_INHIBIT_CYCLES  = 6000,
    parameter PS2_RX_TIMEOUT_BITS = 17,
    parameter PS2_TX_TIMEOUT_BITS = 20,
    parameter MOUSE_TIMEOUT_BITS  = 27
) (
    input  wire        CLOCK_50,   // 50 MHz clock on the board
    input  wire [3:0]  KEY,        // push buttons (active low)
    input  wire [9:0]  SW,         // SW[2:0] = bot search depth (not used by the v1.2.0 part 1 bot)
    output wire [9:0]  LEDR,
    output wire [6:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5,   // 7-segment displays
    // VGA physical outputs
    output wire [7:0]  VGA_R,
    output wire [7:0]  VGA_G,
    output wire [7:0]  VGA_B,
    output wire        VGA_HS,
    output wire        VGA_VS,
    output wire        VGA_BLANK_N,
    output wire        VGA_SYNC_N,
    output wire        VGA_CLK,
    // PS/2 port (open collector, both directions)
    inout  wire        PS2_CLK,
    inout  wire        PS2_DAT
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

    // PS/2 mouse: pointer position on the board, the square under it, and left clicks.
    wire       mouse_ready;
    wire [7:0] pointer_x, pointer_y;     // board pixels 0..239
    wire       pointer_set, pointer_click;
    wire [5:0] pointer_square;

    mouse_decoder #(
        .INHIBIT_CYCLES(PS2_INHIBIT_CYCLES),
        .RX_TIMEOUT_BITS(PS2_RX_TIMEOUT_BITS),
        .TX_TIMEOUT_BITS(PS2_TX_TIMEOUT_BITS),
        .TIMEOUT_BITS(MOUSE_TIMEOUT_BITS)
    ) mouse (
        .clock(CLOCK_50), .reset(board_reset),
        .ps2_clk(PS2_CLK), .ps2_dat(PS2_DAT),
        .mouse_ready(mouse_ready),
        .pointer_x(pointer_x), .pointer_y(pointer_y),
        .cursor_set(pointer_set), .cursor_square(pointer_square),
        .click(pointer_click)
    );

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
        .reset(board_reset),

        .write_square_enable(write_square_enable),
        .write_square_index(write_square_index),
        .write_square_piece(write_square_piece),
        .write_game_info_enable(write_game_info_enable),
        .new_side_to_move(new_side_to_move),
        .new_castling_rights(new_castling_rights),
        .new_en_passant_available(new_en_passant_available),
        .new_en_passant_file(new_en_passant_file),
        .new_halfmove_clock(new_halfmove_clock),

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
        .pointer_set(pointer_set),
        .pointer_square(pointer_square),
        .pointer_click(pointer_click),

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

// ==========================================
    // VGA BOARD & PIECE RENDERER  (30x30 visible pixels per square)
    // ==========================================
    // Each sprite ROM is 32x32 with a 1-pixel border (rows/cols 0 and 31).
    // We skip the border and read only sprite pixels 1..30, so every square
    // is 30x30 on screen and the whole board is 240x240.
    localparam [8:0] BOARD_X_OFFSET = 9'd40;   // (320 - 240) / 2, centers the board
    localparam [7:0] BOARD_Y_OFFSET = 8'd0;    // 8 * 30 = 240 rows = full height

    reg [4:0] px;         // 0..29  pixel x inside the current square
    reg [4:0] py;         // 0..29  pixel y inside the current square
    reg [2:0] file_cnt;   // 0..7   square column (a..h)
    reg [2:0] row_cnt;    // 0..7   square row on screen, 0 = top
    reg [7:0] scan_x;     // 0..239 pixel x within the board
    reg [7:0] scan_y;     // 0..239 pixel y within the board

    always @(posedge CLOCK_50) begin
        if (board_reset) begin
            px       <= 5'd0;
            py       <= 5'd0;
            file_cnt <= 3'd0;
            row_cnt  <= 3'd0;
            scan_x   <= 8'd0;
            scan_y   <= 8'd0;
        end else begin
            // ---- x direction ----
            if (px == 5'd29) begin
                px <= 5'd0;
                if (file_cnt == 3'd7) file_cnt <= 3'd0;
                else                  file_cnt <= file_cnt + 3'd1;
            end else begin
                px <= px + 5'd1;
            end

            if (scan_x == 8'd239) scan_x <= 8'd0;
            else                  scan_x <= scan_x + 8'd1;

            // ---- y direction: advance once per finished scanline ----
            if (scan_x == 8'd239) begin
                if (py == 5'd29) begin
                    py <= 5'd0;
                    if (row_cnt == 3'd7) row_cnt <= 3'd0;
                    else                 row_cnt <= row_cnt + 3'd1;
                end else begin
                    py <= py + 5'd1;
                end

                if (scan_y == 8'd239) scan_y <= 8'd0;
                else                  scan_y <= scan_y + 8'd1;
            end
        end
    end

    wire [2:0] board_file = file_cnt;
    wire [2:0] board_rank = 3'd7 - row_cnt;      // White at the bottom

    // +1 skips the border: sprite rows/cols 1..30 are used
    wire [4:0] rom_x       = px + 5'd1;
    wire [4:0] rom_y       = py + 5'd1;
    wire [9:0] rom_address = {rom_y, rom_x};

    wire is_light_sq = board_file[0] ^ board_rank[0];

    wire [5:0] sq_index      = {board_rank, board_file};
    wire [3:0] current_piece = all_squares_flat[sq_index * 4 +: 4];

    // 2-cycle pipeline delay registers for the registered ROM output
    reg [3:0] piece_d1, piece_d2;
    reg       light_d1, light_d2;
    reg [8:0] vga_x_d1, vga_x_d2;
    reg [7:0] vga_y_d1, vga_y_d2;
    reg       write_d1, write_d2;

    // ---- Mouse pointer: a 8x13 arrow with its tip at (pointer_x, pointer_y) ----
    // Each row: {outline bits, fill bits}, bit 7 = leftmost pixel.
    function [15:0] arrow_row;
        input [3:0] row;
        begin
            case (row)
                4'd0:  arrow_row = {8'b10000000, 8'b00000000};
                4'd1:  arrow_row = {8'b11000000, 8'b00000000};
                4'd2:  arrow_row = {8'b10100000, 8'b01000000};
                4'd3:  arrow_row = {8'b10010000, 8'b01100000};
                4'd4:  arrow_row = {8'b10001000, 8'b01110000};
                4'd5:  arrow_row = {8'b10000100, 8'b01111000};
                4'd6:  arrow_row = {8'b10000010, 8'b01111100};
                4'd7:  arrow_row = {8'b10000001, 8'b01111110};
                4'd8:  arrow_row = {8'b10001111, 8'b01110000};
                4'd9:  arrow_row = {8'b11010100, 8'b00101000};
                4'd10: arrow_row = {8'b10010100, 8'b00001000};
                4'd11: arrow_row = {8'b00001010, 8'b00000100};
                4'd12: arrow_row = {8'b00000110, 8'b00000000};
                default: arrow_row = 16'd0;
            endcase
        end
    endfunction

    // Position of the pixel being drawn relative to the pointer tip.
    wire signed [9:0] arrow_dx = $signed({2'b00, scan_x}) - $signed({2'b00, pointer_x});
    wire signed [9:0] arrow_dy = $signed({2'b00, scan_y}) - $signed({2'b00, pointer_y});
    wire        in_arrow_box = mouse_ready && (arrow_dx >= 0) && (arrow_dx < 8) && (arrow_dy >= 0) && (arrow_dy < 13);
    wire [15:0] arrow_bits   = arrow_row(arrow_dy[3:0]);
    wire [2:0]  arrow_column = 3'd7 - arrow_dx[2:0];
    wire        arrow_outline_now = in_arrow_box && arrow_bits[8 + arrow_column];
    wire        arrow_fill_now    = in_arrow_box && arrow_bits[arrow_column];

    reg arrow_outline_d1, arrow_outline_d2;
    reg arrow_fill_d1,    arrow_fill_d2;

    always @(posedge CLOCK_50) begin
        if (board_reset) begin
            arrow_outline_d1 <= 1'b0; arrow_outline_d2 <= 1'b0;
            arrow_fill_d1    <= 1'b0; arrow_fill_d2    <= 1'b0;
        end else begin
            arrow_outline_d1 <= arrow_outline_now; arrow_outline_d2 <= arrow_outline_d1;
            arrow_fill_d1    <= arrow_fill_now;    arrow_fill_d2    <= arrow_fill_d1;
        end
    end

    always @(posedge CLOCK_50) begin
        if (board_reset) begin
            piece_d1 <= 4'd0; piece_d2 <= 4'd0;
            light_d1 <= 1'b0; light_d2 <= 1'b0;
            vga_x_d1 <= 9'd0; vga_x_d2 <= 9'd0;
            vga_y_d1 <= 8'd0; vga_y_d2 <= 8'd0;
            write_d1 <= 1'b0; write_d2 <= 1'b0;
        end else begin
            piece_d1 <= current_piece;
            piece_d2 <= piece_d1;

            light_d1 <= is_light_sq;
            light_d2 <= light_d1;

            vga_x_d1 <= {1'b0, scan_x} + BOARD_X_OFFSET;
            vga_x_d2 <= vga_x_d1;

            vga_y_d1 <= scan_y + BOARD_Y_OFFSET;
            vga_y_d2 <= vga_y_d1;

            write_d1 <= 1'b1;
            write_d2 <= write_d1;
        end
    end
// --- Instantiate all 26 Piece & Square ROMs ---
    wire [8:0] col_eg,  col_et;
    wire [8:0] col_wpg, col_wpt, col_bpg, col_bpt;
    wire [8:0] col_wrg, col_wrt, col_brg, col_brt;
    wire [8:0] col_wbg, col_wbt, col_bbg, col_bbt;
    wire [8:0] col_wng, col_wnt, col_bng, col_bnt;
    wire [8:0] col_wqg, col_wqt, col_bqg, col_bqt;
    wire [8:0] col_wkg, col_wkt, col_bkg, col_bkt;

    rom_eg  u_rom_eg  (.address(rom_address), .clock(CLOCK_50), .q(col_eg));
    rom_et  u_rom_et  (.address(rom_address), .clock(CLOCK_50), .q(col_et));

    rom_wpg u_rom_wpg (.address(rom_address), .clock(CLOCK_50), .q(col_wpg));
    rom_wpt u_rom_wpt (.address(rom_address), .clock(CLOCK_50), .q(col_wpt));
    rom_bpg u_rom_bpg (.address(rom_address), .clock(CLOCK_50), .q(col_bpg));
    rom_bpt u_rom_bpt (.address(rom_address), .clock(CLOCK_50), .q(col_bpt));

    rom_wrg u_rom_wrg (.address(rom_address), .clock(CLOCK_50), .q(col_wrg));
    rom_wrt u_rom_wrt (.address(rom_address), .clock(CLOCK_50), .q(col_wrt));
    rom_brg u_rom_brg (.address(rom_address), .clock(CLOCK_50), .q(col_brg));
    rom_brt u_rom_brt (.address(rom_address), .clock(CLOCK_50), .q(col_brt));

    rom_wbg u_rom_wbg (.address(rom_address), .clock(CLOCK_50), .q(col_wbg));
    rom_wbt u_rom_wbt (.address(rom_address), .clock(CLOCK_50), .q(col_wbt));
    rom_bbg u_rom_bbg (.address(rom_address), .clock(CLOCK_50), .q(col_bbg));
    rom_bbt u_rom_bbt (.address(rom_address), .clock(CLOCK_50), .q(col_bbt));

    rom_wng u_rom_wng (.address(rom_address), .clock(CLOCK_50), .q(col_wng));
    rom_wnt u_rom_wnt (.address(rom_address), .clock(CLOCK_50), .q(col_wnt));
    rom_bng u_rom_bng (.address(rom_address), .clock(CLOCK_50), .q(col_bng));
    rom_bnt u_rom_bnt (.address(rom_address), .clock(CLOCK_50), .q(col_bnt));

    rom_wqg u_rom_wqg (.address(rom_address), .clock(CLOCK_50), .q(col_wqg));
    rom_wqt u_rom_wqt (.address(rom_address), .clock(CLOCK_50), .q(col_wqt));
    rom_bqg u_rom_bqg (.address(rom_address), .clock(CLOCK_50), .q(col_bqg));
    rom_bqt u_rom_bqt (.address(rom_address), .clock(CLOCK_50), .q(col_bqt));

    rom_wkg u_rom_wkg (.address(rom_address), .clock(CLOCK_50), .q(col_wkg));
    rom_wkt u_rom_wkt (.address(rom_address), .clock(CLOCK_50), .q(col_wkt));
    rom_bkg u_rom_bkg (.address(rom_address), .clock(CLOCK_50), .q(col_bkg));
    rom_bkt u_rom_bkt (.address(rom_address), .clock(CLOCK_50), .q(col_bkt));

    // --- Multiplexer selecting the right sprite pixel ---
    reg [8:0] selected_pixel_color;
    always @(*) begin
        case (piece_d2)
            4'b0001: selected_pixel_color = light_d2 ? col_wpt : col_wpg; // White Pawn
            4'b0100: selected_pixel_color = light_d2 ? col_wrt : col_wrg; // White Rook
            4'b0011: selected_pixel_color = light_d2 ? col_wbt : col_wbg; // White Bishop
            4'b0010: selected_pixel_color = light_d2 ? col_wnt : col_wng; // White Knight
            4'b0101: selected_pixel_color = light_d2 ? col_wqt : col_wqg; // White Queen
            4'b0110: selected_pixel_color = light_d2 ? col_wkt : col_wkg; // White King

            4'b1001: selected_pixel_color = light_d2 ? col_bpt : col_bpg; // Black Pawn
            4'b1100: selected_pixel_color = light_d2 ? col_brt : col_brg; // Black Rook
            4'b1011: selected_pixel_color = light_d2 ? col_bbt : col_bbg; // Black Bishop
            4'b1010: selected_pixel_color = light_d2 ? col_bnt : col_bng; // Black Knight
            4'b1101: selected_pixel_color = light_d2 ? col_bqt : col_bqg; // Black Queen
            4'b1110: selected_pixel_color = light_d2 ? col_bkt : col_bkg; // Black King

            default: selected_pixel_color = light_d2 ? col_et  : col_eg;  // Empty Square
        endcase
    end


    // The pointer is drawn over the board: black outline, white inside.
    wire [8:0] pixel_color = arrow_outline_d2 ? 9'b000_000_000 :
                             arrow_fill_d2    ? 9'b111_111_111 : selected_pixel_color;

    // Instantiate VGA Adapter
    vga_adapter display_adapter (
        .resetn(~board_reset),
        .clock(CLOCK_50),
        .color(pixel_color),
        .x(vga_x_d2),
        .y(vga_y_d2),
        .write(write_d2),
        .VGA_R(VGA_R),
        .VGA_G(VGA_G),
        .VGA_B(VGA_B),
        .VGA_HS(VGA_HS),
        .VGA_VS(VGA_VS),
        .VGA_BLANK_N(VGA_BLANK_N),
        .VGA_SYNC_N(VGA_SYNC_N),
        .VGA_CLK(VGA_CLK)
    );
    defparam display_adapter.RESOLUTION  = "320x240";
    defparam display_adapter.COLOR_DEPTH = 9;
    defparam display_adapter.BACKGROUND_IMAGE = "MIF/black.mif";

    // ==========================================
    // LED & 7-SEGMENT ASSIGNMENTS
    // ==========================================
    assign LEDR[3:0] = piece_on_cursor_square;
    assign LEDR[4]   = board_reset;
    assign LEDR[5]   = piece_selected;
    assign LEDR[6]   = move_legal;
    assign LEDR[7]   = game_over;
    assign LEDR[8]   = winner;
    assign LEDR[9]   = side_to_move;

    localparam [6:0] SEGMENTS_BLANK = 7'b1111111;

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

    localparam [6:0] SEGMENTS_A = 7'b0001000;
    localparam [6:0] SEGMENTS_b = 7'b0000011;
    localparam [6:0] SEGMENTS_C = 7'b1000110;
    localparam [6:0] SEGMENTS_d = 7'b0100001;
    localparam [6:0] SEGMENTS_E = 7'b0000110;
    localparam [6:0] SEGMENTS_H = 7'b0001001;
    localparam [6:0] SEGMENTS_I = 7'b1001111;   
    localparam [6:0] SEGMENTS_L = 7'b1000111;
    localparam [6:0] SEGMENTS_n = 7'b0101011;
    localparam [6:0] SEGMENTS_P = 7'b0001100;
    localparam [6:0] SEGMENTS_q = 7'b0011000;
    localparam [6:0] SEGMENTS_r = 7'b0101111;
    localparam [6:0] SEGMENTS_S = 7'b0010010;   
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

    reg [6:0] promotion_letter;
    always @(*) begin
        case (promotion_choice)
            2'd0:    promotion_letter = SEGMENTS_q;
            2'd1:    promotion_letter = SEGMENTS_r;
            2'd2:    promotion_letter = SEGMENTS_b;
            default: promotion_letter = SEGMENTS_n;
        endcase
    end

    reg [27:0] result_word;
    always @(*) begin
        case (game_result)
            RESULT_CHECKMATE:   result_word = {SEGMENTS_n, SEGMENTS_A, SEGMENTS_t, SEGMENTS_E};   
            RESULT_STALEMATE:   result_word = {SEGMENTS_S, SEGMENTS_t, SEGMENTS_A, SEGMENTS_L};   
            RESULT_FIFTY_MOVES: result_word = {SEGMENTS_d, SEGMENTS_r, SEGMENTS_S, SEGMENTS_0};   
            default:            result_word = {SEGMENTS_d, SEGMENTS_r, SEGMENTS_I, SEGMENTS_n};   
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