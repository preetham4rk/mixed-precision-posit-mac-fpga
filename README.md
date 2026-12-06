# Configurable Mixed-Precision Posit MAC Array for DNN Acceleration

End-to-end 4-phase implementation using **Python** and **Xilinx Vivado**.

## Project Structure
- `phase1_python/` — Bit-accurate Posit (`<8,0>`, `<8,1>`, `<16,1>`) & Quire model, DNN quantization evaluation, and `.hex` test vector generator.
- `phase2_rtl/` — Parameterized SystemVerilog Posit decoder, encoder, configurable mixed-precision MAC/Quire PE (`posit_mac_pe.sv`), and `xsim` testbench.
- `phase3_array/` — 4×4 Output-Stationary systolic array (`posit_systolic_array.sv`), AXI4-Lite + AXI4-Stream wrapper (`axi_posit_accelerator.sv`), and GEMM testbench.
- `phase4_vivado/` — Automated Vivado Tcl flow (`run_vivado.tcl`), timing constraints (`constraints.xdc`), and PYNQ host verification (`host_verify.py`).

## Quick Start
1. **Phase 1 (Python):**
   ```bash
   python phase1_python/dnn_quant_eval.py
   python phase1_python/gen_test_vectors.py
   ```
2. **Phase 2 & 3 & 4 (Vivado):**
   ```bash
   cd phase4_vivado
   vivado -mode batch -source run_vivado.tcl
   ```
3. **Hardware Verification (on PYNQ/Zynq):**
   ```bash
   python phase4_vivado/host_verify.py
   ```
