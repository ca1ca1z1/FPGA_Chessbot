// chess_bot.v

// THE STEPS, one after another (this is the state machine):
//
//   IDLE     wait for chess_game to say "start", copy the board
//   LOAD     wait one clock so position_info can look at the board
//   TRY      take one pair (from square, to square) and give it to the move_validator
//            (squares with no piece of ours are skipped)
//   CHECK    the validator has answered: save its answer (legal? + the board after the move)
//   DECIDE   if the move was legal, start scoring the new board, else go to the next pair
//   SCORE    look at ONE square per clock and add its value to a running total
//            (64 clocks for the 64 squares)
//   COMPARE  is this score better than the best one so far? if yes, remember this move
//   NEXT     go to the next (from, to) pair; after the last pair go to FINISH
//   FINISH   tell chess_game the best move (done = 1 for one clock)
//
// THE SCORE: material + king safety
//   material:    pawn 100, knight 320, bishop 330, rook 500, queen 900, king 0
//   king safety: +30 when our king stands in a "castled" corner (a, b, g, h on ranks 1-2)
//   white pieces add to the score, black pieces subtract.
//   For the bot the score is turned around if the bot plays black,
//   so "bigger score" always means "better for the bot".
//   To switch king safety off, set BONUS_KING_SAFE to 0.
// Thinking time: a few thousand clocks, well under 1 ms at 50 MHz.

