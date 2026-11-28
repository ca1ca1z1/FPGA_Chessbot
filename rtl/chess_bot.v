// chess_bot.v
// The computer player (v1.2.0 part 1: baseline, one move deep).
//
// ---------------- Interface (keep it the same in part 2) ----------------
// chess_game pulses `start` when it is the bot's turn. The position inputs do
// not change until the bot answers. The bot copies the position, thinks, and
// pulses `done` for one clock with the move in move_from / move_to /
// move_promotion (move_found = 0 if it found no legal move, which cannot happen
// in a running game because chess_game ends the game first).
// chess_game checks the move again with its own move_validator before making it.
//
// ---------------- Baseline search ----------------
// Every legal move of the side to move is tried (the same 64 x 64 scan as the
// game-end search: squares without an own piece are skipped in one clock, an
// own piece takes 64 clocks). The position after each legal move is scored with
// `evaluate`; the move with the best score for the bot is played. Equal scores
// are broken by a free-running pseudo-random bit so the games are not always
// the same. Pawns always promote to a queen.
// This only looks one move ahead (it does not see the reply), so it captures
// greedily and can walk into simple traps. Part 2 replaces this search with an
// alpha-beta search; the pipeline below (validator -> evaluate -> compare)
// can stay as the leaf of that search.
//
// Thinking time: about 48 + 64 x (number of own pieces) clocks, under 25 us at 50 MHz.

