// ps2_controller.v
// Sends and receives bytes on a PS/2 port (mouse or keyboard).
//
// PS/2 basics:
//   - Two open-collector lines, CLK and DATA, pulled up on the board. Either side may
//     pull a line low; nobody drives it high. Here a line is driven 0 or left 'z'.
//   - The DEVICE always makes the clock (about 10-17 kHz).
//   - One frame = 11 bits: start (0), 8 data bits (bit 0 first), odd parity, stop (1).
//   - Device -> host: the host reads DATA on every falling edge of CLK.
//   - Host -> device: the host holds CLK low for at least 100 us, pulls DATA low (start
//     bit) and releases CLK. The device then clocks 11 times: after each of the first
//     9 falling edges the host puts out data bits 0-7 and the parity bit, after the 10th
//     it releases DATA (stop bit), and on the 11th the device pulls DATA low (acknowledge).
//
// The two lines come from outside the FPGA, so they pass a 2-flip-flop synchronizer
// and a small glitch filter before any edge is detected.

module ps2_controller #(
    parameter INHIBIT_CYCLES  = 6000,   // CLK held low before sending: 120 us at 50 MHz
    parameter RX_TIMEOUT_BITS = 17,     // a half-received frame is dropped after 2^17 clocks (2.6 ms)
    parameter TX_TIMEOUT_BITS = 20      // sending is given up after 2^20 clocks (21 ms) without a clock
) (
    input  wire       clock,
    input  wire       reset,

    inout  wire       ps2_clk,
    inout  wire       ps2_dat,

    // Send one byte to the device.
    input  wire       send,             // 1-clock pulse, only when send_busy = 0
    input  wire [7:0] send_byte,
    output wire       send_busy,
    output reg        send_done,        // 1-clock pulse: the device acknowledged the byte
    output reg        send_error,       // 1-clock pulse: no clock or no acknowledge from the device

    // Bytes from the device.
    output reg  [7:0] received_byte,
    output reg        received,         // 1-clock pulse: received_byte is new
    output reg        receive_error     // 1-clock pulse: bad start, stop or parity bit
);

    // ---------------- Open-collector outputs ----------------
    reg clk_drive_low;
    reg dat_drive_low;
    assign ps2_clk = clk_drive_low ? 1'b0 : 1'bz;
    assign ps2_dat = dat_drive_low ? 1'b0 : 1'bz;

    // ---------------- Synchronizer and glitch filter ----------------
    reg [1:0] clk_sync;
    reg [1:0] dat_sync;
    always @(posedge clock) begin
        clk_sync <= {clk_sync[0], ps2_clk};
        dat_sync <= {dat_sync[0], ps2_dat};
    end
    wire dat_in = dat_sync[1];

    // CLK only changes after the synchronized value has been different for 8 clocks (160 ns).
    reg       clk_filtered;
    reg [2:0] filter_count;
    reg       clk_previous;
    always @(posedge clock) begin
        if (reset) begin
            clk_filtered <= 1'b1;
            filter_count <= 3'd0;
            clk_previous <= 1'b1;
        end else begin
            if (clk_sync[1] == clk_filtered) begin
                filter_count <= 3'd0;
            end else begin
                filter_count <= filter_count + 3'd1;
                if (filter_count == 3'd7) clk_filtered <= clk_sync[1];
            end
            clk_previous <= clk_filtered;
        end
    end
    wire clk_fall = clk_previous && !clk_filtered;

    // ---------------- State machine ----------------
    localparam [2:0] STATE_RECEIVE    = 3'd0;   // idle / receiving from the device
    localparam [2:0] STATE_INHIBIT    = 3'd1;   // send: CLK held low
    localparam [2:0] STATE_START_BIT  = 3'd2;   // send: DATA low, then release CLK
    localparam [2:0] STATE_SEND_BITS  = 3'd3;   // send: data, parity, stop on the device's clock
    localparam [2:0] STATE_SEND_ACK   = 3'd4;   // send: wait for the acknowledge clock

    reg [2:0]  state;
    reg [12:0] inhibit_count;
    reg [8:0]  send_shift;                      // data bits 0-7, then parity
    reg [3:0]  bit_count;
    reg [10:0] receive_shift;
    reg [RX_TIMEOUT_BITS-1:0] receive_timer;
    reg [TX_TIMEOUT_BITS-1:0] send_timer;

    assign send_busy = (state != STATE_RECEIVE);

    wire [10:0] frame = {dat_in, receive_shift[10:1]};   // after shifting in this bit

    always @(posedge clock) begin
        if (reset) begin
            state         <= STATE_RECEIVE;
            clk_drive_low <= 1'b0;
            dat_drive_low <= 1'b0;
            bit_count     <= 4'd0;
            receive_shift <= 11'd0;
            receive_timer <= 0;
            send_timer    <= 0;
            inhibit_count <= 13'd0;
            send_shift    <= 9'd0;
            send_done     <= 1'b0;
            send_error    <= 1'b0;
            received      <= 1'b0;
            receive_error <= 1'b0;
            received_byte <= 8'd0;
        end else begin
            send_done     <= 1'b0;
            send_error    <= 1'b0;
            received      <= 1'b0;
            receive_error <= 1'b0;

            case (state)
                STATE_RECEIVE: begin
                    if (send) begin
                        send_shift    <= {~^send_byte, send_byte};   // odd parity
                        clk_drive_low <= 1'b1;
                        inhibit_count <= INHIBIT_CYCLES;
                        bit_count     <= 4'd0;
                        state         <= STATE_INHIBIT;
                    end else if (clk_fall) begin
                        receive_shift <= frame;
                        receive_timer <= 0;
                        if (bit_count == 4'd10) begin
                            bit_count <= 4'd0;
                            // start 0, stop 1, odd parity over data + parity bit
                            if (!frame[0] && frame[10] && (^frame[9:1])) begin
                                received_byte <= frame[8:1];
                                received      <= 1'b1;
                            end else begin
                                receive_error <= 1'b1;
                            end
                        end else begin
                            bit_count <= bit_count + 4'd1;
                        end
                    end else if (bit_count != 4'd0) begin
                        // A frame that stops half way is dropped.
                        receive_timer <= receive_timer + 1'b1;
                        if (&receive_timer) bit_count <= 4'd0;
                    end
                end

                STATE_INHIBIT: begin
                    if (inhibit_count == 13'd0) begin
                        dat_drive_low <= 1'b1;            // start bit
                        inhibit_count <= 13'd20;
                        state         <= STATE_START_BIT;
                    end else begin
                        inhibit_count <= inhibit_count - 13'd1;
                    end
                end

                STATE_START_BIT: begin
                    if (inhibit_count == 13'd0) begin
                        clk_drive_low <= 1'b0;            // the device starts clocking
                        send_timer    <= 0;
                        state         <= STATE_SEND_BITS;
                    end else begin
                        inhibit_count <= inhibit_count - 13'd1;
                    end
                end

                STATE_SEND_BITS: begin
                    send_timer <= send_timer + 1'b1;
                    if (clk_fall) begin
                        send_timer <= 0;
                        if (bit_count == 4'd9) begin
                            dat_drive_low <= 1'b0;        // stop bit: release DATA
                            state         <= STATE_SEND_ACK;
                        end else begin
                            dat_drive_low <= ~send_shift[bit_count];
                            bit_count     <= bit_count + 4'd1;
                        end
                    end else if (&send_timer) begin
                        dat_drive_low <= 1'b0;
                        send_error    <= 1'b1;
                        bit_count     <= 4'd0;
                        state         <= STATE_RECEIVE;
                    end
                end

                default: begin   // STATE_SEND_ACK: the device pulls DATA low on the 11th clock
                    send_timer <= send_timer + 1'b1;
                    if (clk_fall) begin
                        if (!dat_in) send_done  <= 1'b1;
                        else         send_error <= 1'b1;
                        bit_count <= 4'd0;
                        state     <= STATE_RECEIVE;
                    end else if (&send_timer) begin
                        send_error <= 1'b1;
                        bit_count  <= 4'd0;
                        state      <= STATE_RECEIVE;
                    end
                end
            endcase
        end
    end

endmodule
