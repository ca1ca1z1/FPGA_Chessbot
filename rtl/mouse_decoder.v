// mouse_decoder.v
// Turns a PS/2 mouse into a pointer on the chess board and click pulses.
//
// Start-up (repeated until the mouse answers, so it can be plugged in later and
// KEY[0] pressed):
//   send 0xFF (reset)  -> mouse answers 0xFA, runs its self-test, then sends 0xAA, 0x00
//   send 0xF4 (enable) -> mouse answers 0xFA and from now on reports every movement
//
// Movement packet, 3 bytes:
//   byte 0: bit 7 Y overflow, 6 X overflow, 5 Y sign, 4 X sign, 3 always 1,
//           2 middle button, 1 right button, 0 left button
//   byte 1: X movement (with the X sign bit: 9-bit two's complement, + = right)
//   byte 2: Y movement (with the Y sign bit, + = UP, so it is subtracted on screen)
//
// The pointer lives in board pixels, 0..239 in x and y (8 squares x 30 pixels, the
// same size as the VGA board), and is clamped to the board. One mouse count = one pixel.
//
// Outputs after every packet (in this order, one clock apart):
//   cursor_set  1-clock pulse, cursor_square = square under the pointer
//   click       1-clock pulse when the left button went down in this packet

module mouse_decoder #(
    parameter INHIBIT_CYCLES  = 6000,   // passed to ps2_controller
    parameter RX_TIMEOUT_BITS = 17,
    parameter TX_TIMEOUT_BITS = 20,
    parameter TIMEOUT_BITS    = 27      // waiting for an answer: 2^27 clocks = 2.7 s
                                        // (a mouse may take 0.5 s for its self-test)
) (
    input  wire       clock,
    input  wire       reset,

    inout  wire       ps2_clk,
    inout  wire       ps2_dat,

    output wire       mouse_ready,      // 1 = the mouse is reporting movements
    output reg  [7:0] pointer_x,        // 0..239, left to right
    output reg  [7:0] pointer_y,        // 0..239, top to bottom
    output reg        cursor_set,
    output wire [5:0] cursor_square,
    output reg        click
);

    localparam [7:0] COMMAND_RESET  = 8'hFF;
    localparam [7:0] COMMAND_ENABLE = 8'hF4;
    localparam [7:0] ANSWER_ACK     = 8'hFA;
    localparam [7:0] ANSWER_PASSED  = 8'hAA;
    localparam [7:0] ANSWER_ID      = 8'h00;

    // ---------------- PS/2 bytes ----------------
    reg        send;
    reg  [7:0] send_byte;
    wire       send_busy, send_done, send_error;
    wire [7:0] received_byte;
    wire       received, receive_error;

    ps2_controller #(
        .INHIBIT_CYCLES(INHIBIT_CYCLES),
        .RX_TIMEOUT_BITS(RX_TIMEOUT_BITS),
        .TX_TIMEOUT_BITS(TX_TIMEOUT_BITS)
    ) port (
        .clock(clock), .reset(reset),
        .ps2_clk(ps2_clk), .ps2_dat(ps2_dat),
        .send(send), .send_byte(send_byte), .send_busy(send_busy),
        .send_done(send_done), .send_error(send_error),
        .received_byte(received_byte), .received(received), .receive_error(receive_error)
    );

    // ---------------- Start-up and packets ----------------
    localparam [2:0] STATE_SEND_RESET  = 3'd0;
    localparam [2:0] STATE_WAIT_PASSED = 3'd1;   // 0xFA, then 0xAA after the self-test
    localparam [2:0] STATE_WAIT_ID     = 3'd2;   // 0x00
    localparam [2:0] STATE_SEND_ENABLE = 3'd3;
    localparam [2:0] STATE_WAIT_ACK    = 3'd4;   // 0xFA
    localparam [2:0] STATE_STREAM      = 3'd5;   // movement packets
    localparam [2:0] STATE_RETRY       = 3'd6;   // no answer: wait, then start again

    reg [2:0] state;
    reg       command_sent;                     // the current command has been handed to the port
    reg [TIMEOUT_BITS-1:0] timer;

    reg [1:0] packet_index;                     // which byte of the packet comes next
    reg [7:0] packet_flags;
    reg [7:0] packet_x;
    reg       packet_done;                      // the third byte has just arrived
    reg [7:0] packet_y;
    reg       left_was_down;
    reg       click_pending;

    assign mouse_ready = (state == STATE_STREAM);

    // Signed 9-bit movements.
    wire signed [9:0] move_x = {packet_flags[4], packet_flags[4], packet_x};
    wire signed [9:0] move_y = {packet_flags[5], packet_flags[5], packet_y};
    wire signed [10:0] next_x = $signed({3'b000, pointer_x}) + move_x;
    wire signed [10:0] next_y = $signed({3'b000, pointer_y}) - move_y;   // + is up on the mouse

    function [7:0] clamp;
        input signed [10:0] value;
        begin
            if (value < 0)        clamp = 8'd0;
            else if (value > 239) clamp = 8'd239;
            else                  clamp = value[7:0];
        end
    endfunction

    // Board pixel 0..239 -> square column / row 0..7 (30 pixels per square).
    function [2:0] square_of;
        input [7:0] pixel;
        begin
            if      (pixel < 8'd30)  square_of = 3'd0;
            else if (pixel < 8'd60)  square_of = 3'd1;
            else if (pixel < 8'd90)  square_of = 3'd2;
            else if (pixel < 8'd120) square_of = 3'd3;
            else if (pixel < 8'd150) square_of = 3'd4;
            else if (pixel < 8'd180) square_of = 3'd5;
            else if (pixel < 8'd210) square_of = 3'd6;
            else                     square_of = 3'd7;
        end
    endfunction

    // Row 8 is at the top of the screen.
    assign cursor_square = {3'd7 - square_of(pointer_y), square_of(pointer_x)};

    always @(posedge clock) begin
        if (reset) begin
            state         <= STATE_SEND_RESET;
            command_sent  <= 1'b0;
            send          <= 1'b0;
            send_byte     <= 8'd0;
            timer         <= 0;
            packet_index  <= 2'd0;
            packet_flags  <= 8'd0;
            packet_x      <= 8'd0;
            packet_y      <= 8'd0;
            packet_done   <= 1'b0;
            left_was_down <= 1'b0;
            click_pending <= 1'b0;
            pointer_x     <= 8'd135;                   // start on e4 / e5
            pointer_y     <= 8'd120;
            cursor_set    <= 1'b0;
            click         <= 1'b0;
        end else begin
            send        <= 1'b0;
            packet_done <= 1'b0;
            cursor_set  <= 1'b0;
            click       <= 1'b0;
            timer       <= timer + 1'b1;

            case (state)
                STATE_SEND_RESET, STATE_SEND_ENABLE: begin
                    if (!command_sent) begin
                        if (!send_busy) begin
                            send         <= 1'b1;
                            send_byte    <= (state == STATE_SEND_RESET) ? COMMAND_RESET : COMMAND_ENABLE;
                            command_sent <= 1'b1;
                        end
                    end else if (send_done) begin
                        command_sent <= 1'b0;
                        timer        <= 0;
                        state        <= (state == STATE_SEND_RESET) ? STATE_WAIT_PASSED : STATE_WAIT_ACK;
                    end else if (send_error) begin
                        command_sent <= 1'b0;
                        timer        <= 0;
                        state        <= STATE_RETRY;
                    end
                end

                STATE_WAIT_PASSED: begin
                    if (received && received_byte == ANSWER_PASSED) begin
                        timer <= 0;
                        state <= STATE_WAIT_ID;
                    end else if (&timer) begin
                        state <= STATE_SEND_RESET;
                    end
                end

                STATE_WAIT_ID: begin
                    if (received && received_byte == ANSWER_ID) begin
                        state <= STATE_SEND_ENABLE;
                    end else if (&timer) begin
                        state <= STATE_SEND_RESET;
                    end
                end

                STATE_WAIT_ACK: begin
                    if (received && received_byte == ANSWER_ACK) begin
                        packet_index <= 2'd0;
                        state        <= STATE_STREAM;
                    end else if (&timer) begin
                        state <= STATE_SEND_RESET;
                    end
                end

                STATE_RETRY: begin
                    if (&timer) state <= STATE_SEND_RESET;
                end

                default: begin   // STATE_STREAM
                    // A long gap inside a packet (2^(TIMEOUT_BITS-4) clocks, 168 ms) means a
                    // byte was lost: start a new packet.
                    if ((|timer[TIMEOUT_BITS-1:TIMEOUT_BITS-4]) && packet_index != 2'd0)
                        packet_index <= 2'd0;
                    if (receive_error) begin
                        packet_index <= 2'd0;
                    end else if (received) begin
                        timer <= 0;
                        case (packet_index)
                            2'd0: begin
                                // Bit 3 is always 1 in the first byte: use it to stay in step.
                                if (received_byte[3]) begin
                                    packet_flags <= received_byte;
                                    packet_index <= 2'd1;
                                end
                            end
                            2'd1: begin
                                packet_x     <= received_byte;
                                packet_index <= 2'd2;
                            end
                            default: begin
                                packet_y     <= received_byte;
                                packet_index <= 2'd0;
                                packet_done  <= 1'b1;
                            end
                        endcase
                    end
                end
            endcase

            // Clock after the third byte: move the pointer (overflowed movements are dropped).
            if (packet_done) begin
                if (!packet_flags[6]) pointer_x <= clamp(next_x);
                if (!packet_flags[7]) pointer_y <= clamp(next_y);
                left_was_down <= packet_flags[0];
                click_pending <= packet_flags[0] && !left_was_down;   // left button pressed now
                cursor_set    <= 1'b1;                                // one clock later: the new square
            end
            if (cursor_set) begin
                click         <= click_pending;                       // one more clock: the click
                click_pending <= 1'b0;
            end
        end
    end

endmodule
