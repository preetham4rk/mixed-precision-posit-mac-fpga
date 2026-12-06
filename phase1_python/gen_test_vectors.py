"""
Phase 1: Generate golden .hex test vectors for Phase 2 (PE) and Phase 3 (Systolic Array).
Format for pe_vectors.hex:
  Each line: <mode:1hex>_<a_16bit:4hex>_<b_16bit:4hex>_<expected_16bit:4hex>
  mode 0: 1x Posit<16,1> MAC
  mode 1: 2x Posit<8,1> packed MAC (high byte + low byte)
  mode 2: 2x Posit<8,0> packed MAC (high byte + low byte)
"""

import os
import random
from posit import (
    POSIT_8_0,
    POSIT_8_1,
    POSIT_16_1,
    QuireAccumulator,
    float_to_posit,
)


def gen_pe_vectors(out_path: str, num_cases: int = 32, seed: int = 123) -> None:
    rng = random.Random(seed)
    lines = []

    # Mode 0: Posit<16,1>
    q16 = QuireAccumulator(POSIT_16_1)
    for _ in range(num_cases):
        a = float_to_posit(rng.uniform(-4.0, 4.0), POSIT_16_1)
        b = float_to_posit(rng.uniform(-4.0, 4.0), POSIT_16_1)
        q16.mac(a, b)
        exp = q16.to_posit()
        lines.append(f"0_{a:04x}_{b:04x}_{exp:04x}")

    # Mode 1: 2x Posit<8,1>
    q8_1_hi = QuireAccumulator(POSIT_8_1)
    q8_1_lo = QuireAccumulator(POSIT_8_1)
    for _ in range(num_cases):
        a_hi = float_to_posit(rng.uniform(-2.0, 2.0), POSIT_8_1)
        a_lo = float_to_posit(rng.uniform(-2.0, 2.0), POSIT_8_1)
        b_hi = float_to_posit(rng.uniform(-2.0, 2.0), POSIT_8_1)
        b_lo = float_to_posit(rng.uniform(-2.0, 2.0), POSIT_8_1)
        q8_1_hi.mac(a_hi, b_hi)
        q8_1_lo.mac(a_lo, b_lo)
        a_pack = (a_hi << 8) | a_lo
        b_pack = (b_hi << 8) | b_lo
        exp_pack = (q8_1_hi.to_posit() << 8) | q8_1_lo.to_posit()
        lines.append(f"1_{a_pack:04x}_{b_pack:04x}_{exp_pack:04x}")

    # Mode 2: 2x Posit<8,0>
    q8_0_hi = QuireAccumulator(POSIT_8_0)
    q8_0_lo = QuireAccumulator(POSIT_8_0)
    for _ in range(num_cases):
        a_hi = float_to_posit(rng.uniform(-2.0, 2.0), POSIT_8_0)
        a_lo = float_to_posit(rng.uniform(-2.0, 2.0), POSIT_8_0)
        b_hi = float_to_posit(rng.uniform(-2.0, 2.0), POSIT_8_0)
        b_lo = float_to_posit(rng.uniform(-2.0, 2.0), POSIT_8_0)
        q8_0_hi.mac(a_hi, b_hi)
        q8_0_lo.mac(a_lo, b_lo)
        a_pack = (a_hi << 8) | a_lo
        b_pack = (b_hi << 8) | b_lo
        exp_pack = (q8_0_hi.to_posit() << 8) | q8_0_lo.to_posit()
        lines.append(f"2_{a_pack:04x}_{b_pack:04x}_{exp_pack:04x}")

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"Wrote {len(lines)} PE test vectors to {out_path}")


def gen_gemm_vectors(out_path: str, size: int = 4, seed: int = 456) -> None:
    """Generate 4x4 GEMM golden vectors for Posit<16,1>."""
    rng = random.Random(seed)
    a_mat = [[float_to_posit(rng.uniform(-2.0, 2.0), POSIT_16_1) for _ in range(size)] for _ in range(size)]
    b_mat = [[float_to_posit(rng.uniform(-2.0, 2.0), POSIT_16_1) for _ in range(size)] for _ in range(size)]
    c_mat = [[0] * size for _ in range(size)]

    for i in range(size):
        for j in range(size):
            q = QuireAccumulator(POSIT_16_1)
            for k in range(size):
                q.mac(a_mat[i][k], b_mat[k][j])
            c_mat[i][j] = q.to_posit()

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w") as f:
        for row in a_mat:
            f.write(" ".join(f"{v:04x}" for v in row) + "\n")
        for row in b_mat:
            f.write(" ".join(f"{v:04x}" for v in row) + "\n")
        for row in c_mat:
            f.write(" ".join(f"{v:04x}" for v in row) + "\n")
    print(f"Wrote {size}x{size} GEMM vectors to {out_path}")


if __name__ == "__main__":
    base = os.path.dirname(os.path.abspath(__file__))
    gen_pe_vectors(os.path.join(base, "vectors", "pe_vectors.hex"))
    gen_gemm_vectors(os.path.join(base, "vectors", "gemm_vectors.hex"))
