// position_info.v
// Facts about a position that the rules need, registered (valid one clock after
// the position is stable):
//   in_check               the side to move is in check
//   castle_kingside_safe   not in check, and the f and g squares of the home row are not attacked
//   castle_queenside_safe  not in check, and the d and c squares of the home row are not attacked
//   insufficient_material  nobody can ever checkmate (draw)
//
// Used by chess_game for the real board and by chess_bot for the position it is
// thinking about. move_validator needs the two castle_*_safe flags.

module position_info (
    input  wire         clock,
    input  wire [255:0] all_squares_flat,   // square N at bits [4*N+3 : 4*N]
    input  wire         side_to_move,       // 0 = white, 1 = black

    output reg          in_check,
    output reg          castle_kingside_safe,
    output reg          castle_queenside_safe,
    output reg          insufficient_material
);

    localparam [2:0] PIECE_PAWN   = 3'd1;
    localparam [2:0] PIECE_KNIGHT = 3'd2;
    localparam [2:0] PIECE_BISHOP = 3'd3;
    localparam [2:0] PIECE_ROOK   = 3'd4;
    localparam [2:0] PIECE_QUEEN  = 3'd5;
    localparam [2:0] PIECE_KING   = 3'd6;

    wire [63:0] opponent_attacks;
    attack_map position_attacks (
        .all_squares_flat(all_squares_flat),
        .by_color(~side_to_move),
        .attacked(opponent_attacks)
    );

    wire [63:0] own_king;
    wire [63:0] pawn_rook_or_queen;   // any of these on the board: mate is still possible
    wire [63:0] knights;
    wire [63:0] bishops_on_light;
    wire [63:0] bishops_on_dark;
    genvar square_number;
    generate
        for (square_number = 0; square_number < 64; square_number = square_number + 1) begin : classify_square
            localparam LIGHT_SQUARE = ((square_number / 8 + square_number % 8) % 2) == 1;   // a1 is dark
            wire [2:0] piece_type  = all_squares_flat[4*square_number +: 3];
            wire       piece_color = all_squares_flat[4*square_number + 3];
            assign own_king[square_number]           = (piece_type == PIECE_KING) && (piece_color == side_to_move);
            assign pawn_rook_or_queen[square_number] = (piece_type == PIECE_PAWN) || (piece_type == PIECE_ROOK)
                                                       || (piece_type == PIECE_QUEEN);
            assign knights[square_number]            = (piece_type == PIECE_KNIGHT);
            assign bishops_on_light[square_number]   = (piece_type == PIECE_BISHOP) &&  LIGHT_SQUARE;
            assign bishops_on_dark[square_number]    = (piece_type == PIECE_BISHOP) && !LIGHT_SQUARE;
        end
    endgenerate

    // Insufficient material: no pawns, rooks or queens, and either
    //   at most one knight or bishop on the whole board (K v K, K+N v K, K+B v K), or
    //   no knights and all bishops on squares of one colour (e.g. K+B v K+B, same colour).
    wire [63:0] minor_pieces       = knights | bishops_on_light | bishops_on_dark;
    wire        at_most_one_minor  = ((minor_pieces & (minor_pieces - 64'd1)) == 64'd0);
    wire        bishops_one_colour = !(|knights) && (!(|bishops_on_light) || !(|bishops_on_dark));
    wire        insufficient_now   = !(|pawn_rook_or_queen) && (at_most_one_minor || bishops_one_colour);

    wire        in_check_now = |(opponent_attacks & own_king);

    // Castling squares the king stands on or crosses (home row: white 0-7, black 56-63).
    wire attacked_c = side_to_move ? opponent_attacks[58] : opponent_attacks[2];
    wire attacked_d = side_to_move ? opponent_attacks[59] : opponent_attacks[3];
    wire attacked_f = side_to_move ? opponent_attacks[61] : opponent_attacks[5];
    wire attacked_g = side_to_move ? opponent_attacks[62] : opponent_attacks[6];

    always @(posedge clock) begin
        in_check              <= in_check_now;
        castle_kingside_safe  <= !in_check_now && !attacked_f && !attacked_g;
        castle_queenside_safe <= !in_check_now && !attacked_d && !attacked_c;
        insufficient_material <= insufficient_now;
    end

endmodule
