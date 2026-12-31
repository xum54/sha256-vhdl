GHDL ?= ghdl
PYTHON ?= python3
FLAGS := --std=08 --workdir=build
RTL := rtl/sha256_pkg.vhd rtl/sha256_core.vhd rtl/sha256_stream.vhd rtl/uart_8n1.vhd rtl/sha256_uart_top.vhd
TB := sim/sha256_core_tb.vhd sim/sha256_stream_tb.vhd sim/sha256_uart_tb.vhd

.PHONY: test analyze core stream uart synth reference firmware
test: core stream uart reference

analyze:
	mkdir -p build
	$(GHDL) -a $(FLAGS) $(RTL) $(TB)

core stream uart: analyze
	$(GHDL) -e $(FLAGS) sha256_$@_tb
	$(GHDL) -r $(FLAGS) sha256_$@_tb --assert-level=error

reference:
	$(PYTHON) verification/verify.py --reference

synth: analyze
	$(GHDL) --synth $(FLAGS) sha256_uart_top > build/netlist.vhd

firmware:
	pio run
