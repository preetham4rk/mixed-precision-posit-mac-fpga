"""
Phase 1: Mixed-Precision Posit DNN Quantization & Accuracy Evaluation.
Evaluates FP32 vs Posit<16,1>, Posit<8,1>, and Posit<8,0> on a small 2-layer DNN.
"""

import math
import random
from typing import List, Tuple
from posit import (
    POSIT_8_0,
    POSIT_8_1,
    POSIT_16_1,
    PositConfig,
    QuireAccumulator,
    float_to_posit,
    posit_to_float,
)


def quantize_matrix(mat: List[List[float]], cfg: PositConfig) -> List[List[int]]:
    return [[float_to_posit(v, cfg) for v in row] for row in mat]


def posit_matmul(
    a_q: List[List[int]],
    b_q: List[List[int]],
    cfg: PositConfig,
) -> List[List[int]]:
    rows = len(a_q)
    inner = len(a_q[0])
    cols = len(b_q[0])
    out = [[0] * cols for _ in range(rows)]
    for i in range(rows):
        for j in range(cols):
            q = QuireAccumulator(cfg)
            for k in range(inner):
                q.mac(a_q[i][k], b_q[k][j])
            out[i][j] = q.to_posit()
    return out


def relu_float(mat: List[List[float]]) -> List[List[float]]:
    return [[max(0.0, v) for v in row] for row in mat]


def fp32_matmul(a: List[List[float]], b: List[List[float]]) -> List[List[float]]:
    rows, inner, cols = len(a), len(a[0]), len(b[0])
    out = [[0.0] * cols for _ in range(rows)]
    for i in range(rows):
        for j in range(cols):
            s = 0.0
            for k in range(inner):
                s += a[i][k] * b[k][j]
            out[i][j] = s
    return out


def evaluate_mixed_precision(
    num_samples: int = 50,
    seed: int = 42,
) -> None:
    rng = random.Random(seed)
    in_dim, hid_dim, out_dim = 16, 16, 4

    w1 = [[rng.uniform(-0.5, 0.5) for _ in range(hid_dim)] for _ in range(in_dim)]
    w2 = [[rng.uniform(-0.5, 0.5) for _ in range(out_dim)] for _ in range(hid_dim)]

    configs: List[Tuple[str, PositConfig, PositConfig]] = [
        ("Posit<16,1> + Posit<16,1>", POSIT_16_1, POSIT_16_1),
        ("Posit<8,1>  + Posit<8,1>", POSIT_8_1, POSIT_8_1),
        ("Posit<8,0>  + Posit<8,0>", POSIT_8_0, POSIT_8_0),
        ("Mixed <16,1> -> <8,1>", POSIT_16_1, POSIT_8_1),
    ]

    inputs = [[rng.uniform(-1.0, 1.0) for _ in range(in_dim)] for _ in range(num_samples)]

    # FP32 baseline
    h1_fp = relu_float(fp32_matmul(inputs, w1))
    out_fp = fp32_matmul(h1_fp, w2)
    fp_preds = [max(range(out_dim), key=lambda c: row[c]) for row in out_fp]

    print(f"Evaluating {num_samples} samples on 2-layer DNN ({in_dim}->{hid_dim}->{out_dim}):")
    for name, cfg1, cfg2 in configs:
        x_q = quantize_matrix(inputs, cfg1)
        w1_q = quantize_matrix(w1, cfg1)
        h1_q = posit_matmul(x_q, w1_q, cfg1)
        h1_f = relu_float([[posit_to_float(v, cfg1) for v in row] for row in h1_q])

        h1_q2 = quantize_matrix(h1_f, cfg2)
        w2_q = quantize_matrix(w2, cfg2)
        out_q = posit_matmul(h1_q2, w2_q, cfg2)
        out_f = [[posit_to_float(v, cfg2) for v in row] for row in out_q]
        preds = [max(range(out_dim), key=lambda c: row[c]) for row in out_f]

        matches = sum(1 for a, b in zip(fp_preds, preds) if a == b)
        acc = 100.0 * matches / num_samples
        mse = sum(
            (out_fp[i][j] - out_f[i][j]) ** 2
            for i in range(num_samples)
            for j in range(out_dim)
        ) / (num_samples * out_dim)
        print(f"  {name:26s} | Top-1 Agreement: {acc:6.2f}% | MSE: {mse:.6f}")


if __name__ == "__main__":
    evaluate_mixed_precision()
