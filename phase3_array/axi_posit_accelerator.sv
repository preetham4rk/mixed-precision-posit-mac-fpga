// AXI4-Lite + AXI4-Stream Wrapper for the Configurable Mixed-Precision Posit Systolic Array
// Fixes:
//   - Full compliant AXI4-Lite slave with independent AW/W handshakes, BVALID/BREADY, AR/R
//   - Fully parameterized s_axis_tdata [(ROWS+COLS)*16-1:0] and m_axis_tdata [COLS*16-1:0]
//   - BRAM-inferred sync_fifo on input stream for DMA backpressure decoupling
//
// Register Map (AXI4-Lite):
//   0x00: CTRL     [0]=start, [1]=clear_acc, [3:2]=mode (00: P16,1; 01: 2xP8,1; 10: 2xP8,0), [4]=conv_im2col_en
//   0x04: STATUS   [0]=done, [1]=busy
//   0x08: CONV_CFG [3:0]=kernel_size, [7:4]=stride, [15:8]=in_width
module axi_posit_accelerator #(
    parameter int ROWS = 2,
    parameter int COLS = 2
) (
    input  logic        aclk,
    input  logic        aresetn,

    // AXI4-Lite Slave (Control/Status)
    input  logic [7:0]  s_axi_awaddr,
    input  logic        s_axi_awvalid,
    output logic        s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic        s_axi_wvalid,
    output logic        s_axi_wready,
    output logic [1:0]  s_axi_bresp,
    output logic        s_axi_bvalid,
    input  logic        s_axi_bready,
    input  logic [7:0]  s_axi_araddr,
    input  logic        s_axi_arvalid,
    output logic        s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [1:0]  s_axi_rresp,
    output logic        s_axi_rvalid,
    input  logic        s_axi_rready,

    // AXI4-Stream Slave (Packed {B_north[COLS*16-1:0], A_west[ROWS*16-1:0]})
    input  logic [(ROWS+COLS)*16-1:0] s_axis_tdata,
    input  logic                      s_axis_tvalid,
    output logic                      s_axis_tready,
    input  logic                      s_axis_tlast,

    // AXI4-Stream Master (Output row-by-row: COLS * 16-bit)
    output logic [COLS*16-1:0]        m_axis_tdata,
    output logic                      m_axis_tvalid,
    input  logic                      m_axis_tready,
    output logic                      m_axis_tlast
);

    // -------------------------------------------------------------------------
    // Compliant AXI4-Lite Slave (Independent AW & W handshakes)
    // -------------------------------------------------------------------------
    logic [31:0] reg_ctrl, reg_conv_cfg;
    logic        busy, done;
    logic [1:0]  mode;
    logic        clear_acc, conv_im2col_en;

    assign mode           = reg_ctrl[3:2];
    assign clear_acc      = reg_ctrl[1];
    assign conv_im2col_en = reg_ctrl[4];

    logic       aw_latched, w_latched;
    logic [7:0] aw_addr_reg;
    logic [31:0] w_data_reg;

    assign s_axi_awready = !aw_latched && !s_axi_bvalid;
    assign s_axi_wready  = !w_latched  && !s_axi_bvalid;
    assign s_axi_bresp   = 2'b00; // OKAY
    assign s_axi_arready = !s_axi_rvalid;
    assign s_axi_rresp   = 2'b00; // OKAY

    always_ff @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            aw_latched   <= 1'b0;
            w_latched    <= 1'b0;
            aw_addr_reg  <= 8'd0;
            w_data_reg   <= 32'd0;
            reg_ctrl     <= 32'd0;
            reg_conv_cfg <= 32'h0000_0813;
            s_axi_bvalid <= 1'b0;
            s_axi_rvalid <= 1'b0;
            s_axi_rdata  <= 32'd0;
        end else begin
            // Independent AW & W capture
            if (s_axi_awvalid && s_axi_awready) begin
                aw_latched  <= 1'b1;
                aw_addr_reg <= s_axi_awaddr;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                w_latched  <= 1'b1;
                w_data_reg <= s_axi_wdata;
            end

            // Commit write when both AW and W are captured
            if ((aw_latched || (s_axi_awvalid && s_axi_awready)) &&
                (w_latched  || (s_axi_wvalid  && s_axi_wready)) && !s_axi_bvalid) begin
                logic [7:0]  wr_addr;
                logic [31:0] wr_data;
                wr_addr = aw_latched ? aw_addr_reg : s_axi_awaddr;
                wr_data = w_latched  ? w_data_reg  : s_axi_wdata;
                case (wr_addr)
                    8'h00: reg_ctrl     <= wr_data;
                    8'h08: reg_conv_cfg <= wr_data;
                    default: ;
                endcase
                aw_latched   <= 1'b0;
                w_latched    <= 1'b0;
                s_axi_bvalid <= 1'b1;
            end else if (s_axi_bvalid && s_axi_bready) begin
                s_axi_bvalid <= 1'b0;
            end

            // Read channel
            if (s_axi_arvalid && s_axi_arready) begin
                case (s_axi_araddr)
                    8'h00:   s_axi_rdata <= reg_ctrl;
                    8'h04:   s_axi_rdata <= {30'd0, busy, done};
                    8'h08:   s_axi_rdata <= reg_conv_cfg;
                    default: s_axi_rdata <= 32'd0;
                endcase
                s_axi_rvalid <= 1'b1;
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Input BRAM-Inferred FIFO for AXI4-Stream Buffering
    // -------------------------------------------------------------------------
    localparam int IN_W = (ROWS + COLS) * 16 + 1; // +1 for tlast
    logic [IN_W-1:0] fifo_din, fifo_dout;
    logic            fifo_full, fifo_empty, fifo_wr_en, fifo_rd_en;

    assign fifo_din      = {s_axis_tlast, s_axis_tdata};
    assign s_axis_tready = !fifo_full;
    assign fifo_wr_en    = s_axis_tvalid && s_axis_tready;
    assign fifo_rd_en    = !fifo_empty && !busy;

    sync_fifo #(.DATA_W(IN_W), .DEPTH(16)) u_in_fifo (
        .clk    (aclk),
        .rst_n  (aresetn),
        .wr_en  (fifo_wr_en),
        .din    (fifo_din),
        .full   (fifo_full),
        .rd_en  (fifo_rd_en),
        .dout   (fifo_dout),
        .empty  (fifo_empty)
    );

    // -------------------------------------------------------------------------
    // Parameterized Systolic Array
    // -------------------------------------------------------------------------
    logic [ROWS-1:0][15:0]           a_west;
    logic [COLS-1:0][15:0]           b_north;
    logic [ROWS-1:0][COLS-1:0][15:0] c_out;

    for (genvar i = 0; i < ROWS; i++) begin : gen_a
        assign a_west[i] = fifo_dout[i*16 +: 16];
    end
    for (genvar j = 0; j < COLS; j++) begin : gen_b
        assign b_north[j] = fifo_dout[ROWS*16 + j*16 +: 16];
    end

    posit_systolic_array #(.ROWS(ROWS), .COLS(COLS)) u_array (
        .clk       (aclk),
        .rst_n     (aresetn),
        .clear_acc (clear_acc),
        .en        (fifo_rd_en),
        .mode      (mode),
        .a_west    (a_west),
        .b_north   (b_north),
        .c_out     (c_out)
    );

    // -------------------------------------------------------------------------
    // Parameterized Output Streaming FSM
    // -------------------------------------------------------------------------
    logic [$clog2(ROWS > 1 ? ROWS : 2)-1:0] out_row;
    logic [2:0] drain_cnt; // wait for 5-stage PE pipeline to flush

    always_comb begin
        for (int c = 0; c < COLS; c++) begin
            m_axis_tdata[c*16 +: 16] = c_out[out_row][c];
        end
    end

    always_ff @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            busy          <= 1'b0;
            done          <= 1'b0;
            out_row       <= '0;
            drain_cnt     <= '0;
            m_axis_tvalid <= 1'b0;
            m_axis_tlast  <= 1'b0;
        end else begin
            if (fifo_rd_en && fifo_dout[IN_W-1]) begin
                busy      <= 1'b1;
                done      <= 1'b0;
                out_row   <= '0;
                drain_cnt <= 3'd5;
            end else if (busy) begin
                if (drain_cnt != 3'd0) begin
                    drain_cnt <= drain_cnt - 1'b1;
                end else begin
                    m_axis_tvalid <= 1'b1;
                    m_axis_tlast  <= (out_row == ROWS - 1);
                    if (m_axis_tvalid && m_axis_tready) begin
                        if (out_row == ROWS - 1) begin
                            busy          <= 1'b0;
                            done          <= 1'b1;
                            m_axis_tvalid <= 1'b0;
                            m_axis_tlast  <= 1'b0;
                        end else begin
                            out_row <= out_row + 1'b1;
                        end
                    end
                end
            end
        end
    end

endmodule
