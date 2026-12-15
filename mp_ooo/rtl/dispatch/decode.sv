module decode
    import rv32im_types::*;
(
    input  logic [31:0] instr_i,
    output decoded_t decoded_o
);
    logic [6:0] opcode, funct7;
    logic [2:0] funct3;
    logic uses_rs1, uses_rs2;

    assign opcode = instr_i[6:0];
    assign funct3 = instr_i[14:12];
    assign funct7 = instr_i[31:25];

    always_comb begin
        decoded_o = '0;
        decoded_o.rd = instr_i[11:7];
        decoded_o.op = OP_ADD;
        decoded_o.a_sel = A_REG;
        uses_rs1 = 1'b0;
        uses_rs2 = 1'b0;

        case (opcode)
            op_b_imm: begin
                decoded_o.supported = 1'b1;
                uses_rs1 = 1'b1;
                decoded_o.b_imm = 1'b1;
                decoded_o.imm = {{20{instr_i[31]}}, instr_i[31:20]};
                case (funct3)
                    arith_f3_add:  decoded_o.op = OP_ADD;
                    arith_f3_slt:  decoded_o.op = OP_SLT;
                    arith_f3_sltu: decoded_o.op = OP_SLTU;
                    arith_f3_xor:  decoded_o.op = OP_XOR;
                    arith_f3_or:   decoded_o.op = OP_OR;
                    arith_f3_and:  decoded_o.op = OP_AND;
                    arith_f3_sll: begin
                        decoded_o.op = OP_SLL;
                        decoded_o.imm = {27'b0, instr_i[24:20]};
                        decoded_o.supported = (funct7 == base);
                    end
                    arith_f3_sr: begin
                        decoded_o.imm = {27'b0, instr_i[24:20]};
                        case (funct7)
                            base:    decoded_o.op = OP_SRL;
                            variant: decoded_o.op = OP_SRA;
                            default: decoded_o.supported = 1'b0;
                        endcase
                    end
                    default: decoded_o.supported = 1'b0;
                endcase
            end

            op_b_reg: begin
                decoded_o.supported = 1'b1;
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
                if (funct7 == mul_div) begin
                    case (funct3)
                        m_f3_mul:    decoded_o.op = OP_MUL;
                        m_f3_mulh:   decoded_o.op = OP_MULH;
                        m_f3_mulhsu: decoded_o.op = OP_MULHSU;
                        m_f3_mulhu:  decoded_o.op = OP_MULHU;
                        m_f3_div:    decoded_o.op = OP_DIV;
                        m_f3_divu:   decoded_o.op = OP_DIVU;
                        m_f3_rem:    decoded_o.op = OP_REM;
                        m_f3_remu:   decoded_o.op = OP_REMU;
                        default: decoded_o.supported = 1'b0;
                    endcase
                end else begin
                    case ({funct7, funct3})
                        {base, arith_f3_add}:    decoded_o.op = OP_ADD;
                        {variant, arith_f3_add}: decoded_o.op = OP_SUB;
                        {base, arith_f3_sll}:    decoded_o.op = OP_SLL;
                        {base, arith_f3_slt}:    decoded_o.op = OP_SLT;
                        {base, arith_f3_sltu}:   decoded_o.op = OP_SLTU;
                        {base, arith_f3_xor}:    decoded_o.op = OP_XOR;
                        {base, arith_f3_sr}:     decoded_o.op = OP_SRL;
                        {variant, arith_f3_sr}:  decoded_o.op = OP_SRA;
                        {base, arith_f3_or}:     decoded_o.op = OP_OR;
                        {base, arith_f3_and}:    decoded_o.op = OP_AND;
                        default: decoded_o.supported = 1'b0;
                    endcase
                end
            end

            op_b_load: begin
                decoded_o.op = OP_LOAD;
                decoded_o.funct3 = funct3;
                decoded_o.b_imm = 1'b1;
                decoded_o.imm = {{20{instr_i[31]}}, instr_i[31:20]};
                uses_rs1 = 1'b1;

                case (funct3)
                    3'b000, 3'b001, 3'b010, 3'b100, 3'b101: // LB, LH, LW, LBU, LHU
                        decoded_o.supported = 1'b1;
                    default:
                        decoded_o.supported = 1'b0;
                endcase
            end

            op_b_store: begin
                decoded_o.op = OP_STORE;
                decoded_o.funct3 = funct3;
                decoded_o.rd = '0;
                decoded_o.b_imm = 1'b1;
                decoded_o.imm = {{20{instr_i[31]}}, instr_i[31:25], instr_i[11:7]};
                uses_rs1 = 1'b1; // address base
                uses_rs2 = 1'b1; // data to store

                decoded_o.supported = (funct3 == 3'b000 || funct3 == 3'b001 || funct3 == 3'b010); // SB, SH, SW
            end

            op_b_br: begin
                decoded_o.op = OP_BRANCH;
                decoded_o.funct3 = funct3;
                decoded_o.rd = '0;
                decoded_o.imm = {{19{instr_i[31]}}, instr_i[31], instr_i[7], instr_i[30:25], instr_i[11:8], 1'b0};
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;

                // All branch values but 010 and 011 are defined
                decoded_o.supported = (funct3 != 3'b010 && funct3 != 3'b011);
            end

            op_b_jal: begin
                decoded_o.op = OP_JAL;
                decoded_o.a_sel = A_PC;
                decoded_o.b_imm = 1'b1;
                decoded_o.imm = {{11{instr_i[31]}}, instr_i[31], instr_i[19:12], instr_i[20], instr_i[30:21], 1'b0};
                decoded_o.supported = 1'b1;
            end

            op_b_jalr: begin
                decoded_o.op = OP_JALR;
                decoded_o.b_imm = 1'b1;
                decoded_o.imm = {{20{instr_i[31]}}, instr_i[31:20]};
                uses_rs1 = 1'b1;
                decoded_o.supported = (funct3 == 3'b000);
            end

            op_b_lui, op_b_auipc: begin
                decoded_o.supported = 1'b1;
                decoded_o.b_imm = 1'b1;
                decoded_o.imm = {instr_i[31:12], 12'b0};
                decoded_o.a_sel = (opcode == op_b_auipc) ? A_PC : A_ZERO;
            end
            default: decoded_o.supported = 1'b0;
        endcase
        
        decoded_o.rs1 = uses_rs1 ? instr_i[19:15] : 5'd0;
        decoded_o.rs2 = uses_rs2 ? instr_i[24:20] : 5'd0;
    end
endmodule : decode