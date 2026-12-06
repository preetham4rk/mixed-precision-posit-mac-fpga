# Phase 4: Automated Vivado Tcl Script
# Usage: vivado -mode batch -source run_vivado.tcl

set proj_name "posit_mac_accel"
set part_name "xc7z020clg400-1" ;# PYNQ-Z2 / Zynq-7020 (change to match your board)

create_project $proj_name "C:/vivado_posit_proj" -part $part_name -force

# Add RTL sources
add_files -fileset sources_1 [list \
    ../phase2_rtl/posit_decoder.sv \
    ../phase2_rtl/posit_encoder.sv \
    ../phase2_rtl/posit_mac_pe.sv \
    ../phase3_array/posit_systolic_array.sv \
    ../phase3_array/sync_fifo.sv \
    ../phase3_array/axi_posit_accelerator.sv \
]

# Add Constraints
add_files -fileset constrs_1 ./constraints.xdc

# Add Simulation Testbenches
add_files -fileset sim_1 [list \
    ../phase2_rtl/tb_posit_mac_pe.sv \
    ../phase3_array/tb_posit_systolic_array.sv \
]

set_property top axi_posit_accelerator [current_fileset]
set_property top tb_posit_systolic_array [get_filesets sim_1]

# 1. Run Behavioral Simulation (xsim)
launch_simulation
run all
close_sim

# 2. Run Out-Of-Context (OOC) Synthesis & Implementation (AXI IP)
synth_design -top axi_posit_accelerator -part $part_name -mode out_of_context
file mkdir ./reports
report_utilization -file ./reports/synth_utilization.rpt
report_timing_summary -file ./reports/synth_timing.rpt

# 3. Run Implementation (Place & Route)
opt_design
place_design
route_design
report_utilization -file ./reports/impl_utilization.rpt
report_timing_summary -file ./reports/impl_timing.rpt
report_power -file ./reports/impl_power.rpt

puts "Vivado OOC Flow Complete. Reports generated in ./reports/."
