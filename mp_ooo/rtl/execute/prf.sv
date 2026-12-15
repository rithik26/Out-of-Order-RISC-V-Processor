module prf #(
    parameter integer NUM_P_REGS = 48,
    parameter integer NUM_READ_PORTS = 4, // instantiate with value equal to 2*num_issue_op_lanes
    localparam integer P_REG_ID_WIDTH = $clog2(NUM_P_REGS),
    parameter integer NUM_WRITE_PORTS = 2
) (
    input logic clk,
    input logic rst,

    // input logic [P_REG_ID_WIDTH-1:0] rs1_id_i,
    // input logic [P_REG_ID_WIDTH-1:0] rs2_id_i,
    // output logic [31:0] rs1_data_o,
    // output logic [31:0] rs2_data_o,

    input logic [P_REG_ID_WIDTH-1:0] read_id_i [NUM_READ_PORTS],
    output logic [31:0] read_data_o [NUM_READ_PORTS],

    input logic write_valid_i [NUM_WRITE_PORTS],
    input logic [P_REG_ID_WIDTH-1:0] write_id_i [NUM_WRITE_PORTS],
    input logic [31:0] write_data_i [NUM_WRITE_PORTS]
);

    logic [31:0] regs_q [1:NUM_P_REGS-1]; // NUM_P_REGS-1 number of regs 32 bits wide
    // NUM_P_REGS includes p0, so tags must be
    // in above range

    // // if looking for p0, return 0. else return data at address
    // assign rs1_data_o = (rs1_id_i == '0) ? '0 : regs_q[rs1_id_i];
    // assign rs2_data_o = (rs2_id_i == '0) ? '0 : regs_q[rs2_id_i];

    for (genvar p = 0; p < NUM_READ_PORTS; p++) begin : gen_read
        assign read_data_o[p] = (read_id_i[p] == '0) ? '0 : regs_q[read_id_i[p]];
    end
    

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer i = 1; i < NUM_P_REGS; i++) begin // reset all p regs to 0
                regs_q[i] <= '0;
            end
        // end else if (write_valid_i && (write_id_i != '0)) begin
        //     regs_q[write_id_i] <= write_data_i; // write the write data to p reg
        // end
        end else begin
            for (integer j = 0; j < NUM_WRITE_PORTS; j++) begin
                if (write_valid_i[j] && (write_id_i[j] != '0)) begin
                    regs_q[write_id_i[j]] <= write_data_i[j];
                end
            end
        end
    end

endmodule
