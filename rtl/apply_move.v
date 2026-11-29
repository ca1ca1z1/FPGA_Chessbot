// apply_move.v
// Pure combinational: the position after one move.
//
// Give it a position and a move, get back the next position: all 64 squares
// plus the game info (side to move, castling rights, en passant, half-move clock).
// Special moves are recognised from the board itself:
//   - castling:   the king moves two columns, the rook jumps to the other side
//   - en passant: a pawn changes column onto an empty square, the pawn beside it is removed
//   - promotion:  a pawn reaches row 8 (white) or row 1 (black), promotion_choice picks the piece
//
// The move must be pseudo legal (move_checker says so). For other moves the
// output is meaningless. Used by move_validator (and through it by the bot);
// the search in v1.2.0 part 2 can use it to build child positions.

module apply_move (
    // Position before the move.
    input  wire [255:0] all_squares_flat,   // square N at bits [4*N+3 : 4*N]
    input  wire         side_to_move,
    input  wire [3:0]   castling_rights,    // bit 0 white kingside, 1 white queenside, 2 black kingside, 3 black queenside
    input  wire [7:0]   halfmove_clock,

    // The move.
    input  wire [5:0]   from_square,
    input  wire [5:0]   to_square,
    input  wire [1:0]   promotion_choice,   // 0 queen, 1 rook, 2 bishop, 3 knight (only used by promotions)

    // Position after the move.
    output wire [255:0] new_squares_flat,
    output wire         new_side_to_move,
    output wire [3:0]   new_castling_rights,
    output wire         new_en_passant_available,
    output wire [2:0]   new_en_passant_file,    // only meaningful when new_en_passant_available = 1
    output wire [7:0]   new_halfmove_clock
);

    localparam [2:0] PIECE_EMPTY = 3'd0;
    localparam [2:0] PIECE_PAWN  = 3'd1;
    localparam [2:0] PIECE_ROOK  = 3'd4;
    localparam [2:0] PIECE_QUEEN = 3'd5;
    localparam [2:0] PIECE_KING  = 3'd6;

    wire [3:0] moving_piece   = all_squares_flat[4*from_square +: 4];
    wire [3:0] captured_piece = all_squares_flat[4*to_square   +: 4];

    wire [2:0] from_row = from_square[5:3];
    wire [2:0] from_col = from_square[2:0];
    wire [2:0] to_row   = to_square[5:3];
    wire [2:0] to_col   = to_square[2:0];

    wire moving_pawn = (moving_piece[2:0] == PIECE_PAWN);
    wire moving_king = (moving_piece[2:0] == PIECE_KING);
    wire is_capture  = (captured_piece[2:0] != PIECE_EMPTY);

    // A pawn changing column onto an empty square can only be en passant.
    wire is_en_passant  = moving_pawn && (to_col != from_col) && !is_capture;
    wire is_promotion   = moving_pawn && ((to_row == 3'd7) || (to_row == 3'd0));
    wire is_double_step = moving_pawn && ((to_row == from_row + 3'd2) || (from_row == to_row + 3'd2));
    // The king moving two columns can only be castling.
    wire is_castle      = moving_king && ((to_col == from_col + 3'd2) || (from_col == to_col + 3'd2));

    // Promotion piece: queen 5, rook 4, bishop 3, knight 2.
    wire [2:0] promoted_type = PIECE_QUEEN - {1'b0, promotion_choice};
    wire [3:0] placed_piece  = is_promotion ? {moving_piece[3], promoted_type} : moving_piece;

    // En passant: the captured pawn stands beside the "from" square, in the "to" column.
    wire [5:0] en_passant_victim = {from_row, to_col};

    // Castling: kingside rook h -> f, queenside rook a -> d (same row as the king).
    wire       castle_kingside = (to_col == 3'd6);
    wire [5:0] rook_from = castle_kingside ? {from_row, 3'd7} : {from_row, 3'd0};
    wire [5:0] rook_to   = castle_kingside ? {from_row, 3'd5} : {from_row, 3'd3};

    genvar square_number;
    generate
        for (square_number = 0; square_number < 64; square_number = square_number + 1) begin : make_move
            wire [3:0] piece_before = all_squares_flat[4*square_number +: 4];
            assign new_squares_flat[4*square_number +: 4] =
                (square_number == to_square)                          ? placed_piece :
                (square_number == from_square)                        ? 4'd0 :
                (is_en_passant && square_number == en_passant_victim) ? 4'd0 :
                (is_castle && square_number == rook_from)             ? 4'd0 :
                (is_castle && square_number == rook_to)               ? {moving_piece[3], PIECE_ROOK} :
                piece_before;
        end
    endgenerate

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

    assign new_side_to_move         = ~side_to_move;
    assign new_castling_rights      = castling_rights & ~rights_lost(from_square) & ~rights_lost(to_square);
    assign new_en_passant_available = is_double_step;
    assign new_en_passant_file      = from_col;
    assign new_halfmove_clock       = (moving_pawn || is_capture)       ? 8'd0 :
                                      (halfmove_clock == 8'd255)        ? 8'd255 : halfmove_clock + 8'd1;

endmodule
