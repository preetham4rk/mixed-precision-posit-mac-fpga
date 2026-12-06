// Configurable Mixed-Precision Posit MAC / Quire Processing Element (PE)
// 5-Stage Pipeline for 100 MHz+ Timing Closure on Artix-7 / Zynq-7000:
//   Stage 1: Decode (16,1 | 8,1 | 8,0)
//   Stage 2: Shared 8x8 Sub-Multipliers (DSP48E1-inferred)
//   Stage 3: Barrel Shift & Quire Accumulation
//   Stage 4: Quire Abs & Leading-One Detection (LOD)
//   Stage 5: Normalization Shift & Posit Encoding
//
// mode = 2'b00: 1x Posit<16,1> MAC
// mode = 2'b01: 2x Posit<8,1>  packed MAC (high byte + low byte)
// mode = 2'b10: 2x Posit<8,0>  packed MAC (high byte + low byte)
module posit_mac_pe #(
    parameter int QUIRE_W    = 64,
    parameter int QUIRE_FRAC = 32
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear_acc,
    input  logic        en,
    input  logic [1:0]  mode,
    input  logic [15:0] a_in,
    input  logic [15:0] b_in,
    output logic [15:0] result_out
);

    // -------------------------------------------------------------------------
    // Stage 1: Combinational Decoders (16,1 | 8,1 | 8,0)
    // -------------------------------------------------------------------------
    logic a16_z, a16_n, a16_s, b16_z, b16_n, b16_s;
    logic signed [7:0] a16_sc, b16_sc;
    logic [15:0] a16_m, b16_m;
    posit_decoder #(.NBITS(16), .ES(1), .SCALE_W(8), .MANT_W(16)) u_dec_a16 (
        .in_posit(a_in), .is_zero(a16_z), .is_nar(a16_n), .sign(a16_s), .scale(a16_sc), .mantissa(a16_m)
    );
    posit_decoder #(.NBITS(16), .ES(1), .SCALE_W(8), .MANT_W(16)) u_dec_b16 (
        .in_posit(b_in), .is_zero(b16_z), .is_nar(b16_n), .sign(b16_s), .scale(b16_sc), .mantissa(b16_m)
    );

    logic a81h_z, a81h_n, a81h_s, b81h_z, b81h_n, b81h_s;
    logic signed [7:0] a81h_sc, b81h_sc;
    logic [7:0] a81h_m, b81h_m;
    posit_decoder #(.NBITS(8), .ES(1), .SCALE_W(8), .MANT_W(8)) u_dec_a81h (
        .in_posit(a_in[15:8]), .is_zero(a81h_z), .is_nar(a81h_n), .sign(a81h_s), .scale(a81h_sc), .mantissa(a81h_m)
    );
    posit_decoder #(.NBITS(8), .ES(1), .SCALE_W(8), .MANT_W(8)) u_dec_b81h (
        .in_posit(b_in[15:8]), .is_zero(b81h_z), .is_nar(b81h_n), .sign(b81h_s), .scale(b81h_sc), .mantissa(b81h_m)
    );

    logic a81l_z, a81l_n, a81l_s, b81l_z, b81l_n, b81l_s;
    logic signed [7:0] a81l_sc, b81l_sc;
    logic [7:0] a81l_m, b81l_m;
    posit_decoder #(.NBITS(8), .ES(1), .SCALE_W(8), .MANT_W(8)) u_dec_a81l (
        .in_posit(a_in[7:0]), .is_zero(a81l_z), .is_nar(a81l_n), .sign(a81l_s), .scale(a81l_sc), .mantissa(a81l_m)
    );
    posit_decoder #(.NBITS(8), .ES(1), .SCALE_W(8), .MANT_W(8)) u_dec_b81l (
        .in_posit(b_in[7:0]), .is_zero(b81l_z), .is_nar(b81l_n), .sign(b81l_s), .scale(b81l_sc), .mantissa(b81l_m)
    );

    logic a80h_z, a80h_n, a80h_s, b80h_z, b80h_n, b80h_s;
    logic signed [7:0] a80h_sc, b80h_sc;
    logic [7:0] a80h_m, b80h_m;
    posit_decoder #(.NBITS(8), .ES(0), .SCALE_W(8), .MANT_W(8)) u_dec_a80h (
        .in_posit(a_in[15:8]), .is_zero(a80h_z), .is_nar(a80h_n), .sign(a80h_s), .scale(a80h_sc), .mantissa(a80h_m)
    );
    posit_decoder #(.NBITS(8), .ES(0), .SCALE_W(8), .MANT_W(8)) u_dec_b80h (
        .in_posit(b_in[15:8]), .is_zero(b80h_z), .is_nar(b80h_n), .sign(b80h_s), .scale(b80h_sc), .mantissa(b80h_m)
    );

    logic a80l_z, a80l_n, a80l_s, b80l_z, b80l_n, b80l_s;
    logic signed [7:0] a80l_sc, b80l_sc;
    logic [7:0] a80l_m, b80l_m;
    posit_decoder #(.NBITS(8), .ES(0), .SCALE_W(8), .MANT_W(8)) u_dec_a80l (
        .in_posit(a_in[7:0]), .is_zero(a80l_z), .is_nar(a80l_n), .sign(a80l_s), .scale(a80l_sc), .mantissa(a80l_m)
    );
    posit_decoder #(.NBITS(8), .ES(0), .SCALE_W(8), .MANT_W(8)) u_dec_b80l (
        .in_posit(b_in[7:0]), .is_zero(b80l_z), .is_nar(b80l_n), .sign(b80l_s), .scale(b80l_sc), .mantissa(b80l_m)
    );

    logic        s1_en, s1_clear;
    logic [1:0]  s1_mode;
    logic [15:0] s1_a_m, s1_b_m;
    logic        s1_hi_z, s1_hi_n, s1_hi_s, s1_lo_z, s1_lo_n, s1_lo_s;
    logic signed [7:0] s1_hi_sc, s1_lo_sc;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_en <= 1'b0; s1_clear <= 1'b0; s1_mode <= 2'b00;
            s1_a_m <= '0; s1_b_m <= '0;
            s1_hi_z <= 1'b0; s1_hi_n <= 1'b0; s1_hi_s <= 1'b0; s1_hi_sc <= '0;
            s1_lo_z <= 1'b0; s1_lo_n <= 1'b0; s1_lo_s <= 1'b0; s1_lo_sc <= '0;
        end else begin
            s1_en <= en; s1_clear <= clear_acc; s1_mode <= mode;
            if (mode == 2'b00) begin
                s1_a_m <= a16_m; s1_b_m <= b16_m;
                s1_hi_z <= a16_z || b16_z; s1_hi_n <= a16_n || b16_n; s1_hi_s <= a16_s ^ b16_s; s1_hi_sc <= a16_sc + b16_sc;
                s1_lo_z <= 1'b1; s1_lo_n <= 1'b0; s1_lo_s <= 1'b0; s1_lo_sc <= '0;
            end else if (mode == 2'b01) begin
                s1_a_m <= {a81h_m, a81l_m}; s1_b_m <= {b81h_m, b81l_m};
                s1_hi_z <= a81h_z || b81h_z; s1_hi_n <= a81h_n || b81h_n; s1_hi_s <= a81h_s ^ b81h_s; s1_hi_sc <= a81h_sc + b81h_sc;
                s1_lo_z <= a81l_z || b81l_z; s1_lo_n <= a81l_n || b81l_n; s1_lo_s <= a81l_s ^ b81l_s; s1_lo_sc <= a81l_sc + b81l_sc;
            end else begin
                s1_a_m <= {a80h_m, a80l_m}; s1_b_m <= {b80h_m, b80l_m};
                s1_hi_z <= a80h_z || b80h_z; s1_hi_n <= a80h_n || b80h_n; s1_hi_s <= a80h_s ^ b80h_s; s1_hi_sc <= a80h_sc + b80h_sc;
                s1_lo_z <= a80l_z || b80l_z; s1_lo_n <= a80l_n || b80l_n; s1_lo_s <= a80l_s ^ b80l_s; s1_lo_sc <= a80l_sc + b80l_sc;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Stage 2: Shared 8x8 Sub-Multipliers (DSP48E1-inferred)
    // -------------------------------------------------------------------------
    (* use_dsp = "yes" *) logic [15:0] s2_p_hh, s2_p_hl, s2_p_lh, s2_p_ll;
    logic        s2_en, s2_clear;
    logic [1:0]  s2_mode;
    logic        s2_hi_z, s2_hi_n, s2_hi_s, s2_lo_z, s2_lo_n, s2_lo_s;
    logic signed [7:0] s2_hi_sc, s2_lo_sc;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_en <= 1'b0; s2_clear <= 1'b0; s2_mode <= 2'b00;
            s2_p_hh <= '0; s2_p_hl <= '0; s2_p_lh <= '0; s2_p_ll <= '0;
            s2_hi_z <= 1'b0; s2_hi_n <= 1'b0; s2_hi_s <= 1'b0; s2_hi_sc <= '0;
            s2_lo_z <= 1'b0; s2_lo_n <= 1'b0; s2_lo_s <= 1'b0; s2_lo_sc <= '0;
        end else begin
            s2_en <= s1_en; s2_clear <= s1_clear; s2_mode <= s1_mode;
            s2_p_hh <= s1_a_m[15:8] * s1_b_m[15:8];
            s2_p_hl <= s1_a_m[15:8] * s1_b_m[7:0];
            s2_p_lh <= s1_a_m[7:0]  * s1_b_m[15:8];
            s2_p_ll <= s1_a_m[7:0]  * s1_b_m[7:0];
            s2_hi_z <= s1_hi_z; s2_hi_n <= s1_hi_n; s2_hi_s <= s1_hi_s; s2_hi_sc <= s1_hi_sc;
            s2_lo_z <= s1_lo_z; s2_lo_n <= s1_lo_n; s2_lo_s <= s1_lo_s; s2_lo_sc <= s1_lo_sc;
        end
    end

    // -------------------------------------------------------------------------
    // Stage 3: Barrel Shift & Quire Accumulation
    // -------------------------------------------------------------------------
    logic [31:0] prod_16;
    assign prod_16 = ({s2_p_hh, 16'b0}) + ({8'b0, s2_p_hl, 8'b0}) + ({8'b0, s2_p_lh, 8'b0}) + ({16'b0, s2_p_ll});

    logic signed [QUIRE_W-1:0] quire_hi, quire_lo;
    logic                      nar_hi, nar_lo;
    logic [1:0]                s3_mode;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            quire_hi <= '0; quire_lo <= '0;
            nar_hi <= 1'b0; nar_lo <= 1'b0; s3_mode <= 2'b00;
        end else if (s2_clear) begin
            quire_hi <= '0; quire_lo <= '0;
            nar_hi <= 1'b0; nar_lo <= 1'b0; s3_mode <= s2_mode;
        end else if (s2_en) begin
            s3_mode <= s2_mode;
            if (s2_mode == 2'b00) begin
                if (s2_hi_n) nar_hi <= 1'b1;
                else if (!s2_hi_z) begin
                    int sh;
                    logic signed [QUIRE_W-1:0] term;
                    sh   = QUIRE_FRAC + s2_hi_sc - 30;
                    term = (sh >= 0) ? ($signed({{(QUIRE_W-32){1'b0}}, prod_16}) <<< sh)
                                     : ($signed({{(QUIRE_W-32){1'b0}}, prod_16}) >>> (-sh));
                    quire_hi <= quire_hi + (s2_hi_s ? -term : term);
                end
            end else begin
                if (s2_hi_n) nar_hi <= 1'b1;
                else if (!s2_hi_z) begin
                    int sh_h;
                    logic signed [QUIRE_W-1:0] term_h;
                    sh_h   = QUIRE_FRAC + s2_hi_sc - 14;
                    term_h = (sh_h >= 0) ? ($signed({{(QUIRE_W-16){1'b0}}, s2_p_hh}) <<< sh_h)
                                         : ($signed({{(QUIRE_W-16){1'b0}}, s2_p_hh}) >>> (-sh_h));
                    quire_hi <= quire_hi + (s2_hi_s ? -term_h : term_h);
                end

                if (s2_lo_n) nar_lo <= 1'b1;
                else if (!s2_lo_z) begin
                    int sh_l;
                    logic signed [QUIRE_W-1:0] term_l;
                    sh_l   = QUIRE_FRAC + s2_lo_sc - 14;
                    term_l = (sh_l >= 0) ? ($signed({{(QUIRE_W-16){1'b0}}, s2_p_ll}) <<< sh_l)
                                         : ($signed({{(QUIRE_W-16){1'b0}}, s2_p_ll}) >>> (-sh_l));
                    quire_lo <= quire_lo + (s2_lo_s ? -term_l : term_l);
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Stage 4: Quire Abs & Leading-One Detection (LOD)
    // -------------------------------------------------------------------------
    logic s4_qhi_zero, s4_qhi_sign, s4_nar_hi;
    logic s4_qlo_zero, s4_qlo_sign, s4_nar_lo;
    logic [QUIRE_W-1:0] s4_mag_hi, s4_mag_lo;
    logic [5:0] s4_msb_hi, s4_msb_lo;
    logic [1:0] s4_mode;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s4_qhi_zero <= 1'b1; s4_qhi_sign <= 1'b0; s4_nar_hi <= 1'b0;
            s4_qlo_zero <= 1'b1; s4_qlo_sign <= 1'b0; s4_nar_lo <= 1'b0;
            s4_mag_hi <= '0; s4_mag_lo <= '0;
            s4_msb_hi <= '0; s4_msb_lo <= '0; s4_mode <= 2'b00;
        end else begin
            logic [QUIRE_W-1:0] m_hi, m_lo;
            logic [5:0] msb_h, msb_l;
            s4_qhi_zero <= (quire_hi == '0);
            s4_qhi_sign <= quire_hi[QUIRE_W-1];
            s4_nar_hi   <= nar_hi;
            m_hi        = quire_hi[QUIRE_W-1] ? (~quire_hi + 1'b1) : quire_hi;
            s4_mag_hi   <= m_hi;
            msb_h       = 6'd0;
            for (int i = QUIRE_W - 1; i >= 0; i--) begin
                if (m_hi[i]) begin msb_h = i[5:0]; break; end
            end
            s4_msb_hi <= msb_h;

            s4_qlo_zero <= (quire_lo == '0);
            s4_qlo_sign <= quire_lo[QUIRE_W-1];
            s4_nar_lo   <= nar_lo;
            m_lo        = quire_lo[QUIRE_W-1] ? (~quire_lo + 1'b1) : quire_lo;
            s4_mag_lo   <= m_lo;
            msb_l       = 6'd0;
            for (int i = QUIRE_W - 1; i >= 0; i--) begin
                if (m_lo[i]) begin msb_l = i[5:0]; break; end
            end
            s4_msb_lo <= msb_l;
            s4_mode   <= s3_mode;
        end
    end

    // -------------------------------------------------------------------------
    // Stage 5: Normalization Shift (Registered) -> Stage 6: Posit Encoding
    // -------------------------------------------------------------------------
    logic s5_qhi_zero, s5_qhi_sign, s5_nar_hi;
    logic s5_qlo_zero, s5_qlo_sign, s5_nar_lo;
    logic signed [7:0] s5_qhi_scale, s5_qlo_scale;
    logic [15:0] s5_qhi_frac;
    logic [7:0]  s5_qlo_frac;
    logic [1:0]  s5_mode;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s5_qhi_zero <= 1'b1; s5_qhi_sign <= 1'b0; s5_nar_hi <= 1'b0;
            s5_qlo_zero <= 1'b1; s5_qlo_sign <= 1'b0; s5_nar_lo <= 1'b0;
            s5_qhi_scale <= '0; s5_qlo_scale <= '0;
            s5_qhi_frac <= '0; s5_qlo_frac <= '0; s5_mode <= 2'b00;
        end else begin
            s5_qhi_zero  <= s4_qhi_zero; s5_qhi_sign <= s4_qhi_sign; s5_nar_hi <= s4_nar_hi;
            s5_qlo_zero  <= s4_qlo_zero; s5_qlo_sign <= s4_qlo_sign; s5_nar_lo <= s4_nar_lo;
            s5_qhi_scale <= $signed({2'b0, s4_msb_hi}) - QUIRE_FRAC;
            s5_qhi_frac  <= (s4_msb_hi >= 6'd16) ? s4_mag_hi[s4_msb_hi-1 -: 16] : (s4_mag_hi << (6'd16 - s4_msb_hi));
            s5_qlo_scale <= $signed({2'b0, s4_msb_lo}) - QUIRE_FRAC;
            s5_qlo_frac  <= (s4_msb_lo >= 6'd8)  ? s4_mag_lo[s4_msb_lo-1 -: 8]  : (s4_mag_lo << (6'd8 - s4_msb_lo));
            s5_mode      <= s4_mode;
        end
    end

    logic [15:0] out_p16;
    logic [7:0]  out_p81_hi, out_p81_lo, out_p80_hi, out_p80_lo;

    posit_encoder #(.NBITS(16), .ES(1), .SCALE_W(8), .FRAC_W(16)) u_enc_16 (
        .clk(clk), .rst_n(rst_n), .is_zero(s5_qhi_zero), .is_nar(s5_nar_hi), .sign(s5_qhi_sign), .scale(s5_qhi_scale), .frac(s5_qhi_frac), .out_posit(out_p16)
    );
    posit_encoder #(.NBITS(8), .ES(1), .SCALE_W(8), .FRAC_W(8)) u_enc_81h (
        .clk(clk), .rst_n(rst_n), .is_zero(s5_qhi_zero), .is_nar(s5_nar_hi), .sign(s5_qhi_sign), .scale(s5_qhi_scale), .frac(s5_qhi_frac[15:8]), .out_posit(out_p81_hi)
    );
    posit_encoder #(.NBITS(8), .ES(1), .SCALE_W(8), .FRAC_W(8)) u_enc_81l (
        .clk(clk), .rst_n(rst_n), .is_zero(s5_qlo_zero), .is_nar(s5_nar_lo), .sign(s5_qlo_sign), .scale(s5_qlo_scale), .frac(s5_qlo_frac), .out_posit(out_p81_lo)
    );
    posit_encoder #(.NBITS(8), .ES(0), .SCALE_W(8), .FRAC_W(8)) u_enc_80h (
        .clk(clk), .rst_n(rst_n), .is_zero(s5_qhi_zero), .is_nar(s5_nar_hi), .sign(s5_qhi_sign), .scale(s5_qhi_scale), .frac(s5_qhi_frac[15:8]), .out_posit(out_p80_hi)
    );
    posit_encoder #(.NBITS(8), .ES(0), .SCALE_W(8), .FRAC_W(8)) u_enc_80l (
        .clk(clk), .rst_n(rst_n), .is_zero(s5_qlo_zero), .is_nar(s5_nar_lo), .sign(s5_qlo_sign), .scale(s5_qlo_scale), .frac(s5_qlo_frac), .out_posit(out_p80_lo)
    );

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            result_out <= 16'h0000;
        end else begin
            case (s5_mode)
                2'b00:   result_out <= out_p16;
                2'b01:   result_out <= {out_p81_hi, out_p81_lo};
                default: result_out <= {out_p80_hi, out_p80_lo};
            endcase
        end
    end

endmodule
