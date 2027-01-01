# TradingCore G11 AX7010 pin and timing constraints.
# Board: ALINX AX7010 (Zynq-7000 xc7z010clg400-1).
# PL reference clock 50 MHz on U18; active-low reset KEY on N15.
# LEDs: M14/M15/L14/L15 (G10 used M14/M15; L14/L15 validated in PS7 probe).
set_property PACKAGE_PIN U18 [get_ports clk]
set_property IOSTANDARD LVCMOS33 [get_ports clk]
create_clock -name clk -period 20.000 -waveform {0.000 10.000} [get_ports clk]

set_property PACKAGE_PIN N15 [get_ports rst_n]
set_property IOSTANDARD LVCMOS33 [get_ports rst_n]

set_property PACKAGE_PIN M14 [get_ports led[0]]
set_property IOSTANDARD LVCMOS33 [get_ports led[0]]
set_property PACKAGE_PIN M15 [get_ports led[1]]
set_property IOSTANDARD LVCMOS33 [get_ports led[1]]
set_property PACKAGE_PIN L14 [get_ports led[2]]
set_property IOSTANDARD LVCMOS33 [get_ports led[2]]
set_property PACKAGE_PIN L15 [get_ports led[3]]
set_property IOSTANDARD LVCMOS33 [get_ports led[3]]
