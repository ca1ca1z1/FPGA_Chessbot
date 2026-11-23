// attack_map.v
// Pure combinational: which squares are attacked by the pieces of one colour?
//
// Output bit N = 1 means a piece of colour `by_color` attacks square N, i.e.
// it could capture something standing there. Used for:
//   - "is my king in check?"                 (own king square attacked by the enemy)
//   - "may I castle?"                         (king and the squares it crosses not attacked)
//   - "does this move leave my king in check?" (attack map of the board after the move)

module attack_map (
    input  wire [255:0] all_squares_flat,   // whole board, square N at bits [4*N+3 : 4*N]
    input  wire         by_color,           // 0 = attacks by white, 1 = attacks by black
    output wire [63:0]  attacked
);

    localparam [2:0] PIECE_EMPTY  = 3'd0;
    localparam [2:0] PIECE_PAWN   = 3'd1;
    localparam [2:0] PIECE_KNIGHT = 3'd2;
    localparam [2:0] PIECE_BISHOP = 3'd3;
    localparam [2:0] PIECE_ROOK   = 3'd4;
    localparam [2:0] PIECE_QUEEN  = 3'd5;
    localparam [2:0] PIECE_KING   = 3'd6;

    // ---- One bit per square for each kind of attacker ----
    wire [63:0] occupied;
    wire [63:0] attacker_pawn;
    wire [63:0] attacker_knight;
    wire [63:0] attacker_king;
    wire [63:0] attacker_diagonal;    // bishop or queen
    wire [63:0] attacker_straight;    // rook or queen

    genvar square_number;
    generate
        for (square_number = 0; square_number < 64; square_number = square_number + 1) begin : classify_square
            wire [2:0] piece_type  = all_squares_flat[4*square_number +: 3];
            wire       piece_color = all_squares_flat[4*square_number + 3];
            wire       is_attacker = (piece_type != PIECE_EMPTY) && (piece_color == by_color);

            assign occupied[square_number]          = (piece_type != PIECE_EMPTY);
            assign attacker_pawn[square_number]     = is_attacker && (piece_type == PIECE_PAWN);
            assign attacker_knight[square_number]   = is_attacker && (piece_type == PIECE_KNIGHT);
            assign attacker_king[square_number]     = is_attacker && (piece_type == PIECE_KING);
            assign attacker_diagonal[square_number] = is_attacker && ((piece_type == PIECE_BISHOP) || (piece_type == PIECE_QUEEN));
            assign attacker_straight[square_number] = is_attacker && ((piece_type == PIECE_ROOK)   || (piece_type == PIECE_QUEEN));
        end
    endgenerate

    // Direction d: 0 up, 1 down, 2 right, 3 left, 4 up-right, 5 up-left, 6 down-right, 7 down-left.
    // reached[64*d + T] = a matching slider sits along direction d from T with nothing in between.
    wire [511:0] reached;

    genvar direction, target;
    generate
        for (direction = 0; direction < 8; direction = direction + 1) begin : slide_direction
            localparam integer ROW_STEP = (direction == 0 || direction == 4 || direction == 5) ?  1 :
                                          (direction == 1 || direction == 6 || direction == 7) ? -1 : 0;
            localparam integer COL_STEP = (direction == 2 || direction == 4 || direction == 6) ?  1 :
                                          (direction == 3 || direction == 5 || direction == 7) ? -1 : 0;
            localparam IS_DIAGONAL = (ROW_STEP != 0) && (COL_STEP != 0);

            wire [63:0] slider = IS_DIAGONAL ? attacker_diagonal : attacker_straight;

            for (target = 0; target < 64; target = target + 1) begin : slide_square
                localparam integer NEXT_ROW = target / 8 + ROW_STEP;
                localparam integer NEXT_COL = target % 8 + COL_STEP;
                localparam integer NEXT     = NEXT_ROW * 8 + NEXT_COL;
                if (NEXT_ROW >= 0 && NEXT_ROW < 8 && NEXT_COL >= 0 && NEXT_COL < 8) begin : on_board
                    assign reached[64*direction + target] =
                        slider[NEXT] | (~occupied[NEXT] & reached[64*direction + NEXT]);
                end else begin : off_board
                    assign reached[64*direction + target] = 1'b0;
                end
            end
        end
    endgenerate

    function piece_at_offset;
        input [63:0]   pieces;
        input integer  row, col, row_step, col_step;
        integer next_row, next_col;
        begin
            next_row = row + row_step;
            next_col = col + col_step;
            if (next_row >= 0 && next_row < 8 && next_col >= 0 && next_col < 8)
                piece_at_offset = pieces[next_row * 8 + next_col];
            else
                piece_at_offset = 1'b0;
        end
    endfunction

    generate
        for (target = 0; target < 64; target = target + 1) begin : combine_square
            localparam integer ROW = target / 8;
            localparam integer COL = target % 8;

            // A white pawn attacks one row up, a black pawn one row down, so the
            // attacking pawn stands one row below (white) or above (black) the target.
            wire by_white_pawn = piece_at_offset(attacker_pawn, ROW, COL, -1, -1) |
                                 piece_at_offset(attacker_pawn, ROW, COL, -1,  1);
            wire by_black_pawn = piece_at_offset(attacker_pawn, ROW, COL,  1, -1) |
                                 piece_at_offset(attacker_pawn, ROW, COL,  1,  1);
            wire by_pawn = by_color ? by_black_pawn : by_white_pawn;

            wire by_knight = piece_at_offset(attacker_knight, ROW, COL,  1,  2) |
                             piece_at_offset(attacker_knight, ROW, COL,  1, -2) |
                             piece_at_offset(attacker_knight, ROW, COL, -1,  2) |
                             piece_at_offset(attacker_knight, ROW, COL, -1, -2) |
                             piece_at_offset(attacker_knight, ROW, COL,  2,  1) |
                             piece_at_offset(attacker_knight, ROW, COL,  2, -1) |
                             piece_at_offset(attacker_knight, ROW, COL, -2,  1) |
                             piece_at_offset(attacker_knight, ROW, COL, -2, -1);

            wire by_king = piece_at_offset(attacker_king, ROW, COL,  1,  0) |
                           piece_at_offset(attacker_king, ROW, COL, -1,  0) |
                           piece_at_offset(attacker_king, ROW, COL,  0,  1) |
                           piece_at_offset(attacker_king, ROW, COL,  0, -1) |
                           piece_at_offset(attacker_king, ROW, COL,  1,  1) |
                           piece_at_offset(attacker_king, ROW, COL,  1, -1) |
                           piece_at_offset(attacker_king, ROW, COL, -1,  1) |
                           piece_at_offset(attacker_king, ROW, COL, -1, -1);

            wire by_slider = reached[target]       | reached[64   + target] |
                             reached[128 + target] | reached[192 + target] |
                             reached[256 + target] | reached[320 + target] |
                             reached[384 + target] | reached[448 + target];

            assign attacked[target] = by_pawn | by_knight | by_king | by_slider;
        end
    endgenerate

endmodule
