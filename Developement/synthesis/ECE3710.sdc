# Primary 50 MHz clock
create_clock -name CLOCK_50 -period 20.000 [get_ports {CLOCK_50}]

# Divided 25 MHz VGA clock
create_generated_clock -name VGA_CLK \
    -source [get_ports {CLOCK_50}] \
    -divide_by 2 \
    [get_registers {clk_divider:clk_div|div_clk}]

derive_clock_uncertainty