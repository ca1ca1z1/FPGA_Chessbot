create_clock -name CLOCK_50 -period 20.000 [get_ports {CLOCK_50}]
# The VGA adapter's PLL makes the 25 MHz pixel clock from CLOCK_50; time that domain too.
derive_pll_clocks
derive_clock_uncertainty
# The external reset is asynchronous. Keep inter-stage and downstream paths timed.
set_false_path -from [get_ports {KEY[0]}] -to [get_registers {*reset_control*|sync_ff[*]}]
# KEY[3:1] are asynchronous push buttons; each one enters through a two-stage synchronizer.
set_false_path -from [get_ports {KEY[1] KEY[2] KEY[3]}] -to [get_registers {*_button|sync_ff[*]}]
# LEDs and 7-segment displays are human-readable outputs.
set_false_path -to [get_ports {LEDR[*]}]
set_false_path -to [get_ports {HEX*}]
# VGA outputs: registered in the pixel-clock domain and sampled by the video DAC on VGA_CLK,
# which comes from the same PLL; the DAC timing is fixed by the board, not by this design.
set_false_path -to [get_ports {VGA_*}]
# PS/2 mouse: about 10-17 kHz, asynchronous; both lines enter through a 2-flip-flop synchronizer,
# and the open-collector outputs are slow handshakes.
set_false_path -from [get_ports {PS2_CLK PS2_DAT}]
set_false_path -to [get_ports {PS2_CLK PS2_DAT}]
