// evaluate.v
// Pure combinational: a score for a position, in centipawns (100 = one pawn).
//
// score > 0 means white is better, score < 0 means black is better.
// To get the score from the point of view of the side to move, negate it when
// black is to move (the bot does this).
//
// score = sum over all pieces of (material + piece-square bonus)
//   material: pawn 100, knight 320, bishop 330, rook 500, queen 900, king 0
//             (both kings are always on the board, so they cancel out)
//   piece-square bonus: a small table per piece type, -50 ... +50, that
//             rewards good squares (centre knights, advanced pawns, a castled king ...).
//             These are the well-known "simplified evaluation function" tables.
//
// Each square is a small lookup (the square number is fixed for each copy of the
// logic, so only the piece code is a variable), then the 64 values are added in a
// balanced tree of 6 adder levels to keep the delay short.

module evaluate (
    input  wire [255:0]       all_squares_flat,   // square N at bits [4*N+3 : 4*N]
    output wire signed [15:0] score
);

    localparam integer VALUE_PAWN   = 100;
    localparam integer VALUE_KNIGHT = 320;
    localparam integer VALUE_BISHOP = 330;
    localparam integer VALUE_ROOK   = 500;
    localparam integer VALUE_QUEEN  = 900;
    localparam integer VALUE_KING   = 0;

    // Eight signed 8-bit table entries packed into one row.
    function [63:0] row;
        input integer a, b, c, d, e, f, g, h;
        begin
            row = {a[7:0], b[7:0], c[7:0], d[7:0], e[7:0], f[7:0], g[7:0], h[7:0]};
        end
    endfunction

    // Entry k of a table (k = 0 is the top-left corner a8 as printed, 63 is h1).
    function integer table_entry;
        input [511:0] table_bits;
        input integer k;
        reg   [7:0]   entry;
        begin
            entry = table_bits[8*(63-k) +: 8];
            table_entry = entry[7] ? entry - 256 : entry;
        end
    endfunction

    // Tables as seen by white: the first row is rank 8, the last row is rank 1,
    // columns a ... h from left to right. Black uses the same table upside down.
    localparam [511:0] TABLE_PAWN = {
        row(  0,  0,  0,  0,  0,  0,  0,  0),
        row( 50, 50, 50, 50, 50, 50, 50, 50),
        row( 10, 10, 20, 30, 30, 20, 10, 10),
        row(  5,  5, 10, 25, 25, 10,  5,  5),
        row(  0,  0,  0, 20, 20,  0,  0,  0),
        row(  5, -5,-10,  0,  0,-10, -5,  5),
        row(  5, 10, 10,-20,-20, 10, 10,  5),
        row(  0,  0,  0,  0,  0,  0,  0,  0)
    };
    localparam [511:0] TABLE_KNIGHT = {
        row(-50,-40,-30,-30,-30,-30,-40,-50),
        row(-40,-20,  0,  0,  0,  0,-20,-40),
        row(-30,  0, 10, 15, 15, 10,  0,-30),
        row(-30,  5, 15, 20, 20, 15,  5,-30),
        row(-30,  0, 15, 20, 20, 15,  0,-30),
        row(-30,  5, 10, 15, 15, 10,  5,-30),
        row(-40,-20,  0,  5,  5,  0,-20,-40),
        row(-50,-40,-30,-30,-30,-30,-40,-50)
    };
    localparam [511:0] TABLE_BISHOP = {
        row(-20,-10,-10,-10,-10,-10,-10,-20),
        row(-10,  0,  0,  0,  0,  0,  0,-10),
        row(-10,  0,  5, 10, 10,  5,  0,-10),
        row(-10,  5,  5, 10, 10,  5,  5,-10),
        row(-10,  0, 10, 10, 10, 10,  0,-10),
        row(-10, 10, 10, 10, 10, 10, 10,-10),
        row(-10,  5,  0,  0,  0,  0,  5,-10),
        row(-20,-10,-10,-10,-10,-10,-10,-20)
    };
    localparam [511:0] TABLE_ROOK = {
        row(  0,  0,  0,  0,  0,  0,  0,  0),
        row(  5, 10, 10, 10, 10, 10, 10,  5),
        row( -5,  0,  0,  0,  0,  0,  0, -5),
        row( -5,  0,  0,  0,  0,  0,  0, -5),
        row( -5,  0,  0,  0,  0,  0,  0, -5),
        row( -5,  0,  0,  0,  0,  0,  0, -5),
        row( -5,  0,  0,  0,  0,  0,  0, -5),
        row(  0,  0,  0,  5,  5,  0,  0,  0)
    };
    localparam [511:0] TABLE_QUEEN = {
        row(-20,-10,-10, -5, -5,-10,-10,-20),
        row(-10,  0,  0,  0,  0,  0,  0,-10),
        row(-10,  0,  5,  5,  5,  5,  0,-10),
        row( -5,  0,  5,  5,  5,  5,  0, -5),
        row(  0,  0,  5,  5,  5,  5,  0, -5),
        row(-10,  5,  5,  5,  5,  5,  0,-10),
        row(-10,  0,  5,  0,  0,  0,  0,-10),
        row(-20,-10,-10, -5, -5,-10,-10,-20)
    };
    localparam [511:0] TABLE_KING = {
        row(-30,-40,-40,-50,-50,-40,-40,-30),
        row(-30,-40,-40,-50,-50,-40,-40,-30),
        row(-30,-40,-40,-50,-50,-40,-40,-30),
        row(-30,-40,-40,-50,-50,-40,-40,-30),
        row(-20,-30,-30,-40,-40,-30,-30,-20),
        row(-10,-20,-20,-20,-20,-20,-20,-10),
        row( 20, 20,  0,  0,  0,  0, 20, 20),
        row( 20, 30, 10,  0,  0, 10, 30, 20)
    };

    // ---- Value of each square ----
    wire [16*64-1:0] square_values;

    genvar square_number;
    generate
        for (square_number = 0; square_number < 64; square_number = square_number + 1) begin : square_value
            localparam integer ROW = square_number / 8;
            localparam integer COL = square_number % 8;
            // White reads the table from rank 1 at the bottom; black is mirrored top to bottom.
            localparam integer WHITE_INDEX = (7 - ROW) * 8 + COL;
            localparam integer BLACK_INDEX = ROW * 8 + COL;

            localparam integer WHITE_PAWN   = VALUE_PAWN   + table_entry(TABLE_PAWN,   WHITE_INDEX);
            localparam integer WHITE_KNIGHT = VALUE_KNIGHT + table_entry(TABLE_KNIGHT, WHITE_INDEX);
            localparam integer WHITE_BISHOP = VALUE_BISHOP + table_entry(TABLE_BISHOP, WHITE_INDEX);
            localparam integer WHITE_ROOK   = VALUE_ROOK   + table_entry(TABLE_ROOK,   WHITE_INDEX);
            localparam integer WHITE_QUEEN  = VALUE_QUEEN  + table_entry(TABLE_QUEEN,  WHITE_INDEX);
            localparam integer WHITE_KING   = VALUE_KING   + table_entry(TABLE_KING,   WHITE_INDEX);
            localparam integer BLACK_PAWN   = VALUE_PAWN   + table_entry(TABLE_PAWN,   BLACK_INDEX);
            localparam integer BLACK_KNIGHT = VALUE_KNIGHT + table_entry(TABLE_KNIGHT, BLACK_INDEX);
            localparam integer BLACK_BISHOP = VALUE_BISHOP + table_entry(TABLE_BISHOP, BLACK_INDEX);
            localparam integer BLACK_ROOK   = VALUE_ROOK   + table_entry(TABLE_ROOK,   BLACK_INDEX);
            localparam integer BLACK_QUEEN  = VALUE_QUEEN  + table_entry(TABLE_QUEEN,  BLACK_INDEX);
            localparam integer BLACK_KING   = VALUE_KING   + table_entry(TABLE_KING,   BLACK_INDEX);

            wire [3:0] piece = all_squares_flat[4*square_number +: 4];
            reg  signed [15:0] value;
            always @(*) begin
                case (piece)
                    4'h1:    value =  WHITE_PAWN;
                    4'h2:    value =  WHITE_KNIGHT;
                    4'h3:    value =  WHITE_BISHOP;
                    4'h4:    value =  WHITE_ROOK;
                    4'h5:    value =  WHITE_QUEEN;
                    4'h6:    value =  WHITE_KING;
                    4'h9:    value = -BLACK_PAWN;
                    4'hA:    value = -BLACK_KNIGHT;
                    4'hB:    value = -BLACK_BISHOP;
                    4'hC:    value = -BLACK_ROOK;
                    4'hD:    value = -BLACK_QUEEN;
                    4'hE:    value = -BLACK_KING;
                    default: value = 16'sd0;           // empty square
                endcase
            end
            assign square_values[16*square_number +: 16] = value;
        end
    endgenerate

    // ---- Balanced adder tree: 64 -> 32 -> 16 -> 8 -> 4 -> 2 -> 1 ----
    wire [16*32-1:0] sum32;
    wire [16*16-1:0] sum16;
    wire [16*8-1:0]  sum8;
    wire [16*4-1:0]  sum4;
    wire [16*2-1:0]  sum2;

    genvar k;
    generate
        for (k = 0; k < 32; k = k + 1) begin : add_level_1
            assign sum32[16*k +: 16] = square_values[16*(2*k) +: 16] + square_values[16*(2*k+1) +: 16];
        end
        for (k = 0; k < 16; k = k + 1) begin : add_level_2
            assign sum16[16*k +: 16] = sum32[16*(2*k) +: 16] + sum32[16*(2*k+1) +: 16];
        end
        for (k = 0; k < 8; k = k + 1) begin : add_level_3
            assign sum8[16*k +: 16] = sum16[16*(2*k) +: 16] + sum16[16*(2*k+1) +: 16];
        end
        for (k = 0; k < 4; k = k + 1) begin : add_level_4
            assign sum4[16*k +: 16] = sum8[16*(2*k) +: 16] + sum8[16*(2*k+1) +: 16];
        end
        for (k = 0; k < 2; k = k + 1) begin : add_level_5
            assign sum2[16*k +: 16] = sum4[16*(2*k) +: 16] + sum4[16*(2*k+1) +: 16];
        end
    endgenerate

    // Two's complement addition is the same for signed and unsigned numbers,
    // so the 16-bit sums above are correct signed values (no overflow: |score| < 16000).
    assign score = sum2[15:0] + sum2[31:16];

endmodule
