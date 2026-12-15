package rv32im_types;
    localparam integer ROB_SIZE = 16;
    localparam integer NUM_PHYS_REGS = 48;
    localparam integer ROB_ID_W = $clog2(ROB_SIZE);
    localparam integer PHYS_ID_W = $clog2(NUM_PHYS_REGS);
    localparam integer NUM_WB_LANES = 2; 
    localparam integer GSHARE_INDEX_W = 8; // 2^8 = 256 entries in gshare predictor

    typedef logic [ROB_ID_W-1:0] rob_id_t;
    typedef logic [PHYS_ID_W-1:0] phys_id_t;

    typedef enum logic [6:0] {
        op_b_lui   = 7'b0110111,
        op_b_auipc = 7'b0010111,
        op_b_jal   = 7'b1101111,
        op_b_jalr  = 7'b1100111,
        op_b_br    = 7'b1100011,
        op_b_load  = 7'b0000011,
        op_b_store = 7'b0100011,
        op_b_imm   = 7'b0010011,
        op_b_reg   = 7'b0110011
    } rv32i_opcode;

    typedef enum logic [2:0] {
        arith_f3_add  = 3'b000,
        arith_f3_sll  = 3'b001,
        arith_f3_slt  = 3'b010,
        arith_f3_sltu = 3'b011,
        arith_f3_xor  = 3'b100,
        arith_f3_sr   = 3'b101,
        arith_f3_or   = 3'b110,
        arith_f3_and  = 3'b111
    } arith_f3_t;

    typedef enum logic [2:0] {
        m_f3_mul    = 3'b000,
        m_f3_mulh   = 3'b001,
        m_f3_mulhsu = 3'b010,
        m_f3_mulhu  = 3'b011,
        m_f3_div    = 3'b100,
        m_f3_divu   = 3'b101,
        m_f3_rem    = 3'b110,
        m_f3_remu   = 3'b111
    } m_f3_t;

    typedef enum logic [6:0] {
        base    = 7'b0000000,
        variant = 7'b0100000,
        mul_div = 7'b0000001
    } funct7_t;

    typedef enum logic [4:0] {
        OP_ADD, OP_SUB, OP_SLL, OP_SLT, OP_SLTU,
        OP_XOR, OP_SRL, OP_SRA, OP_OR, OP_AND,
        OP_MUL, OP_MULH, OP_MULHSU, OP_MULHU,
        OP_DIV, OP_DIVU, OP_REM, OP_REMU,
        OP_BRANCH, OP_JAL, OP_JALR, OP_LOAD, OP_STORE
    } op_t;

    typedef enum logic [1:0] {A_REG, A_ZERO, A_PC} a_sel_t;

    // decode result
    typedef struct packed {
        logic        supported;
        logic [4:0]  rs1, rs2, rd;
        logic [31:0] imm;
        op_t         op;
        logic [2:0]  funct3;
        a_sel_t      a_sel;
        logic        b_imm;
    } decoded_t;

    // execution info sent to issue queue
    typedef struct packed {
        op_t         op;
        logic [2:0]  funct3;
        a_sel_t      a_sel;
        logic        b_imm;
        logic [31:0] imm;
        logic [31:0] pc;
        phys_id_t    ps1, ps2, pdst;
        logic        src1_ready, src2_ready;
        logic [4:0]  rd;
        rob_id_t     rob_id;
    } issue_packet_t;

    // save at ROB allocation for retirement
    typedef struct packed {
        logic [31:0]               pc;
        logic [31:0]               instr;
        logic [31:0]               predicted_next_pc;
        logic                      predicted_taken;
        logic [GSHARE_INDEX_W-1:0] pht_index;
    } fetch_packet_t;

    typedef fetch_packet_t rob_meta_t;
    localparam integer FETCH_PACKET_W = $bits(fetch_packet_t);

    typedef struct packed {
        logic [31:0] data; 
        logic [31:0] next_pc; // need to send additional info for jal's
        rob_id_t rob_id; 
        logic [4:0] rd; 
        phys_id_t pdst; 
        logic [31:0] rs1_data; 
        logic [31:0] rs2_data;
        logic branch_taken; // actual direction for op_branch
    } wb_packet_t; 
endpackage : rv32im_types