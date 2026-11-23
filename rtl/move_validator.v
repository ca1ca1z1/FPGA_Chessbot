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

    // Move to check.
    input  wire         in_valid,
    input  wire [5:0]   from_square,
    input  wire [5:0]   to_square,

    // Result, one clock later.
    output reg          out_valid,
    output reg  [5:0]   out_from_square,
    output reg  [5:0]   out_to_square,
    output wire         out_legal
);

    localparam [2:0] PIECE_EMPTY = 3'd0;
    localparam [2:0] PIECE_ROOK  = 3'd4;
    localparam [2:0] PIECE_KING  = 3'd6;

    // ---------------- Stage 1 ----------------
    wire pseudo_legal, is_castle, is_en_passant;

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
        .is_castle(is_castle),
        .is_en_passant(is_en_passant)
    );

    wire [3:0] moving_piece = all_squares_flat[4*from_square +: 4];

    // En passant: the captured pawn stands beside the "from" square, in the "to" column.
    wire [5:0] en_passant_victim = {from_square[5:3], to_square[2:0]};

    // Castling: kingside rook h -> f, queenside rook a -> d (same row as the king).
    wire       castle_kingside = (to_square[2:0] == 3'd6);
    wire [5:0] rook_from = castle_kingside ? {from_square[5:3], 3'd7} : {from_square[5:3], 3'd0};
    wire [5:0] rook_to   = castle_kingside ? {from_square[5:3], 3'd5} : {from_square[5:3], 3'd3};

    wire [255:0] board_after;
    genvar square_number;
    generate
        for (square_number = 0; square_number < 64; square_number = square_number + 1) begin : make_move
            wire [3:0] piece_before = all_squares_flat[4*square_number +: 4];
            assign board_after[4*square_number +: 4] =
                (square_number == to_square)                       ? moving_piece :
                (square_number == from_square)                     ? 4'd0 :
                (is_en_passant && square_number == en_passant_victim) ? 4'd0 :
                (is_castle && square_number == rook_from)          ? 4'd0 :
                (is_castle && square_number == rook_to)            ? {moving_piece[3], PIECE_ROOK} :
                piece_before;
        end
    endgenerate

    reg [255:0] board_after_reg;
    reg         pseudo_legal_reg;
    reg         mover_color_reg;

    always @(posedge clock) begin
        out_valid        <= in_valid;
        out_from_square  <= from_square;
        out_to_square    <= to_square;
        board_after_reg  <= board_after;
        pseudo_legal_reg <= pseudo_legal;
        mover_color_reg  <= side_to_move;
    end

    // ---------------- Stage 2 ----------------
    wire [63:0] opponent_attacks;
    attack_map opponent (
        .all_squares_flat(board_after_reg),
        .by_color(~mover_color_reg),
        .attacked(opponent_attacks)
    );

    // Where is the mover's king after the move?
    wire [63:0] own_king_after;
    generate
        for (square_number = 0; square_number < 64; square_number = square_number + 1) begin : find_king
            assign own_king_after[square_number] =
                (board_after_reg[4*square_number +: 4] == {mover_color_reg, PIECE_KING});
        end
    endgenerate

    wire king_attacked_after = |(opponent_attacks & own_king_after);

    assign out_legal = pseudo_legal_reg && !king_attacked_after;

endmodule
