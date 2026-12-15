module branch_unit 
    import rv32im_types::*;
(
    input logic clk,
    input logic rst,

    input logic req_valid_i,
    input logic capture_i,
    output logic req_ready_o,
    input issue_packet_t req_packet_i,
    input logic [31:0] req_rs1_i,
    input logic [31:0] req_rs2_i,

    output logic res_valid_o,
    input logic res_ready_i,
    output wb_packet_t res_packet_o
);

    logic valid_q;
    logic taken;
    logic [31:0] pc_plus_4;
    logic [31:0] target_base;
    logic [31:0] target;
    wb_packet_t result;
    wb_packet_t result_q;
    logic [31:0] fallthrough_q;
    logic conditional_q;

    assign req_ready_o = !valid_q || res_ready_i;
    assign res_valid_o = valid_q; // raw offer; WB masks every acceptance on reset/redirect

    assign pc_plus_4 = req_packet_i.pc + 32'd4;
    assign target_base = (req_packet_i.op == OP_JALR) ? req_rs1_i : req_packet_i.pc;
    assign target = target_base + req_packet_i.imm;

    always_comb begin
        case (req_packet_i.funct3)
            3'b000: taken = (req_rs1_i == req_rs2_i); // BEQ
            3'b001: taken = (req_rs1_i != req_rs2_i); // BNE
            3'b100: taken = ($signed(req_rs1_i) < $signed(req_rs2_i)); // BLT
            3'b101: taken = ($signed(req_rs1_i) >= $signed(req_rs2_i)); // BGE
            3'b110: taken = (req_rs1_i < req_rs2_i); // BLTU
            3'b111: taken = (req_rs1_i >= req_rs2_i); // BGEU
            default: taken = 1'b0;
        endcase
    end

    always_comb begin
        result = '0;
        result.rob_id = req_packet_i.rob_id;
        result.next_pc = pc_plus_4;

        case (req_packet_i.op)
            OP_BRANCH: begin
                result.rs1_data = req_rs1_i;
                result.rs2_data = req_rs2_i;
                result.branch_taken = taken;
                result.next_pc = target; // even if branch not taken just carry the target through
            end
            OP_JAL, OP_JALR: begin
                result.data = pc_plus_4;
                result.rd = req_packet_i.rd;
                result.pdst = req_packet_i.pdst;
                result.next_pc = target;

                if (req_packet_i.op == OP_JALR) begin
                    result.rs1_data = req_rs1_i;
                    result.next_pc[0] = 1'b0;
                end
            end
            default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            valid_q <= 1'b0;
        end else if (req_ready_o) begin
            valid_q <= req_valid_i;
        end
    end

    always_ff @(posedge clk) begin
        if (req_ready_o && capture_i) begin
            result_q      <= result;
            fallthrough_q <= pc_plus_4;
            conditional_q <= (req_packet_i.op == OP_BRANCH);
        end
    end

    // select target vs fall through after the registers
    always_comb begin
        res_packet_o = result_q;
        if (conditional_q && !result_q.branch_taken)
            res_packet_o.next_pc = fallthrough_q;
    end

endmodule