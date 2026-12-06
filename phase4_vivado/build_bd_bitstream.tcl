# Phase 4: Full Zynq-7020 Block Design + Bitstream (.bit & .hwh) Generator
# Usage: vivado -mode batch -source build_bd_bitstream.tcl

set proj_name "posit_zynq_bd"
set part_name "xc7z020clg400-1"

create_project $proj_name "C:/vivado_posit_bd" -part $part_name -force

add_files -fileset sources_1 [list \
    ../phase2_rtl/posit_decoder.sv \
    ../phase2_rtl/posit_encoder.sv \
    ../phase2_rtl/posit_mac_pe.sv \
    ../phase3_array/posit_systolic_array.sv \
    ../phase3_array/sync_fifo.sv \
    ../phase3_array/axi_posit_accelerator.sv \
    ../phase3_array/axi_posit_accelerator_v.v \
]
update_compile_order -fileset sources_1

# Create Block Design
create_bd_design "system"

# 1. Zynq7 Processing System
create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 processing_system7_0
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 -config { \
    make_external "FIXED_IO, DDR" \
    Master "Disable" \
    Slave "Disable" \
} [get_bd_cells processing_system7_0]

set_property -dict [list \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {83.333333} \
    CONFIG.PCW_USE_S_AXI_HP0 {1} \
] [get_bd_cells processing_system7_0]

# 2. AXI DMA (Scatter-Gather disabled for simple DMA)
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_dma:7.1 axi_dma_0
set_property -dict [list \
    CONFIG.c_include_sg {0} \
    CONFIG.c_sg_include_stscntrl_strm {0} \
    CONFIG.c_m_axis_mm2s_tdata_width {64} \
    CONFIG.c_s_axis_s2mm_tdata_width {32} \
] [get_bd_cells axi_dma_0]

# 3. Posit Accelerator RTL Module Reference (Verilog-2001 wrapper)
create_bd_cell -type module -reference axi_posit_accelerator_v axi_posit_accelerator_0

# 4. Connect AXI4-Stream (DMA <-> Posit Accelerator)
connect_bd_intf_net [get_bd_intf_pins axi_dma_0/M_AXIS_MM2S] [get_bd_intf_pins axi_posit_accelerator_0/s_axis]
connect_bd_intf_net [get_bd_intf_pins axi_posit_accelerator_0/m_axis] [get_bd_intf_pins axi_dma_0/S_AXIS_S2MM]

# 5. Auto-connect AXI4-Lite & HP0 Memory-Mapped Interfaces
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {Auto} Clk_slave {Auto} Clk_xbar {Auto} \
    Master {/processing_system7_0/M_AXI_GP0} Slave {/axi_posit_accelerator_0/s_axi} \
    ddr_seg {Auto} intc_ip {New AXI Interconnect} master_apm {0} \
} [get_bd_intf_pins axi_posit_accelerator_0/s_axi]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {Auto} Clk_slave {Auto} Clk_xbar {Auto} \
    Master {/processing_system7_0/M_AXI_GP0} Slave {/axi_dma_0/S_AXI_LITE} \
    ddr_seg {Auto} intc_ip {Auto} master_apm {0} \
} [get_bd_intf_pins axi_dma_0/S_AXI_LITE]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {Auto} Clk_slave {Auto} Clk_xbar {Auto} \
    Master {/axi_dma_0/M_AXI_MM2S} Slave {/processing_system7_0/S_AXI_HP0} \
    ddr_seg {Auto} intc_ip {New AXI Interconnect} master_apm {0} \
} [get_bd_intf_pins processing_system7_0/S_AXI_HP0]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {Auto} Clk_slave {Auto} Clk_xbar {Auto} \
    Master {/axi_dma_0/M_AXI_S2MM} Slave {/processing_system7_0/S_AXI_HP0} \
    ddr_seg {Auto} intc_ip {Auto} master_apm {0} \
} [get_bd_intf_pins axi_dma_0/M_AXI_S2MM]

# 6. Validate, Wrap, Synthesize & Generate Bitstream
validate_bd_design
save_bd_design
make_wrapper -files [get_files C:/vivado_posit_bd/posit_zynq_bd.srcs/sources_1/bd/system/system.bd] -top
add_files -norecurse C:/vivado_posit_bd/posit_zynq_bd.gen/sources_1/bd/system/hdl/system_wrapper.v
set_property top system_wrapper [current_fileset]

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1

file mkdir ./bitstream
file copy -force C:/vivado_posit_bd/posit_zynq_bd.runs/impl_1/system_wrapper.bit ./bitstream/posit_mac_accel.bit
file copy -force C:/vivado_posit_bd/posit_zynq_bd.gen/sources_1/bd/system/hw_handoff/system.hwh ./bitstream/posit_mac_accel.hwh

puts "Zynq Block Design & Bitstream Complete: ./bitstream/posit_mac_accel.bit"
