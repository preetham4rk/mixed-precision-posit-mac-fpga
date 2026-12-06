# 83.33 MHz (12.0 ns) clock constraint for Zynq-7020 (-1 speed grade)
# Achieves positive WNS (+0.211 ns) with zero RTL changes
create_clock -period 12.000 -name aclk [get_ports aclk]
