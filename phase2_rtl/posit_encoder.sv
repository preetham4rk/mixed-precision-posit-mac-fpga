// Parameterized Pipelined Posit Encoder (2-Stage)
// Stage 1: Regime/Exponent/Fraction payload assembly (registered)
// Stage 2: Round-to-nearest-even & 2's complement
module posit_encoder #(
    parameter int NBITS   = 16,
    parameter int ES      = 1,
    parameter int SCALE_W = 8,
    parameter int FRAC_W  = 16
) (
    input  logic                     clk,
    input  logic                     rst_n,
    input  logic                     is_zero,
    input  logic                     is_nar,
    input  logic                     sign,
    input  logic signed [SCALE_W-1:0] scale,
    input  logic [FRAC_W-1:0]        frac,     // fractional bits (without implicit 1)
    output logic [NBITS-1:0]         out_posit
);

    logic signed [SCALE_W-1:0] k_val;
    logic [ES > 0 ? ES-1 : 0 : 0] exp_val;
    logic [2*NBITS-1:0] payload_comb;
    logic               sat_max_comb, sat_min_comb;

    always_comb begin
        payload_comb = '0;
        sat_max_comb = 1'b0;
        sat_min_comb = 1'b0;

        if (ES > 0) begin
            k_val   = scale >>> ES;
            exp_val = scale[ES-1:0];
        end else begin
            k_val   = scale;
            exp_val = '0;
        end

        if (!is_nar && !is_zero) begin
            if (k_val >= 0) begin
                int reg_ones;
                reg_ones = k_val + 1;
                if (reg_ones >= NBITS - 1) begin
                    sat_max_comb = 1'b1;
                end else begin
                    for (int i = 0; i < NBITS - 1; i++) begin
                        if (i < reg_ones)
                            payload_comb[2*NBITS-1-i] = 1'b1;
                    end
                    payload_comb[2*NBITS-1-reg_ones] = 1'b0;
                    if (ES > 0)
                        payload_comb[2*NBITS-2-reg_ones -: ES] = exp_val;
                    payload_comb[2*NBITS-2-reg_ones-ES -: FRAC_W] = frac;
                end
            end else begin
                int reg_zeros;
                reg_zeros = -k_val;
                if (reg_zeros >= NBITS - 1) begin
                    sat_min_comb = 1'b1;
                end else begin
                    payload_comb[2*NBITS-1-reg_zeros] = 1'b1;
                    if (ES > 0)
                        payload_comb[2*NBITS-2-reg_zeros -: ES] = exp_val;
                    payload_comb[2*NBITS-2-reg_zeros-ES -: FRAC_W] = frac;
                end
            end
        end
    end

    // Pipeline Register between Payload Assembly and Rounding/2's-Complement
    logic               r_zero, r_nar, r_sign, r_sat_max, r_sat_min;
    logic [2*NBITS-1:0] r_payload;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_zero    <= 1'b1;
            r_nar     <= 1'b0;
            r_sign    <= 1'b0;
            r_sat_max <= 1'b0;
            r_sat_min <= 1'b0;
            r_payload <= '0;
        end else begin
            r_zero    <= is_zero;
            r_nar     <= is_nar;
            r_sign    <= sign;
            r_sat_max <= sat_max_comb;
            r_sat_min <= sat_min_comb;
            r_payload <= payload_comb;
        end
    end

    // Stage 2: Round-to-nearest-even & 2's Complement
    logic [NBITS-2:0] mag_out;
    logic             round_bit, sticky_bit, lsb_bit;

    always_comb begin
        if (r_nar) begin
            out_posit = {1'b1, {(NBITS-1){1'b0}}};
        end else if (r_zero) begin
            out_posit = '0;
        end else begin
            if (r_sat_max) begin
                mag_out = {(NBITS-1){1'b1}};
            end else if (r_sat_min) begin
                mag_out = {{(NBITS-2){1'b0}}, 1'b1};
            end else begin
                mag_out    = r_payload[2*NBITS-1 -: (NBITS-1)];
                round_bit  = r_payload[2*NBITS-NBITS];
                sticky_bit = |r_payload[2*NBITS-NBITS-1:0];
                lsb_bit    = mag_out[0];
                if (round_bit && (sticky_bit || lsb_bit) && (mag_out != {(NBITS-1){1'b1}}))
                    mag_out = mag_out + 1'b1;
            end

            if (mag_out == '0)
                out_posit = '0;
            else
                out_posit = r_sign ? (~{1'b0, mag_out} + 1'b1) : {1'b0, mag_out};
        end
    end

endmodule