module chess_bot (
    input  wire         clock,
    input  wire         reset,

    input  wire         start,                  // 1-clock pulse: find a move

    // The position to think about (chess_game keeps it stable until we answer)
    input  wire [255:0] all_squares_flat,       // 64 squares x 4 bits
    input  wire         side_to_move,           // 0 = white, 1 = black
    input  wire [3:0]   castling_rights,
    input  wire         en_passant_available,
    input  wire [2:0]   en_passant_file,
    input  wire [7:0]   halfmove_clock,

    output wire         busy,                   // 1 from start until done
    output reg          done,                   // 1-clock pulse: the move below is ready
    output reg          move_found,             // 0 only if there is no legal move
    output reg  [5:0]   move_from,
    output reg  [5:0]   move_to,
    output reg  [1:0]   move_promotion,         // 0 = queen (always queen here)
    output reg  signed [15:0] move_score        // score of the chosen move (for testing)
);

    // ------------------------------------------------------------------
    // Piece codes: a piece is 4 bits = {colour, type}
    //   colour: 0 white, 1 black      type: 1 pawn ... 6 king, 0 empty
    localparam [2:0] PIECE_EMPTY  = 3'd0;
    localparam [2:0] PIECE_PAWN   = 3'd1;
    localparam [2:0] PIECE_KNIGHT = 3'd2;
    localparam [2:0] PIECE_BISHOP = 3'd3;
    localparam [2:0] PIECE_ROOK   = 3'd4;
    localparam [2:0] PIECE_QUEEN  = 3'd5;
    localparam [2:0] PIECE_KING   = 3'd6;

    //drawn from WHITE's side: rank 8 on top, rank 1 at the bottom.
    //1 means "the rule applies on this square". Black reads them upside down.

    //king safety: the corners where the king is safe after castling
    localparam [63:0] MASK_KING_SAFE = {
        8'b00000000,   // rank 8
        8'b00000000,   // rank 7
        8'b00000000,   // rank 6
        8'b00000000,   // rank 5
        8'b00000000,   // rank 4
        8'b00000000,   // rank 3
        8'b11000011,   // rank 2   (a2 b2 g2 h2)
        8'b11000011    // rank 1   (a1 b1 g1 h1)
    };

    //bonus size (set to 0 to switch the rule off)
    localparam signed [15:0] BONUS_KING_SAFE  = 16'sd30;

    //------------------------------------------------------------------
    //the states
    //------------------------------------------------------------------
    localparam [3:0] STATE_IDLE    = 4'd0;
    localparam [3:0] STATE_LOAD    = 4'd1;
    localparam [3:0] STATE_TRY     = 4'd2;
    localparam [3:0] STATE_CHECK   = 4'd3;
    localparam [3:0] STATE_DECIDE  = 4'd4;
    localparam [3:0] STATE_SCORE   = 4'd5;
    localparam [3:0] STATE_COMPARE = 4'd6;
    localparam [3:0] STATE_NEXT    = 4'd7;
    localparam [3:0] STATE_FINISH  = 4'd8;

    reg [3:0] state;

    assign busy = (state != STATE_IDLE);

    //------------------------------------------------------------------
    //copy of the position
    //------------------------------------------------------------------
    reg [255:0] board;
    reg         board_side;
    reg [3:0]   board_castling;
    reg         board_en_passant_available;
    reg [2:0]   board_en_passant_file;
    reg [7:0]   board_halfmove;

    wire castle_kingside_safe;
    wire castle_queenside_safe;

    position_info info (
        .clock(clock),
        .all_squares_flat(board),
        .side_to_move(board_side),
        .in_check(),
        .castle_kingside_safe(castle_kingside_safe),
        .castle_queenside_safe(castle_queenside_safe),
        .insufficient_material()
    );

    // ------------------------------------------------------------------
    // The pair (from, to) we are trying now
    // ------------------------------------------------------------------
    reg  [5:0] from_square;
    reg  [5:0] to_square;

    wire [3:0] from_piece  = board[4*from_square +: 4];
    wire       from_is_own = (from_piece[2:0] != PIECE_EMPTY) && (from_piece[3] == board_side); //

    // ------------------------------------------------------------------
    // The move_validator: give it a move, one clock later it says
    //   result_legal   = is the move legal?
    //   result_board   = what the board looks like after the move
    // ------------------------------------------------------------------
    wire         result_legal;
    wire [255:0] result_board;

    move_validator validator (
        .clock(clock),
        .all_squares_flat(board),
        .side_to_move(board_side),
        .castling_rights(board_castling),
        .castle_kingside_safe(castle_kingside_safe),
        .castle_queenside_safe(castle_queenside_safe),
        .en_passant_available(board_en_passant_available),
        .en_passant_file(board_en_passant_file),
        .halfmove_clock(board_halfmove),
        .in_valid((state == STATE_TRY) && from_is_own),   // only try our own pieces
        .from_square(from_square),
        .to_square(to_square),
        .promotion_choice(2'd0),                          // pawns always become a queen
        .out_valid(),
        .out_from_square(),
        .out_to_square(),
        .out_legal(result_legal),
        .out_squares_flat(result_board),
        .out_side_to_move(),
        .out_castling_rights(),
        .out_en_passant_available(),
        .out_en_passant_file(),
        .out_halfmove_clock()
    );

    // ------------------------------------------------------------------
    // Saved answer of the validator
    // ------------------------------------------------------------------
    reg [255:0] new_board;      // the board after the move we are scoring
    reg         was_legal;      // was the move legal?

    //------------------------------------------------------------------
    // Scoring: one square per clock
    //------------------------------------------------------------------
    reg [5:0]         score_square;   // which square we are looking at (0 ... 63)
    reg signed [15:0] score_sum;      // running total: white positive, black negative

    wire [3:0] score_piece = new_board[4*score_square +: 4];

    // For black the masks are read upside down (square XOR 56 flips the rank)
    wire [5:0] spot = score_piece[3] ? (score_square ^ 6'd56) : score_square;

    // value of the piece on that square (always positive; the sign comes later)
    reg signed [15:0] piece_value;
    always @(*) begin
        // 1. material
        case (score_piece[2:0])
            PIECE_PAWN:   piece_value = 16'sd100;
            PIECE_KNIGHT: piece_value = 16'sd320;
            PIECE_BISHOP: piece_value = 16'sd330;
            PIECE_ROOK:   piece_value = 16'sd500;
            PIECE_QUEEN:  piece_value = 16'sd900;
            default:      piece_value = 16'sd0;      // empty square or king
        endcase

        // 2. king safety: a king in a castled corner gets a bonus
        if (score_piece[2:0] == PIECE_KING) begin
            if (MASK_KING_SAFE[spot])
                piece_value = piece_value + BONUS_KING_SAFE;
        end
    end

    // score from the bot's point of view (bigger = better for the bot)
    wire signed [15:0] my_score = board_side ? -score_sum : score_sum;

    // ------------------------------------------------------------------
    // The best move so far
    // ------------------------------------------------------------------
    reg                best_found;
    reg  signed [15:0] best_score;
    reg  [5:0]         best_from;
    reg  [5:0]         best_to;

    // ------------------------------------------------------------------
    // The state machine
    // ------------------------------------------------------------------
    always @(posedge clock) begin
        if (reset) begin
            state          <= STATE_IDLE;
            done           <= 1'b0;
            move_found     <= 1'b0;
            move_from      <= 6'd0;
            move_to        <= 6'd0;
            move_promotion <= 2'd0;
            move_score     <= 16'sd0;
            best_found     <= 1'b0;
            best_score     <= 16'sd0;
            best_from      <= 6'd0;
            best_to        <= 6'd0;
            from_square    <= 6'd0;
            to_square      <= 6'd0;
            was_legal      <= 1'b0;
            score_square   <= 6'd0;
            score_sum      <= 16'sd0;
        end else begin
            done <= 1'b0;                       // "done" is only 1 for one clock

            case (state)

                // wait for start, copy the position, begin at pair (0, 0)
                STATE_IDLE: begin
                    if (start) begin
                        board                      <= all_squares_flat;
                        board_side                 <= side_to_move;
                        board_castling             <= castling_rights;
                        board_en_passant_available <= en_passant_available;
                        board_en_passant_file      <= en_passant_file;
                        board_halfmove             <= halfmove_clock;
                        best_found                 <= 1'b0;
                        from_square                <= 6'd0;
                        to_square                  <= 6'd0;
                        state                      <= STATE_LOAD;
                    end
                end

                // position_info needs one clock to look at the new board
                STATE_LOAD: begin
                    state <= STATE_TRY;
                end

                // our own piece on 'from'? then the validator gets the pair this clock
                STATE_TRY: begin
                    if (from_is_own) state <= STATE_CHECK;
                    else             state <= STATE_NEXT;
                end

                // the validator's answer is ready now: save it
                STATE_CHECK: begin
                    new_board <= result_board;
                    was_legal <= result_legal;
                    state     <= STATE_DECIDE;
                end

                // legal move: score the new board. illegal move: forget it.
                STATE_DECIDE: begin
                    if (was_legal) begin
                        score_square <= 6'd0;
                        score_sum    <= 16'sd0;
                        state        <= STATE_SCORE;
                    end else begin
                        state <= STATE_NEXT;
                    end
                end

                // one square per clock: white adds, black subtracts
                STATE_SCORE: begin
                    if (score_piece[3]) score_sum <= score_sum - piece_value;   // black piece
                    else                score_sum <= score_sum + piece_value;   // white piece

                    if (score_square == 6'd63) state <= STATE_COMPARE;
                    else                       score_square <= score_square + 6'd1;
                end

                // is this move better than the best one so far? (first best wins a tie)
                STATE_COMPARE: begin
                    if (!best_found || my_score > best_score) begin
                        best_found <= 1'b1;
                        best_score <= my_score;
                        best_from  <= from_square;
                        best_to    <= to_square;
                    end
                    state <= STATE_NEXT;
                end

                // go to the next pair: to = 0..63, then the next 'from'
                STATE_NEXT: begin
                    if (!from_is_own || to_square == 6'd63) begin
                        to_square <= 6'd0;
                        if (from_square == 6'd63) begin
                            state <= STATE_FINISH;          // all pairs done
                        end else begin
                            from_square <= from_square + 6'd1;
                            state       <= STATE_TRY;
                        end
                    end else begin
                        to_square <= to_square + 6'd1;
                        state     <= STATE_TRY;
                    end
                end

                // give the best move to chess_game
                STATE_FINISH: begin
                    done           <= 1'b1;
                    move_found     <= best_found;
                    move_from      <= best_from;
                    move_to        <= best_to;
                    move_promotion <= 2'd0;
                    move_score     <= best_score;
                    state          <= STATE_IDLE;
                end

                default: state <= STATE_IDLE;
            endcase
        end
    end

endmodule
