module alu
    import rv32im_types::*;
(
    input logic clk,
    input logic rst,

    input logic req_valid_i,
    output logic req_ready_o,
    input issue_packet_t req_packet_i,
    input logic [31:0] req_rs1_i,
    input logic [31:0] req_rs2_i,

    output logic res_valid_o,
    input logic res_ready_i,
    output wb_packet_t res_packet_o
);

    // // operation IDs; decode must use same mapping
    // localparam logic [5:0] ALU_ADD = 6'd0;
    // localparam logic [5:0] ALU_SUB = 6'd1;
    // localparam logic [5:0] ALU_SLL = 6'd2;
    // localparam logic [5:0] ALU_SLT = 6'd3;
    // localparam logic [5:0] ALU_SLTU = 6'd4;
    // localparam logic [5:0] ALU_XOR = 6'd5;
    // localparam logic [5:0] ALU_SRL = 6'd6;
    // localparam logic [5:0] ALU_SRA = 6'd7;
    // localparam logic [5:0] ALU_OR = 6'd8;
    // localparam logic [5:0] ALU_AND = 6'd9;
    // localparam logic [5:0] ALU_LUI = 6'd10;

    logic res_pending_q;
    logic [31:0] operand_a, operand_b, result;

    // assign operand_a = req_a_is_pc_i  ? req_pc_i  : req_rs1_i;

    always_comb begin
        case (req_packet_i.a_sel)
            A_REG: operand_a = req_rs1_i;
            A_ZERO: operand_a = '0;
            A_PC: operand_a = req_packet_i.pc;
            default: operand_a = '0;
        endcase
    end

    assign operand_b = req_packet_i.b_imm ? req_packet_i.imm : req_rs2_i; 

    always_comb begin
        case (req_packet_i.op)
            OP_ADD: result = operand_a + operand_b;
            OP_SUB: result = operand_a - operand_b;
            OP_SLL: result = operand_a << operand_b[4:0];
            OP_SLT: result = {31'b0, ($signed(operand_a) < $signed(operand_b))};
            OP_SLTU: result = {31'b0, (operand_a < operand_b)};
            OP_XOR: result = operand_a ^ operand_b;
            OP_SRL: result = operand_a >> operand_b[4:0];
            OP_SRA: result = $unsigned($signed(operand_a) >>> operand_b[4:0]);
            OP_OR: result = operand_a | operand_b;
            OP_AND: result = operand_a & operand_b;
            // OP_LUI: result = req_imm_i;
            default: result = '0;
        endcase
    end

    // refill response slot on same edge wb consumes it
    assign req_ready_o = !rst && (!res_pending_q || res_ready_i);
    assign res_valid_o = res_pending_q; // raw offer; WB masks every acceptance on reset/redirect

    always_ff @(posedge clk) begin
        if (rst) begin
            res_pending_q <= 1'b0;
        end else if (req_ready_o) begin
            res_pending_q <= req_valid_i;
            if (req_valid_i) begin
                res_packet_o.data <= result;
                res_packet_o.rob_id <= req_packet_i.rob_id;
                res_packet_o.next_pc <= '0;
                res_packet_o.branch_taken <= 1'b0; // added for branch prediction
                res_packet_o.rd <= req_packet_i.rd;
                res_packet_o.pdst <= req_packet_i.pdst;
                res_packet_o.rs1_data <= req_rs1_i;
                res_packet_o.rs2_data <= req_rs2_i;
            end
        end
    end

endmodule
