`timescale 1ns/1ps

module tb_posit_systolic_array;
    localparam int ROWS = 4;
    localparam int COLS = 4;

    logic clk = 0;
    logic rst_n, clear_acc, en;
    logic [1:0] mode;
    logic [ROWS-1:0][15:0] a_west;
    logic [COLS-1:0][15:0] b_north;
    logic [ROWS-1:0][COLS-1:0][15:0] c_out;

    always #5 clk = ~clk;

    posit_systolic_array #(.ROWS(ROWS), .COLS(COLS)) dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .clear_acc (clear_acc),
        .en        (en),
        .mode      (mode),
        .a_west    (a_west),
        .b_north   (b_north),
        .c_out     (c_out)
    );

    logic [15:0] A [0:ROWS-1][0:COLS-1];
    logic [15:0] B [0:ROWS-1][0:COLS-1];
    logic [15:0] C_exp [0:ROWS-1][0:COLS-1];

    integer fd, rc;
    int pass_cnt = 0, fail_cnt = 0;

    initial begin
        rst_n     = 0;
        clear_acc = 0;
        en        = 0;
        mode      = 2'b00;
        a_west    = '0;
        b_north   = '0;
        #20;
        rst_n = 1;

        fd = $fopen("../../phase1_python/vectors/gemm_vectors.hex", "r");
        if (fd == 0) begin
            $display("ERROR: Could not open gemm_vectors.hex. Run phase1_python/gen_test_vectors.py first.");
            $finish;
        end

        for (int i = 0; i < ROWS; i++)
            rc = $fscanf(fd, "%h %h %h %h\n", A[i][0], A[i][1], A[i][2], A[i][3]);
        for (int i = 0; i < ROWS; i++)
            rc = $fscanf(fd, "%h %h %h %h\n", B[i][0], B[i][1], B[i][2], B[i][3]);
        for (int i = 0; i < ROWS; i++)
            rc = $fscanf(fd, "%h %h %h %h\n", C_exp[i][0], C_exp[i][1], C_exp[i][2], C_exp[i][3]);
        $fclose(fd);

        // Clear accumulators
        @(negedge clk);
        clear_acc = 1;
        @(posedge clk);
        @(negedge clk);
        clear_acc = 0;

        // Skewed systolic feeding: 2*ROWS + COLS - 1 cycles
        for (int t = 0; t < (3 * ROWS); t++) begin
            @(negedge clk);
            en = 1;
            for (int r = 0; r < ROWS; r++) begin
                int k_a = t - r;
                a_west[r] = (k_a >= 0 && k_a < COLS) ? A[r][k_a] : 16'h0000;
            end
            for (int c = 0; c < COLS; c++) begin
                int k_b = t - c;
                b_north[c] = (k_b >= 0 && k_b < ROWS) ? B[k_b][c] : 16'h0000;
            end
            @(posedge clk);
        end

        @(negedge clk);
        en = 0;
        #10;

        for (int r = 0; r < ROWS; r++) begin
            for (int c = 0; c < COLS; c++) begin
                if (c_out[r][c] === C_exp[r][c]) begin
                    pass_cnt++;
                end else begin
                    $display("MISMATCH C[%0d][%0d]: got=%h exp=%h", r, c, c_out[r][c], C_exp[r][c]);
                    fail_cnt++;
                end
            end
        end

        $display("Systolic Array GEMM Testbench: %0d PASSED, %0d FAILED", pass_cnt, fail_cnt);
        $finish;
    end
endmodule
