// move_validator.v
// Full legality check for one move per clock, in a two-stage pipeline:
//   stage 1: move_checker (piece rules) and apply_move (the position after the move),
//            both registered
//   stage 2: attack_map on the position after the move: the mover's king must not be attacked
//
// The result comes out one clock after the move goes in. Besides "legal", the
// validator also gives the whole position after the move (out_squares_flat and
// the out_* game info), so a search can use it as the child position.

module move_validator (
    input  wire         clock,

    // Position.
    input  wire [255:0] all_squares_flat,
    input  wire         side_to_move,
    input  wire [3:0]   castling_rights,
    input  wire         castle_kingside_safe,
    input  wire         castle_queenside_safe,
    input  wire         en_passant_available,
    input  wire [2:0]   en_passant_file,
    input  wire [7:0]   halfmove_clock,

    // Move to check.
    input  wire         in_valid,
    input  wire [5:0]   from_square,
    input  wire [5:0]   to_square,
    input  wire [1:0]   promotion_choice,   // 0 queen, 1 rook, 2 bishop, 3 knight; does not change legality

    // Result, one clock later.
    output reg          out_valid,
    output reg  [5:0]   out_from_square,
    output reg  [5:0]   out_to_square,
    output wire         out_legal,

    // Position after the move (only meaningful when out_legal = 1).
    output reg  [255:0] out_squares_flat,
    output reg          out_side_to_move,
    output reg  [3:0]   out_castling_rights,
    output reg          out_en_passant_available,
    output reg  [2:0]   out_en_passant_file,
    output reg  [7:0]   out_halfmove_clock
);

    localparam [2:0] PIECE_KING = 3'd6;

    // ---------------- Stage 1 ----------------
    wire pseudo_legal;

    move_checker rules (
        .all_squares_flat(all_squares_flat),
        .from_square(from_square),
        .to_square(to_square),
        .side_to_move(side_to_move),
        .castling_rights(castling_rights),
        .castle_kingside_safe(castle_kingside_safe),
        .castle_queenside_safe(castle_queenside_safe),
        .en_passant_available(en_passant_available),
        .en_passant_file(en_passant_file),
        .pseudo_legal(pseudo_legal),
        .is_castle(),
        .is_en_passant()
    );

    wire [255:0] squares_after;
    wire         side_after;
    wire [3:0]   castling_after;
    wire         en_passant_available_after;
    wire [2:0]   en_passant_file_after;
    wire [7:0]   halfmove_after;

    apply_move make_move (
        .all_squares_flat(all_squares_flat),
        .side_to_move(side_to_move),
        .castling_rights(castling_rights),
        .halfmove_clock(halfmove_clock),
        .from_square(from_square),
        .to_square(to_square),
        .promotion_choice(promotion_choice),
        .new_squares_flat(squares_after),
        .new_side_to_move(side_after),
        .new_castling_rights(castling_after),
        .new_en_passant_available(en_passant_available_after),
        .new_en_passant_file(en_passant_file_after),
        .new_halfmove_clock(halfmove_after)
    );

    reg pseudo_legal_reg;

    always @(posedge clock) begin
        out_valid                <= in_valid;
        out_from_square          <= from_square;
        out_to_square            <= to_square;
        pseudo_legal_reg         <= pseudo_legal;
        out_squares_flat         <= squares_after;
        out_side_to_move         <= side_after;
        out_castling_rights      <= castling_after;
        out_en_passant_available <= en_passant_available_after;
        out_en_passant_file      <= en_passant_file_after;
        out_halfmove_clock       <= halfmove_after;
    end

    // ---------------- Stage 2 ----------------
    // The mover is the side NOT to move after the move.
    wire mover_color = ~out_side_to_move;

    wire [63:0] opponent_attacks;
    attack_map opponent (
        .all_squares_flat(out_squares_flat),
        .by_color(out_side_to_move),
        .attacked(opponent_attacks)
    );

    // Where is the mover's king after the move?
    wire [63:0] own_king_after;
    genvar square_number;
    generate
        for (square_number = 0; square_number < 64; square_number = square_number + 1) begin : find_king
            assign own_king_after[square_number] =
                (out_squares_flat[4*square_number +: 4] == {mover_color, PIECE_KING});
        end
    endgenerate

    wire king_attacked_after = |(opponent_attacks & own_king_after);

    assign out_legal = pseudo_legal_reg && !king_attacked_after;

endmodule
