// Configurable Mixed-Precision Posit Systolic Array (Output-Stationary)
// Activations flow West -> East, Weights flow North -> South.
module posit_systolic_array #(
    parameter int ROWS = 4,
    parameter int COLS = 4
) (
    input  logic                     clk,
    input  logic                     rst_n,
    input  logic                     clear_acc,
    input  logic                     en,
    input  logic [1:0]               mode,
    input  logic [ROWS-1:0][15:0]    a_west,
    input  logic [COLS-1:0][15:0]    b_north,
    output logic [ROWS-1:0][COLS-1:0][15:0] c_out
);

    logic [ROWS-1:0][COLS:0][15:0] a_bus;
    logic [ROWS:0][COLS-1:0][15:0] b_bus;

    genvar r, c;
    generate
        for (r = 0; r < ROWS; r++) begin : gen_west
            assign a_bus[r][0] = a_west[r];
        end
        for (c = 0; c < COLS; c++) begin : gen_north
            assign b_bus[0][c] = b_north[c];
        end

        for (r = 0; r < ROWS; r++) begin : gen_row
            for (c = 0; c < COLS; c++) begin : gen_col
                posit_mac_pe u_pe (
                    .clk        (clk),
                    .rst_n      (rst_n),
                    .clear_acc  (clear_acc),
                    .en         (en),
                    .mode       (mode),
                    .a_in       (a_bus[r][c]),
                    .b_in       (b_bus[r][c]),
                    .result_out (c_out[r][c])
                );

                // Systolic pipeline registers
                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        a_bus[r][c+1] <= 16'h0000;
                        b_bus[r+1][c] <= 16'h0000;
                    end else if (en) begin
                        a_bus[r][c+1] <= a_bus[r][c];
                        b_bus[r+1][c] <= b_bus[r][c];
                    end
                end
            end
        end
    endgenerate

endmodule
