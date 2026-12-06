"""
Phase 4: Host-to-FPGA Verification Script (PYNQ / AXI4-Lite + AXI DMA).
Loads Phase 1 golden GEMM vectors (gemm_vectors.hex), populates DMA buffers
with systolic skew, executes on FPGA, and compares against Python golden outputs.
"""

import os
import sys
import time
from typing import List, Tuple

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "phase1_python"))
from posit import POSIT_16_1, posit_to_float


def load_gemm_vectors(vec_path: str, size: int = 2) -> Tuple[List[List[int]], List[List[int]], List[List[int]]]:
    with open(vec_path, "r") as f:
        lines = [line.strip() for line in f if line.strip()]
    a_mat = [[int(x, 16) for x in lines[i].split()[:size]] for i in range(size)]
    b_mat = [[int(x, 16) for x in lines[4 + i].split()[:size]] for i in range(size)]
    c_exp = [[int(x, 16) for x in lines[8 + i].split()[:size]] for i in range(size)]
    return a_mat, b_mat, c_exp


def pack_systolic_stream(a_mat: List[List[int]], b_mat: List[List[int]], size: int = 2) -> List[int]:
    """Pack skewed A_west and B_north beats into 64-bit words: {B_north[31:0], A_west[31:0]}."""
    beats = []
    total_cycles = 3 * size
    for t in range(total_cycles):
        a_word = 0
        b_word = 0
        for r in range(size):
            k_a = t - r
            val_a = a_mat[r][k_a] if (0 <= k_a < size) else 0
            a_word |= (val_a & 0xFFFF) << (r * 16)
        for c in range(size):
            k_b = t - c
            val_b = b_mat[k_b][c] if (0 <= k_b < size) else 0
            b_word |= (val_b & 0xFFFF) << (c * 16)
        beats.append((b_word << (size * 16)) | a_word)
    return beats


def run_host_verification(bitstream_path: str = "posit_mac_accel.bit", size: int = 2) -> None:
    vec_path = os.path.join(os.path.dirname(__file__), "..", "phase1_python", "vectors", "gemm_vectors.hex")
    a_mat, b_mat, c_exp = load_gemm_vectors(vec_path, size=size)
    beats = pack_systolic_stream(a_mat, b_mat, size=size)

    try:
        from pynq import Overlay, allocate
        import numpy as np
    except ImportError:
        print("PYNQ not installed (run this script on the target Zynq/PYNQ board).")
        print(f"Loaded {size}x{size} GEMM vectors ({len(beats)} systolic beats) from {vec_path}.")
        print("Golden C_exp[0]:", [f"0x{v:04x}" for v in c_exp[0]])
        return

    ol = Overlay(bitstream_path)
    accel = ol.axi_posit_accelerator_0
    dma = ol.axi_dma_0

    # Configure mode = 00 (Posit<16,1>), clear_acc = 1 -> 0
    accel.write(0x00, 0x02)
    accel.write(0x00, 0x00)

    in_buf = allocate(shape=(len(beats),), dtype=np.uint64)
    out_buf = allocate(shape=(size,), dtype=np.uint32)
    for idx, beat in enumerate(beats):
        in_buf[idx] = beat

    t0 = time.perf_counter()
    dma.sendchannel.transfer(in_buf)
    dma.recvchannel.transfer(out_buf)
    dma.sendchannel.wait()
    dma.recvchannel.wait()
    t1 = time.perf_counter()

    # Unpack and compare against golden C_exp
    pass_cnt, fail_cnt = 0, 0
    sq_err = 0.0
    for r in range(size):
        row_word = int(out_buf[r])
        for c in range(size):
            got = (row_word >> (c * 16)) & 0xFFFF
            exp = c_exp[r][c]
            if got == exp:
                pass_cnt += 1
            else:
                fail_cnt += 1
                print(f"MISMATCH C[{r}][{c}]: got=0x{got:04x} exp=0x{exp:04x}")
            sq_err += (posit_to_float(got, POSIT_16_1) - posit_to_float(exp, POSIT_16_1)) ** 2

    mse = sq_err / (size * size)
    status = "PASS" if fail_cnt == 0 else "FAIL"
    print(f"FPGA Verification {status}: {pass_cnt}/{size*size} exact matches | MSE={mse:.6e} | Time={(t1-t0)*1e6:.2f} us")


if __name__ == "__main__":
    run_host_verification()
