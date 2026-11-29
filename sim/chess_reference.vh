// chess_reference.vh
// Behavioural reference model of the chess rules, shared by the testbenches
// (`include it inside a testbench module). It is written independently of the RTL,
// in the most direct way: loops over squares and rays, no bit tricks.
//
// State:  rb[0:63] board, r_side, r_castle, r_ep, r_ep_file, r_half,
//         r_att[] / r_in_check (filled by ref_analyse)
// Tasks and functions:
//   ref_analyse                    recompute attacked squares and check
//   ref_pseudo(from, to)           piece rules only
//   ref_legal(from, to)            full legality (king safe after the move)
//   ref_make(from, to, promo_type) play a move (promo_type 5 queen, 4 rook, 3 bishop, 2 knight)
//   ref_generate                   all legal moves -> list_from / list_to / list_capture / list_check, list_count
//   ref_targets(from)              64-bit mask of legal destinations
//   ref_result                     expected game_over / game_result / winner
//   ref_save / ref_restore         keep a copy of the position (one level)

    localparam [2:0] RESULT_NONE = 0, RESULT_CHECKMATE = 1, RESULT_STALEMATE = 2,
                     RESULT_FIFTY_MOVES = 3, RESULT_INSUFFICIENT = 4;

    // ==================================================================
    // Reference model
    // ==================================================================
    reg  [3:0] rb [0:63];        // reference board
    reg        r_side;
    reg  [3:0] r_castle;
    reg        r_ep;
    reg  [2:0] r_ep_file;
    integer    r_half;
    reg        r_att [0:63];     // squares attacked by the opponent of r_side
    reg        r_in_check;
    reg  [3:0] tmpb [0:63];      // scratch board

    integer knight_dr [0:7], knight_dc [0:7], dir_dr [0:7], dir_dc [0:7];
    initial begin
        knight_dr[0]= 1; knight_dc[0]= 2;  knight_dr[1]= 1; knight_dc[1]=-2;
        knight_dr[2]=-1; knight_dc[2]= 2;  knight_dr[3]=-1; knight_dc[3]=-2;
        knight_dr[4]= 2; knight_dc[4]= 1;  knight_dr[5]= 2; knight_dc[5]=-1;
        knight_dr[6]=-2; knight_dc[6]= 1;  knight_dr[7]=-2; knight_dc[7]=-1;
        dir_dr[0]= 1; dir_dc[0]= 0;  dir_dr[1]=-1; dir_dc[1]= 0;    // straight
        dir_dr[2]= 0; dir_dc[2]= 1;  dir_dr[3]= 0; dir_dc[3]=-1;
        dir_dr[4]= 1; dir_dc[4]= 1;  dir_dr[5]= 1; dir_dc[5]=-1;    // diagonal
        dir_dr[6]=-1; dir_dc[6]= 1;  dir_dr[7]=-1; dir_dc[7]=-1;
    end

    function on_board;
        input integer row, col;
        begin on_board = (row >= 0 && row < 8 && col >= 0 && col < 8); end
    endfunction

    // Is square sq attacked by colour `by` on the scratch board tmpb?
    function attacked_tmp;
        input integer sq;
        input         by;
        integer r, c, d, rr, cc;
        reg [3:0] p;
        reg found, stop;
        begin
            found = 0;
            r = sq / 8; c = sq % 8;
            // pawns: a white pawn attacks upwards, so it stands one row below
            rr = by ? r + 1 : r - 1;
            for (d = -1; d <= 1; d = d + 2)
                if (on_board(rr, c + d) && tmpb[rr*8 + c + d] == {by, 3'd1}) found = 1;
            for (d = 0; d < 8; d = d + 1) begin
                rr = r + knight_dr[d]; cc = c + knight_dc[d];
                if (on_board(rr, cc) && tmpb[rr*8 + cc] == {by, 3'd2}) found = 1;
                rr = r + dir_dr[d]; cc = c + dir_dc[d];
                if (on_board(rr, cc) && tmpb[rr*8 + cc] == {by, 3'd6}) found = 1;
            end
            // sliders: walk each ray until the first piece
            for (d = 0; d < 8; d = d + 1) begin
                rr = r + dir_dr[d]; cc = c + dir_dc[d]; stop = 0;
                while (!stop && on_board(rr, cc)) begin
                    p = tmpb[rr*8 + cc];
                    if (p[2:0] != 0) begin
                        stop = 1;
                        if (p[3] == by && (p[2:0] == 5 || (d < 4 ? p[2:0] == 4 : p[2:0] == 3))) found = 1;
                    end
                    rr = rr + dir_dr[d]; cc = cc + dir_dc[d];
                end
            end
            attacked_tmp = found;
        end
    endfunction

    // Recalculate r_att and r_in_check for the reference position.
    task ref_analyse;
        integer sq;
        begin
            for (sq = 0; sq < 64; sq = sq + 1) tmpb[sq] = rb[sq];
            r_in_check = 0;
            for (sq = 0; sq < 64; sq = sq + 1) begin
                r_att[sq] = attacked_tmp(sq, ~r_side);
                if (rb[sq] == {r_side, 3'd6} && r_att[sq]) r_in_check = 1;
            end
        end
    endtask

    // Piece rules only (needs ref_analyse for castling).
    function ref_pseudo;
        input integer from, to;
        integer fr, fc, tr, tc, dr, dc, forward, home, r, c, sr, sc;
        reg [3:0] mover, target;
        reg ok, empty_between;
        begin
            mover = rb[from]; target = rb[to];
            fr = from / 8; fc = from % 8; tr = to / 8; tc = to % 8;
            dr = tr - fr;  dc = tc - fc;
            ok = 0;
            if (mover[2:0] != 0 && mover[3] == r_side && from != to &&
                !(target[2:0] != 0 && target[3] == mover[3])) begin
                // squares strictly between from and to on a line
                sr = (dr > 0) ? 1 : (dr < 0) ? -1 : 0;
                sc = (dc > 0) ? 1 : (dc < 0) ? -1 : 0;
                empty_between = 1;
                if (dr == 0 || dc == 0 || dr == dc || dr == -dc) begin
                    r = fr + sr; c = fc + sc;
                    while (r != tr || c != tc) begin
                        if (rb[r*8 + c] != 0) empty_between = 0;
                        r = r + sr; c = c + sc;
                    end
                end
                case (mover[2:0])
                    3'd1: begin   // pawn
                        forward = mover[3] ? -1 : 1;
                        if (dc == 0 && dr == forward && target[2:0] == 0) ok = 1;
                        if (dc == 0 && dr == 2*forward && fr == (mover[3] ? 6 : 1) && target[2:0] == 0 && empty_between) ok = 1;
                        if ((dc == 1 || dc == -1) && dr == forward && target[2:0] != 0) ok = 1;
                        if ((dc == 1 || dc == -1) && dr == forward && target[2:0] == 0 && r_ep &&
                            tc == r_ep_file && tr == (mover[3] ? 2 : 5)) ok = 1;
                    end
                    3'd2: ok = (dr*dr + dc*dc == 5);
                    3'd3: ok = (dr == dc || dr == -dc) && empty_between;
                    3'd4: ok = (dr == 0 || dc == 0) && empty_between;
                    3'd5: ok = (dr == dc || dr == -dc || dr == 0 || dc == 0) && empty_between;
                    3'd6: begin
                        if (dr*dr <= 1 && dc*dc <= 1) ok = 1;
                        home = mover[3] ? 56 : 0;
                        if (from == home + 4 && dr == 0 && dc == 2 && r_castle[mover[3] ? 2 : 0] &&
                            rb[home+5] == 0 && rb[home+6] == 0 && rb[home+7] == {mover[3], 3'd4} &&
                            !r_in_check && !r_att[home+5] && !r_att[home+6]) ok = 1;
                        if (from == home + 4 && dr == 0 && dc == -2 && r_castle[mover[3] ? 3 : 1] &&
                            rb[home+3] == 0 && rb[home+2] == 0 && rb[home+1] == 0 && rb[home] == {mover[3], 3'd4} &&
                            !r_in_check && !r_att[home+3] && !r_att[home+2]) ok = 1;
                    end
                    default: ok = 0;
                endcase
            end
            ref_pseudo = ok;
        end
    endfunction

    // Full legality: piece rules, then the own king must be safe after the move.
    function ref_legal;
        input integer from, to;
        integer sq, king, fr, tr, fc, tc, home;
        reg [3:0] mover;
        begin
            if (!ref_pseudo(from, to)) ref_legal = 0;
            else begin
                for (sq = 0; sq < 64; sq = sq + 1) tmpb[sq] = rb[sq];
                mover = rb[from];
                fr = from / 8; fc = from % 8; tr = to / 8; tc = to % 8;
                tmpb[to] = mover; tmpb[from] = 0;
                if (mover[2:0] == 1 && fc != tc && rb[to] == 0) tmpb[fr*8 + tc] = 0;   // en passant
                if (mover[2:0] == 6 && (tc - fc == 2 || fc - tc == 2)) begin        // castling rook
                    home = fr * 8;
                    if (tc == 6) begin tmpb[home+7] = 0; tmpb[home+5] = {mover[3], 3'd4}; end
                    else         begin tmpb[home]   = 0; tmpb[home+3] = {mover[3], 3'd4}; end
                end
                king = -1;
                for (sq = 0; sq < 64; sq = sq + 1) if (tmpb[sq] == {r_side, 3'd6}) king = sq;
                ref_legal = (king < 0) ? 1 : !attacked_tmp(king, ~r_side);
            end
        end
    endfunction

    function [3:0] rights_lost;
        input integer sq;
        begin
            case (sq)
                4: rights_lost = 4'b0011;  7: rights_lost = 4'b0001;  0: rights_lost = 4'b0010;
                60: rights_lost = 4'b1100; 63: rights_lost = 4'b0100; 56: rights_lost = 4'b1000;
                default: rights_lost = 4'b0000;
            endcase
        end
    endfunction

    // On the board after a move (tmpb, filled by ref_legal): is the opponent's king attacked?
    function gives_check;
        input integer to;
        integer sq, king;
        begin
            king = -1;
            for (sq = 0; sq < 64; sq = sq + 1) if (tmpb[sq] == {~r_side, 3'd6}) king = sq;
            gives_check = (king >= 0) && attacked_tmp(king, r_side);
        end
    endfunction

    // Play a move on the reference model. promo_type: 5 queen, 4 rook, 3 bishop, 2 knight.
    task ref_make;
        input integer from, to, promo_type;
        integer fr, fc, tr, tc;
        reg [3:0] mover, target;
        begin
            mover = rb[from]; target = rb[to];
            fr = from / 8; fc = from % 8; tr = to / 8; tc = to % 8;
            rb[to] = mover; rb[from] = 0;
            if (mover[2:0] == 1 && fc != tc && target == 0) rb[fr*8 + tc] = 0;
            if (mover[2:0] == 1 && (tr == 7 || tr == 0)) rb[to] = {mover[3], promo_type[2:0]};
            if (mover[2:0] == 6 && tc - fc == 2)  begin rb[fr*8+7] = 0; rb[fr*8+5] = {mover[3], 3'd4}; end
            if (mover[2:0] == 6 && fc - tc == 2)  begin rb[fr*8]   = 0; rb[fr*8+3] = {mover[3], 3'd4}; end
            r_castle  = r_castle & ~rights_lost(from) & ~rights_lost(to);
            r_ep      = (mover[2:0] == 1) && (tr - fr == 2 || fr - tr == 2);
            r_ep_file = fc;
            r_half    = (mover[2:0] == 1 || target != 0) ? 0 : (r_half == 255 ? 255 : r_half + 1);
            r_side    = ~r_side;
            ref_analyse;
        end
    endtask

    // All legal moves of the side to move.
    reg [5:0] list_from [0:255];
    reg [5:0] list_to   [0:255];
    reg       list_capture [0:255];
    reg       list_check   [0:255];   // the move gives check
    integer   list_count;
    task ref_generate;
        integer from, to;
        begin
            list_count = 0;
            for (from = 0; from < 64; from = from + 1)
                if (rb[from][2:0] != 0 && rb[from][3] == r_side)
                    for (to = 0; to < 64; to = to + 1)
                        if (ref_legal(from, to)) begin
                            list_from[list_count]    = from;
                            list_to[list_count]      = to;
                            list_capture[list_count] = (rb[to] != 0) || (rb[from][2:0] == 1 && from % 8 != to % 8);
                            list_check[list_count]   = gives_check(to);   // tmpb still holds the board after the move
                            list_count = list_count + 1;
                        end
        end
    endtask

    function [63:0] ref_targets;
        input integer from;
        integer to;
        begin
            ref_targets = 0;
            for (to = 0; to < 64; to = to + 1) ref_targets[to] = ref_legal(from, to);
        end
    endfunction

    // Expected result of the current reference position.
    reg       exp_over, exp_winner;
    reg [2:0] exp_result;
    task ref_result;
        integer sq, knights, light, dark, heavy;
        begin
            ref_generate;
            knights = 0; light = 0; dark = 0; heavy = 0;
            for (sq = 0; sq < 64; sq = sq + 1) begin
                case (rb[sq][2:0])
                    1, 4, 5: heavy = heavy + 1;
                    2:       knights = knights + 1;
                    3:       if ((sq/8 + sq%8) % 2) light = light + 1; else dark = dark + 1;
                    default: ;
                endcase
            end
            exp_over = 1; exp_winner = 0;
            if (list_count == 0) begin
                exp_result = r_in_check ? RESULT_CHECKMATE : RESULT_STALEMATE;
                exp_winner = r_in_check ? ~r_side : 1'b0;
            end else if (r_half >= 100)
                exp_result = RESULT_FIFTY_MOVES;
            else if (heavy == 0 && (knights + light + dark <= 1 || (knights == 0 && (light == 0 || dark == 0))))
                exp_result = RESULT_INSUFFICIENT;
            else begin
                exp_result = RESULT_NONE;
                exp_over = 0;
            end
        end
    endtask

    // One saved copy of the reference position (to try a move and take it back).
    reg  [3:0] saved_rb [0:63];
    reg        saved_side, saved_ep;
    reg  [3:0] saved_castle;
    reg  [2:0] saved_ep_file;
    integer    saved_half;
    task ref_save;
        integer sq;
        begin
            for (sq = 0; sq < 64; sq = sq + 1) saved_rb[sq] = rb[sq];
            saved_side = r_side; saved_castle = r_castle; saved_ep = r_ep;
            saved_ep_file = r_ep_file; saved_half = r_half;
        end
    endtask
    task ref_restore;
        integer sq;
        begin
            for (sq = 0; sq < 64; sq = sq + 1) rb[sq] = saved_rb[sq];
            r_side = saved_side; r_castle = saved_castle; r_ep = saved_ep;
            r_ep_file = saved_ep_file; r_half = saved_half;
            ref_analyse;
        end
    endtask
