// Parameterized Posit Decoder
// Extracts sign, zero/NaR flags, scale (k * 2^es + exp), and normalized mantissa.
module posit_decoder #(
    parameter int NBITS = 16,
    parameter int ES    = 1,
    parameter int SCALE_W = 8,
    parameter int MANT_W  = NBITS // implicit 1 + fraction
) (
    input  logic [NBITS-1:0]         in_posit,
    output logic                     is_zero,
    output logic                     is_nar,
    output logic                     sign,
    output logic signed [SCALE_W-1:0] scale,
    output logic [MANT_W-1:0]        mantissa // 1.xxxxx
);

    logic [NBITS-1:0] mag;
    logic             reg_bit;
    logic [$clog2(NBITS):0] run_len;
    logic signed [SCALE_W-1:0] k_val;
    logic [NBITS-1:0] shifted;
    logic [ES-1:0]    exp_val;

    assign is_zero = (in_posit == '0);
    assign is_nar  = (in_posit == {1'b1, {(NBITS-1){1'b0}}});
    assign sign    = in_posit[NBITS-1];
    assign mag     = sign ? (~in_posit + 1'b1) : in_posit;
    assign reg_bit = mag[NBITS-2];

    // Leading Zero/One Detector for regime run-length
    always_comb begin
        run_len = '0;
        for (int i = NBITS - 2; i >= 0; i--) begin
            if (mag[i] == reg_bit)
                run_len = run_len + 1'b1;
            else
                break;
        end
    end

    assign k_val = reg_bit ? ($signed({1'b0, run_len}) - 1) : -$signed({1'b0, run_len});

    // Shift out regime + terminating bit to align exponent and fraction at MSB
    always_comb begin
        int shift_amt;
        shift_amt = run_len + 2; // sign + regime + terminating bit
        if (shift_amt >= NBITS)
            shifted = '0;
        else
            shifted = mag << shift_amt;
    end

    // Extract exponent
    generate
        if (ES > 0) begin : gen_es
            assign exp_val = shifted[NBITS-1 -: ES];
            assign scale   = (k_val <<< ES) + $signed({{(SCALE_W-ES){1'b0}}, exp_val});
            assign mantissa = {1'b1, shifted[NBITS-1-ES -: (MANT_W-1)]};
        end else begin : gen_no_es
            assign exp_val  = '0;
            assign scale    = k_val;
            assign mantissa = {1'b1, shifted[NBITS-1 -: (MANT_W-1)]};
        end
    endgenerate

endmodule
