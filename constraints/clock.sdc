# 50 MHz input clock. UART RX is asynchronous to this domain.
create_clock -name clk_50 -period 20.000 [get_ports {clk_50}]
derive_clock_uncertainty
