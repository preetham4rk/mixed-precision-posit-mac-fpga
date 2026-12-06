"""
Bit-accurate Posit arithmetic model for Phase 1 Golden Reference.
Supports Posit<8,0>, Posit<8,1>, and Posit<16,1> with exact Quire accumulation.
"""

from dataclasses import dataclass
from typing import Tuple


@dataclass(frozen=True)
class PositConfig:
    nbits: int
    es: int

    @property
    def useed(self) -> int:
        return 1 << (1 << self.es)

    @property
    def mask(self) -> int:
        return (1 << self.nbits) - 1

    @property
    def sign_bit(self) -> int:
        return 1 << (self.nbits - 1)

    @property
    def nar(self) -> int:
        return self.sign_bit


POSIT_8_0 = PositConfig(8, 0)
POSIT_8_1 = PositConfig(8, 1)
POSIT_16_1 = PositConfig(16, 1)


def _twos_complement(val: int, nbits: int) -> int:
    return ((~val) + 1) & ((1 << nbits) - 1)


def decode_posit(raw: int, cfg: PositConfig) -> Tuple[bool, bool, bool, int, int, int]:
    """
    Decode a raw posit integer into (is_zero, is_nar, sign, scale, frac, frac_bits).
    Value = (-1)^sign * 2^scale * (1 + frac / 2^frac_bits)
    """
    raw &= cfg.mask
    if raw == 0:
        return True, False, False, 0, 0, 0
    if raw == cfg.nar:
        return False, True, False, 0, 0, 0

    sign = bool(raw & cfg.sign_bit)
    mag = _twos_complement(raw, cfg.nbits) if sign else raw

    # Regime bit is bit (nbits - 2)
    reg_bit = (mag >> (cfg.nbits - 2)) & 1
    run_len = 0
    idx = cfg.nbits - 2
    while idx >= 0 and ((mag >> idx) & 1) == reg_bit:
        run_len += 1
        idx -= 1

    k = (run_len - 1) if reg_bit == 1 else -run_len

    # Skip terminating bit if still within nbits
    if idx >= 0:
        idx -= 1

    # Extract exponent (up to cfg.es bits)
    exp = 0
    for e_i in range(cfg.es):
        exp <<= 1
        if idx >= 0:
            exp |= (mag >> idx) & 1
            idx -= 1

    # Remaining bits are fraction
    frac_bits = max(0, idx + 1)
    frac = mag & ((1 << frac_bits) - 1) if frac_bits > 0 else 0

    scale = (k << cfg.es) + exp
    return False, False, sign, scale, frac, frac_bits


def posit_to_float(raw: int, cfg: PositConfig) -> float:
    is_zero, is_nar, sign, scale, frac, frac_bits = decode_posit(raw, cfg)
    if is_zero:
        return 0.0
    if is_nar:
        return float("nan")
    mant = 1.0 + (frac / (1 << frac_bits) if frac_bits > 0 else 0.0)
    val = mant * (2.0 ** scale)
    return -val if sign else val


def encode_posit(is_zero: bool, is_nar: bool, sign: bool, scale: int, frac: int, frac_bits: int, cfg: PositConfig) -> int:
    """
    Encode (sign, scale, frac, frac_bits) into a raw posit with round-to-nearest-even.
    """
    if is_nar:
        return cfg.nar
    if is_zero:
        return 0

    # Normalize fraction so implicit 1 is at bit frac_bits
    # k = floor(scale / 2^es), exp = scale mod 2^es
    es_mask = (1 << cfg.es) - 1
    k = scale >> cfg.es
    exp = scale & es_mask

    # Build regime
    if k >= 0:
        reg_len = k + 1
        reg_val = ((1 << reg_len) - 1) << 1  # reg_len ones followed by 0
        total_reg_bits = reg_len + 1
    else:
        reg_len = -k
        reg_val = 1  # reg_len zeros followed by 1
        total_reg_bits = reg_len + 1

    # Assemble unsigned magnitude bits in a wide integer
    # Available payload bits after sign bit = cfg.nbits - 1
    avail = cfg.nbits - 1
    if total_reg_bits >= avail:
        # Saturate to maxpos or minpos
        mag = (1 << avail) - 1 if k >= 0 else 1
        return _twos_complement(mag, cfg.nbits) if sign else mag

    # Construct full bitstring: [regime (total_reg_bits)] [exp (cfg.es)] [frac (frac_bits)]
    rem_after_reg = avail - total_reg_bits
    exp_and_frac_bits = cfg.es + frac_bits
    combined = (exp << frac_bits) | frac

    if exp_and_frac_bits <= rem_after_reg:
        shift = rem_after_reg - exp_and_frac_bits
        mag = (reg_val << rem_after_reg) | (combined << shift)
    else:
        # Round to nearest even
        drop = exp_and_frac_bits - rem_after_reg
        truncated = combined >> drop
        rem = combined & ((1 << drop) - 1)
        half = 1 << (drop - 1)
        lsb = truncated & 1
        if rem > half or (rem == half and lsb == 1):
            truncated += 1
        mag = (reg_val << rem_after_reg) + truncated
        # Clamp to maxpos
        max_mag = (1 << avail) - 1
        if mag > max_mag:
            mag = max_mag

    if mag == 0:
        return 0
    return _twos_complement(mag, cfg.nbits) if sign else mag