module chess_bot (
    input  wire         clock,
    input  wire         reset,

    input  wire         start,                  // 1-clock pulse: find a move for side_to_move
    input  wire [2:0]   search_depth,           // SW[2:0]; ignored by the one-move baseline

    // Position to think about (held stable by chess_game while the bot is busy).
    input  wire [255:0] all_squares_flat,
    input  wire         side_to_move,
    input  wire [3:0]   castling_rights,
    input  wire         en_passant_available,
    input  wire [2:0]   en_passant_file,
    input  wire [7:0]   halfmove_clock,

    output wire         busy,                   // 1 from start until done
    output reg          done,                   // 1-clock pulse, the move below is valid
    output reg          move_found,
    output reg  [5:0]   move_from,
    output reg  [5:0]   move_to,
    output reg  [1:0]   move_promotion,         // 0 queen, 1 rook, 2 bishop, 3 knight
    output reg  signed [15:0] move_score        // score of the chosen move for the bot (for testing)
);

    localparam [2:0] PIECE_EMPTY = 3'd0;

    localparam [1:0] STATE_IDLE  = 2'd0;
    localparam [1:0] STATE_LOAD  = 2'd1;   // let position_info see the copied position
    localparam [1:0] STATE_SCAN  = 2'd2;   // feed every (from, to) pair into the validator
    localparam [1:0] STATE_DRAIN = 2'd3;   // wait for the last moves to leave the pipeline

    reg [1:0] state;
    reg [1:0] drain_count;

    // ---------------- Position being searched ----------------
    // Copied at start. In an alpha-beta search this becomes the position of the
    // current ply, taken from a stack of positions.
    reg [255:0] node_squares;
    reg         node_side;
    reg [3:0]   node_castling;
    reg         node_en_passant_available;
    reg [2:0]   node_en_passant_file;
    reg [7:0]   node_halfmove;

    wire node_castle_kingside_safe;
    wire node_castle_queenside_safe;

    position_info node_info (
        .clock(clock),
        .all_squares_flat(node_squares),
        .side_to_move(node_side),
        .in_check(),
        .castle_kingside_safe(node_castle_kingside_safe),
        .castle_queenside_safe(node_castle_queenside_safe),
        .insufficient_material()
    );

    // ---------------- Move scan ----------------
    reg  [5:0] scan_from;
    reg  [5:0] scan_to;
    wire [3:0] scan_from_piece  = node_squares[4*scan_from +: 4];
    wire       scan_from_is_own = (scan_from_piece[2:0] != PIECE_EMPTY) && (scan_from_piece[3] == node_side);

    // Pipeline stage 0 -> 1: move_validator (legal? and the position after the move).
    wire         result_valid;
    wire [5:0]   result_from;
    wire [5:0]   result_to;
    wire         result_legal;
    wire [255:0] child_squares;

    move_validator validator (
        .clock(clock),
        .all_squares_flat(node_squares),
        .side_to_move(node_side),
        .castling_rights(node_castling),
        .castle_kingside_safe(node_castle_kingside_safe),
        .castle_queenside_safe(node_castle_queenside_safe),
        .en_passant_available(node_en_passant_available),
        .en_passant_file(node_en_passant_file),
        .halfmove_clock(node_halfmove),
        .in_valid((state == STATE_SCAN) && scan_from_is_own),
        .from_square(scan_from),
        .to_square(scan_to),
        .promotion_choice(2'd0),                 // always a queen
        .out_valid(result_valid),
        .out_from_square(result_from),
        .out_to_square(result_to),
        .out_legal(result_legal),
        .out_squares_flat(child_squares),
        .out_side_to_move(),
        .out_castling_rights(),
        .out_en_passant_available(),
        .out_en_passant_file(),
        .out_halfmove_clock()
    );

    // Pipeline stage 1 -> 2: score the position after the move.
    wire signed [15:0] child_score_white;       // > 0 good for white
    evaluate child_evaluation (
        .all_squares_flat(child_squares),
        .score(child_score_white)
    );

    reg                candidate_valid;         // a legal move with its score
    reg  signed [15:0] candidate_score;         // from the bot's point of view
    reg  [5:0]         candidate_from;
    reg  [5:0]         candidate_to;

    always @(posedge clock) begin
        candidate_valid <= result_valid && result_legal;
        candidate_score <= node_side ? -child_score_white : child_score_white;
        candidate_from  <= result_from;
        candidate_to    <= result_to;
    end

    // Pseudo-random bit for breaking ties (16-bit Galois LFSR, never all zero).
    reg [15:0] random_bits;
    always @(posedge clock) begin
        if (reset)
            random_bits <= 16'hACE1;
        else
            random_bits <= {1'b0, random_bits[15:1]} ^ (random_bits[0] ? 16'hB400 : 16'h0000);
    end

    // Pipeline stage 2: keep the best move.
    reg                best_found;
    reg  signed [15:0] best_score;
    reg  [5:0]         best_from;
    reg  [5:0]         best_to;

    wire candidate_better = candidate_valid &&
                            (!best_found || (candidate_score > best_score) ||
                             ((candidate_score == best_score) && random_bits[0]));

    assign busy = (state != STATE_IDLE);

    always @(posedge clock) begin
        if (reset) begin
            state          <= STATE_IDLE;
            drain_count    <= 2'd0;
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
            scan_from      <= 6'd0;
            scan_to        <= 6'd0;
        end else begin
            done <= 1'b0;                        // one-clock pulse

            if (candidate_better) begin
                best_found <= 1'b1;
                best_score <= candidate_score;
                best_from  <= candidate_from;
                best_to    <= candidate_to;
            end

            case (state)
                STATE_IDLE: begin
                    if (start) begin
                        node_squares              <= all_squares_flat;
                        node_side                 <= side_to_move;
                        node_castling             <= castling_rights;
                        node_en_passant_available <= en_passant_available;
                        node_en_passant_file      <= en_passant_file;
                        node_halfmove             <= halfmove_clock;
                        best_found                <= 1'b0;
                        scan_from                 <= 6'd0;
                        scan_to                   <= 6'd0;
                        state                     <= STATE_LOAD;
                    end
                end

                STATE_LOAD: begin
                    state <= STATE_SCAN;          // position_info is valid from the next clock
                end

                STATE_SCAN: begin
                    if (!scan_from_is_own || scan_to == 6'd63) begin
                        scan_to <= 6'd0;
                        if (scan_from == 6'd63) begin
                            drain_count <= 2'd0;
                            state       <= STATE_DRAIN;
                        end else begin
                            scan_from <= scan_from + 6'd1;
                        end
                    end else begin
                        scan_to <= scan_to + 6'd1;
                    end
                end

                default: begin   // STATE_DRAIN: validator (1 clock), candidate (1), best (1)
                    drain_count <= drain_count + 2'd1;
                    if (drain_count == 2'd2) begin
                        done           <= 1'b1;
                        move_found     <= best_found;
                        move_from      <= best_from;
                        move_to        <= best_to;
                        move_promotion <= 2'd0;
                        move_score     <= best_score;
                        state          <= STATE_IDLE;
                    end
                end
            endcase
        end
    end

endmodule
