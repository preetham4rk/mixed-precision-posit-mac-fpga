`timescale 1ns/1ps

module tb_posit_mac_pe;
    logic        clk = 0;
    logic        rst_n;
    logic        clear_acc;
    logic        en;
    logic [1:0]  mode;
    logic [15:0] a_in, b_in;
    logic [15:0] result_out;

    always #5 clk = ~clk;

    posit_mac_pe dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .clear_acc  (clear_acc),
        .en         (en),
        .mode       (mode),
        .a_in       (a_in),
        .b_in       (b_in),
        .result_out (result_out)
    );

    integer fd, rc;
    int     v_mode, prev_mode;
    logic [15:0] v_a, v_b, v_exp;
    int     pass_cnt = 0, fail_cnt = 0;

    initial begin
        rst_n     = 0;
        clear_acc = 0;
        en        = 0;
        mode      = 2'b00;
        a_in      = 16'h0000;
        b_in      = 16'h0000;
        #20;
        rst_n = 1;
        prev_mode = -1;

        fd = $fopen("../../phase1_python/vectors/pe_vectors.hex", "r");
        if (fd == 0) begin
            $display("ERROR: Could not open pe_vectors.hex. Run phase1_python/gen_test_vectors.py first.");
            $finish;
        end

        while (!$feof(fd)) begin
            rc = $fscanf(fd, "%h_%h_%h_%h\n", v_mode, v_a, v_b, v_exp);
            if (rc == 4) begin
                if (v_mode != prev_mode) begin
                    @(negedge clk);
                    clear_acc = 1;
                    en        = 0;
                    @(posedge clk);
                    @(negedge clk);
                    clear_acc = 0;
                    prev_mode = v_mode;
                end

                @(negedge clk);
                mode = v_mode[1:0];
                a_in = v_a;
                b_in = v_b;
                en   = 1;
                @(posedge clk);
                #1;
                if (result_out === v_exp) begin
                    pass_cnt++;
                end else begin
                    $display("MISMATCH mode=%0d a=%h b=%h got=%h exp=%h", v_mode, v_a, v_b, result_out, v_exp);
                    fail_cnt++;
                end
            end
        end
        $fclose(fd);

        $display("PE Testbench Complete: %0d PASSED, %0d FAILED", pass_cnt, fail_cnt);
        $finish;
    end
endmodule
