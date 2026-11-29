// tb_mouse.v
// Self-checking test for the PS/2 mouse (top level, with a PS/2 mouse model).
//
// The mouse model is a PS/2 device: it answers 0xFF (reset) with FA, AA, 00 and
// 0xF4 (enable) with FA, then sends 3-byte movement packets. Its clock runs at
// 500 kHz (a real mouse: 10-17 kHz) and the controller's timeouts are made small,
// so the test runs quickly.
//
// Checks:
//   - start-up: the design sends FF then F4 and reports mouse_ready
//   - the pointer moves the cursor (HEX5 HEX4), clamps at the board edge
//   - click own piece = select, click it again = cancel
//   - click another own piece while one is selected = select that one instead
//   - click an illegal square (empty or enemy) = nothing happens
//   - click a legal square = the move is made
//   - promotion: clicks are ignored at the prompt, KEY3 / KEY1 choose, the new
//     piece is on the board and the VGA draws it
//   - the pointer arrow is drawn on the VGA (black outline, white inside)
`timescale 1ns/1ps

module tb_mouse;

    reg clk = 0;
    always #10 clk = ~clk;

    reg  [3:0] keys = 4'b1111;
    wire [9:0] leds;
    wire [6:0] hex0, hex1, hex2, hex3, hex4, hex5;
    wire [7:0] vga_r, vga_g, vga_b;
    wire       vga_hs, vga_vs, vga_blank_n, vga_sync_n, vga_clk;
    reg        passed = 0;

    // PS/2 lines: open collector with pull-ups, like on the board.
    tri1 ps2_clk, ps2_dat;
    reg  dev_clk_low = 0, dev_dat_low = 0;
    assign ps2_clk = dev_clk_low ? 1'b0 : 1'bz;
    assign ps2_dat = dev_dat_low ? 1'b0 : 1'bz;

    chess #(
        .DEBOUNCE_BITS(2),
        .PS2_INHIBIT_CYCLES(300),      // 6 us instead of 120 us
        .PS2_RX_TIMEOUT_BITS(12),
        .PS2_TX_TIMEOUT_BITS(14),
        .MOUSE_TIMEOUT_BITS(16)
    ) dut (
        .CLOCK_50(clk), .KEY(keys), .SW(10'd0), .LEDR(leds),
        .HEX0(hex0), .HEX1(hex1), .HEX2(hex2), .HEX3(hex3), .HEX4(hex4), .HEX5(hex5),
        .VGA_R(vga_r), .VGA_G(vga_g), .VGA_B(vga_b), .VGA_HS(vga_hs), .VGA_VS(vga_vs),
        .VGA_BLANK_N(vga_blank_n), .VGA_SYNC_N(vga_sync_n), .VGA_CLK(vga_clk),
        .PS2_CLK(ps2_clk), .PS2_DAT(ps2_dat)
    );

    task check;
        input ok; input [8*80-1:0] message;
        begin
            if (ok !== 1'b1) begin
                $display("FAIL: %0s (time %0t)", message, $time);
                $stop;
            end
        end
    endtask

    // ==================================================================
    // PS/2 mouse model
    // ==================================================================
    localparam HALF = 1000;              // half clock period in ns (500 kHz)
    reg       dev_sending = 0;
    reg [7:0] commands [0:15];
    integer   command_count = 0;
    reg       reporting = 0;

    task dev_send_byte;
        input [7:0] value;
        reg   [10:0] frame;
        integer i;
        begin
            dev_sending = 1;
            frame = {1'b1, ~^value, value, 1'b0};        // stop, odd parity, data, start
            for (i = 0; i < 11; i = i + 1) begin
                dev_dat_low = ~frame[i];
                #(HALF/2); dev_clk_low = 1;              // the host reads on this falling edge
                #HALF;     dev_clk_low = 0;
                #(HALF/2);
            end
            dev_dat_low = 0;
            #(3*HALF);
            dev_sending = 0;
        end
    endtask

    // Host -> device: wait for a request (host holds CLK low, then releases it with DATA low).
    task dev_receive_command;
        output [7:0] value;
        reg    [9:0] bits;
        integer i;
        begin
            wait (ps2_clk === 1'b0 && !dev_clk_low && !dev_sending);
            wait (ps2_clk === 1'b1);
            check(ps2_dat === 1'b0, "mouse model: start bit after the clock is released");
            #(HALF);
            for (i = 0; i < 10; i = i + 1) begin          // data 0-7, parity, stop
                dev_clk_low = 1; #HALF;                   // host changes DATA after this falling edge
                dev_clk_low = 0; bits[i] = ps2_dat; #HALF;  // device reads on the rising edge
            end
            check(bits[9] === 1'b1, "mouse model: stop bit");
            check((^bits[8:0]) === 1'b1, "mouse model: odd parity");
            dev_dat_low = 1;                              // acknowledge
            dev_clk_low = 1; #HALF; dev_clk_low = 0; #(HALF/2);
            dev_dat_low = 0;
            value = bits[7:0];
            #(2*HALF);
        end
    endtask

    reg [7:0] command;
    initial begin
        forever begin
            dev_receive_command(command);
            commands[command_count % 16] = command;
            command_count = command_count + 1;
            case (command)
                8'hFF: begin reporting = 0; dev_send_byte(8'hFA); #(20*HALF); dev_send_byte(8'hAA); dev_send_byte(8'h00); end
                8'hF4: begin reporting = 1; dev_send_byte(8'hFA); end
                default: dev_send_byte(8'hFA);
            endcase
        end
    end

    // Movement packet. dx > 0 = right, dy > 0 = UP (PS/2 convention).
    task mouse_packet;
        input integer dx, dy;
        input         left;
        reg [8:0] x9, y9;
        begin
            x9 = dx; y9 = dy;
            wait (!dev_sending);
            dev_send_byte({2'b00, y9[8], x9[8], 1'b1, 2'b00, left});
            dev_send_byte(x9[7:0]);
            dev_send_byte(y9[7:0]);
            repeat (20) @(negedge clk);
        end
    endtask

    // ==================================================================
    // Helpers
    // ==================================================================
    localparam [6:0] SEG_BLANK = 7'b1111111;

    function [3:0] square;
        input [5:0] index;
        begin square = dut.all_squares_flat[4*index +: 4]; end
    endfunction

    task press;
        input integer key_number;
        begin
            @(negedge clk); keys[key_number] = 0;
            repeat (12) @(negedge clk);
            keys[key_number] = 1;
            repeat (12) @(negedge clk);
        end
    endtask

    task wait_ready;
        begin
            @(negedge clk);
            while (dut.game.busy) @(negedge clk);
        end
    endtask

    // Expected pointer position (board pixels).
    integer px, py;

    // Move the pointer to the middle of a square.
    task point_at;
        input [5:0] target;
        integer tx, ty;
        begin
            tx = target[2:0] * 30 + 15;
            ty = (7 - target[5:3]) * 30 + 15;
            mouse_packet(tx - px, py - ty, 0);            // screen y grows downwards
            px = tx; py = ty;
            check(dut.pointer_x == px && dut.pointer_y == py, "pointer is where the mouse moved it");
            check(dut.cursor_square === target,             "the pointer moved the cursor");
        end
    endtask

    task click_at;
        input [5:0] target;
        begin
            point_at(target);
            mouse_packet(0, 0, 1);                        // left button down: the click
            mouse_packet(0, 0, 0);                        // released
            wait_ready;
        end
    endtask

    task reset_and_wait_mouse;
        integer waited;
        begin
            @(negedge clk); keys[0] = 0; repeat (3) @(negedge clk); keys[0] = 1;
            @(negedge dut.board_reset);
            waited = 0;
            while (!dut.mouse_ready && waited < 400000) begin @(negedge clk); waited = waited + 1; end
            check(dut.mouse_ready === 1'b1, "mouse is ready after start-up");
            px = 135; py = 120;                           // start position of the pointer
        end
    endtask

    // Wait for the renderer to draw board pixel (x, y), then look at its colour.
    task wait_pixel;
        input integer x, y;
        begin
            @(posedge clk); #1;
            while (!(dut.write_d2 && dut.vga_x_d2 == 40 + x && dut.vga_y_d2 == y)) begin
                @(posedge clk); #1;
            end
        end
    endtask

    localparam [5:0] A7 = 48, A8 = 56, B1 = 1, D2 = 11, D3 = 19, D4 = 27, E2 = 12, E3 = 20, E4 = 28,
                     E5 = 36, E7 = 52, H1 = 7, H8 = 63;

    // ==================================================================
    // Tests
    // ==================================================================
    integer first_commands;

    initial begin
        // ---------------- Start-up ----------------
        reset_and_wait_mouse;
        check(command_count >= 2 && commands[0] == 8'hFF && commands[1] == 8'hF4,
              "the design resets the mouse (FF) and enables reporting (F4)");
        check(reporting === 1'b1, "the mouse model is reporting");
        press(1);                                         // menu: two players
        wait_ready;
        check(dut.game.mode_selecting === 1'b0, "two-player game started");

        // ---------------- Pointer and cursor ----------------
        point_at(E2);
        check(hex5 === 7'b0000110 && hex4 === 7'b0100100, "HEX5 HEX4 show E2 under the pointer");
        mouse_packet(-255, 0, 0); px = 0;                 // far left: clamped
        mouse_packet(0, -255, 0); py = 239;               // far down: clamped
        check(dut.pointer_x == 0 && dut.pointer_y == 239 && dut.cursor_square === 6'd0, "pointer clamped to a1");
        // A stray byte without bit 3 is skipped; the next packet still works.
        dev_send_byte(8'h00);
        point_at(H8);
        press(3);                                         // the KEYs still move the cursor
        check(dut.cursor_square === 6'd56, "KEY3 still moves the cursor (h8 -> a8)");

        // ---------------- Select, cancel, switch ----------------
        click_at(E2);
        check(dut.piece_selected === 1'b1 && dut.selected_square === E2, "click selects the e2 pawn");
        check(dut.legal_targets === ((64'd1 << E3) | (64'd1 << E4)), "e2 pawn: e3 and e4");
        click_at(E2);
        check(dut.piece_selected === 1'b0, "second click on e2 cancels");
        click_at(E2);
        click_at(D2);
        check(dut.piece_selected === 1'b1 && dut.selected_square === D2, "click on another own piece selects it");
        check(dut.legal_targets === ((64'd1 << D3) | (64'd1 << D4)), "d2 pawn: d3 and d4");
        click_at(E5);
        check(dut.piece_selected === 1'b1 && dut.selected_square === D2 && square(D2) === 4'h1 &&
              dut.side_to_move === 1'b0, "illegal empty square: nothing happens");
        click_at(E7);
        check(dut.piece_selected === 1'b1 && dut.selected_square === D2 && dut.side_to_move === 1'b0,
              "enemy piece out of reach: nothing happens");

        // ---------------- Moves ----------------
        click_at(D4);
        check(square(D2) === 4'h0 && square(D4) === 4'h1 && dut.side_to_move === 1'b1 && !dut.piece_selected,
              "click on d4 plays d2-d4");
        click_at(E7); click_at(E5);
        check(square(E5) === 4'h9 && dut.side_to_move === 1'b0, "black plays e7-e5 with the mouse");
        click_at(D4); click_at(E5);
        check(square(E5) === 4'h1 && square(D4) === 4'h0 && dut.side_to_move === 1'b1, "white captures dxe5");

        // ---------------- Pointer on the VGA ----------------
        point_at(E4);                                     // tip at (135, 135)
        wait_pixel(px, py);
        check(dut.pixel_color === 9'b000_000_000, "pointer tip is drawn black");
        wait_pixel(px + 1, py + 3);
        check(dut.pixel_color === 9'b111_111_111, "inside of the pointer is white");
        wait_pixel(px + 7, py);
        check(dut.pixel_color === dut.selected_pixel_color, "next to the pointer the board is drawn");
        $display("Part 1 done: start-up, pointer, select / cancel / switch, illegal clicks, moves, pointer drawing");

        // ---------------- Promotion with the KEYs ----------------
        @(negedge clk); keys[0] = 0; repeat (3) @(negedge clk); keys[0] = 1;
        @(negedge dut.board_reset); @(negedge clk);
        begin : load_promotion_position
            integer k;
            for (k = 0; k < 64; k = k + 1) dut.board.board_squares[k] = 4'h0;
            dut.board.board_squares[A7] = 4'h1;           // white pawn a7
            dut.board.board_squares[4]  = 4'h6;           // white king e1
            dut.board.board_squares[H8] = 4'hE;           // black king h8
            dut.board.castling_rights = 4'b0000;
        end
        first_commands = command_count;
        while (!dut.mouse_ready) @(negedge clk);
        check(command_count == first_commands + 2, "after KEY0 the mouse is started again");
        px = 135; py = 120;
        press(1); wait_ready;                             // two players
        click_at(A7); click_at(A8);
        check(dut.game.promotion_pending === 1'b1 && hex1 === 7'b0001100, "promotion prompt (P on HEX1)");
        // Move to h1 and click: at the prompt the cursor stays and the click is ignored.
        mouse_packet(7 * 30 + 15 - px, py - (7 * 30 + 15), 0); px = 225; py = 225;
        mouse_packet(0, 0, 1); mouse_packet(0, 0, 0);
        check(dut.pointer_x == 225 && dut.pointer_y == 225, "pointer moved to h1");
        check(dut.game.promotion_pending === 1'b1 && dut.cursor_square === A8 && square(A7) === 4'h1,
              "click ignored at the prompt, cursor stays on a8");
        press(3);                                         // queen -> rook
        check(dut.game.promotion_choice === 2'd1, "KEY3 chooses the rook");
        press(1); wait_ready;
        check(square(A8) === 4'h4 && square(A7) === 4'h0 && dut.side_to_move === 1'b1, "a8 is now a white rook");
        wait_pixel(15, 15);                               // middle of a8 (a light square)
        check(dut.piece_d2 === 4'h4 && dut.selected_pixel_color === dut.col_wrt,
              "the VGA draws a white rook on a8");
        $display("Part 2 done: promotion chosen with the KEYs, the rook is drawn");

        passed = 1;
        $display("PASS tb_mouse: PS/2 mouse, pointer, clicks and promotion");
        $finish;
    end

    initial begin #200000000; $display("FAIL: watchdog"); $stop; end

endmodule
