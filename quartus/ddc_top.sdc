# ddc_top.sdc - timing constraint: 100 MHz clock
create_clock -name clk -period 10.000 [get_ports clk]
derive_clock_uncertainty