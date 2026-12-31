# ===========================================================================
# TradingCore AX7010 pin and timing constraints.
# Board: ALINX AX7010 (Zynq-7000 xc7z010clg400-1).
#
# Pinout matches the proven AX7010 CORDIC reference flow:
#   PL_REFCLK 50 MHz crystal on ball U18 (MRCC) -> 20.000 ns clock constraint
#   PL_KEY1 active-low reset on N15
#   PL_LED1/PL_LED2 active-low status LEDs on M14/M15
# ===========================================================================

set_property PACKAGE_PIN U18 [get_ports clk]
set_property IOSTANDARD LVCMOS33 [get_ports clk]

create_clock -name clk -period 20.000 -waveform {0.000 10.000} [get_ports clk]

set_property PACKAGE_PIN N15 [get_ports rst_n]
set_property IOSTANDARD LVCMOS33 [get_ports rst_n]

set_property PACKAGE_PIN M14 [get_ports status_valid]
set_property IOSTANDARD LVCMOS33 [get_ports status_valid]

set_property PACKAGE_PIN M15 [get_ports status_busy]
set_property IOSTANDARD LVCMOS33 [get_ports status_busy]