def float_to_posit(val: float, cfg: PositConfig) -> int:
    import math
    if math.isnan(val) or math.isinf(val):
        return cfg.nar
    if val == 0.0:
        return 0
    sign = val < 0
    aval = abs(val)
    m, e = math.frexp(aval)  # aval = m * 2^e, m in [0.5, 1)
    # Convert to 1.f * 2^scale
    m *= 2.0
    scale = e - 1
    frac_bits = cfg.nbits + 4  # extra precision for rounding
    frac = int(round((m - 1.0) * (1 << frac_bits)))
    if frac >= (1 << frac_bits):
        frac -= (1 << frac_bits)
        scale += 1
    return encode_posit(False, False, sign, scale, frac, frac_bits, cfg)


def posit_mul(a: int, b: int, cfg: PositConfig) -> int:
    """Multiply two posits and round back to cfg."""
    za, na, sa, sca, fa, fba = decode_posit(a, cfg)
    zb, nb, sb, scb, fb, fbb = decode_posit(b, cfg)
    if na or nb:
        return cfg.nar
    if za or zb:
        return 0

    sign = sa ^ sb
    ma = (1 << fba) | fa
    mb = (1 << fbb) | fb
    prod = ma * mb
    prod_bits = fba + fbb
    scale = sca + scb

    # Normalize product: implicit 1 is at prod_bits or prod_bits + 1
    if prod >= (1 << (prod_bits + 1)):
        scale += 1
        prod_bits += 1
    frac = prod & ((1 << prod_bits) - 1)
    return encode_posit(False, False, sign, scale, frac, prod_bits, cfg)


class QuireAccumulator:
    """
    Exact Quire accumulator for Posit MAC: acc += a * b
    Uses integer fixed-point representation to avoid intermediate rounding.
    """
    def __init__(self, cfg: PositConfig, frac_bits: int = 64):
        self.cfg = cfg
        self.frac_bits = frac_bits
        self.acc = 0
        self.nar = False

    def reset(self) -> None:
        self.acc = 0
        self.nar = False

    def mac(self, a: int, b: int) -> None:
        if self.nar:
            return
        za, na, sa, sca, fa, fba = decode_posit(a, self.cfg)
        zb, nb, sb, scb, fb, fbb = decode_posit(b, self.cfg)
        if na or nb:
            self.nar = True
            return
        if za or zb:
            return

        sign = sa ^ sb
        ma = (1 << fba) | fa
        mb = (1 << fbb) | fb
        prod = ma * mb
        scale = sca + scb
        shift = self.frac_bits + scale - (fba + fbb)
        if shift >= 0:
            term = prod << shift
        else:
            term = prod >> (-shift)
        self.acc += (-term if sign else term)

    def to_posit(self) -> int:
        if self.nar:
            return self.cfg.nar
        if self.acc == 0:
            return 0
        sign = self.acc < 0
        mag = abs(self.acc)
        msb = mag.bit_length() - 1
        scale = msb - self.frac_bits
        frac = mag & ((1 << msb) - 1)
        return encode_posit(False, False, sign, scale, frac, msb, self.cfg)
