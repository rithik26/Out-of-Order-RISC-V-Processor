module mul_unit
    import rv32im_types::*;
#(
    // parameter integer MUL_CYCLES = 4 // changed from 8, test
    parameter integer MUL_STAGES = 5,
    localparam integer PIPE_REGS = MUL_STAGES - 1
) (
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

    typedef struct packed {
        rob_id_t rob_id;
        phys_id_t pdst;
        logic [4:0] rd;
        logic [31:0] rs1_data;
        logic [31:0] rs2_data;
        logic high_half;
    } mul_meta_t;


    // typedef enum logic [1:0] {IDLE, RUN, RESPONSE} state_t;
    // state_t state_q;
    // logic start, complete, high_half_q;
    mul_meta_t meta_q [PIPE_REGS];
    logic [PIPE_REGS-1:0] valid_q;
    logic advance;
    logic rs1_signed, rs2_signed;
    logic [32:0] mul_a, mul_b;
    logic [65:0] product;

    // assign req_ready_o = !rst && (state_q == IDLE);
    // assign res_valid_o = !rst && (state_q == RESPONSE);
    // assign start = req_valid_i && req_ready_o;
    assign res_valid_o = valid_q[PIPE_REGS-1]; // raw offer; WB masks every acceptance on reset/redirect
    assign advance = !rst && (!valid_q[PIPE_REGS-1] || res_ready_i);
    assign req_ready_o = advance;

    // one signed 33x33 operation handles signed, unsigned, and mixed inputs
    // MUL needs only the low word (which is separate from signedness)
    assign rs1_signed = (req_packet_i.op == OP_MULH) || (req_packet_i.op == OP_MULHSU);
    assign rs2_signed = (req_packet_i.op == OP_MULH);
    assign mul_a = {rs1_signed && req_rs1_i[31], req_rs1_i};
    assign mul_b = {rs2_signed && req_rs2_i[31], req_rs2_i};

    // input regs capture operands on start
    // DW_mult_seq #(
    //     .a_width (33),
    //     .b_width (33),
    //     .tc_mode (1),
    //     .num_cyc (MUL_CYCLES),
    //     .rst_mode (1),
    //     .input_mode (1),
    //     .output_mode (1),
    //     .early_start (0)
    // ) multiplier (
    //     .clk (clk),
    //     .rst_n (!rst),
    //     .hold (1'b0),
    //     .start (start),
    //     .a (mul_a),
    //     .b (mul_b),
    //     .complete (complete),
    //     .product (product)
    // );

    DW_mult_pipe #(
        .a_width(33),
        .b_width(33),
        .num_stages(MUL_STAGES),
        .stall_mode(1),
        .rst_mode(0)
    ) multiplier (
        .clk(clk),
        .rst_n(1'b1),
        .en(advance),
        .tc(1'b1),
        .a(mul_a),
        .b(mul_b),
        .product(product)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            // state_q <= IDLE;
            valid_q <= '0;
        end else if (advance) begin
            valid_q[0] <= req_valid_i;

            if (req_valid_i) begin
                meta_q[0].rob_id <= req_packet_i.rob_id;
                meta_q[0].pdst <= req_packet_i.pdst;
                meta_q[0].rd <= req_packet_i.rd;
                meta_q[0].rs1_data <= req_rs1_i;
                meta_q[0].rs2_data <= req_rs2_i;
                meta_q[0].high_half <= (req_packet_i.op != OP_MUL);
            end

            for (integer i = 1; i < PIPE_REGS; i++) begin
                valid_q[i] <= valid_q[i-1];
                if (valid_q[i-1]) begin
                    meta_q[i] <= meta_q[i-1];
                end
            end
        end
        // end else begin
        //     case (state_q)
        //         IDLE: begin
        //             if (start) begin
        //                 high_half_q <= (req_packet_i.op != OP_MUL);
        //                 res_packet_o.rob_id <= req_packet_i.rob_id;
        //                 res_packet_o.next_pc <= '0;
        //                 res_packet_o.pdst <= req_packet_i.pdst;
        //                 res_packet_o.rs1_data <= req_rs1_i;
        //                 res_packet_o.rs2_data <= req_rs2_i;
        //                 res_packet_o.rd <= req_packet_i.rd;
        //                 state_q <= RUN;
        //             end
        //         end
        //         RUN: begin
        //             if (complete) begin
        //                 res_packet_o.data <= high_half_q ? product[63:32] : product[31:0];
        //                 state_q <= RESPONSE;
        //             end
        //         end
        //         RESPONSE: begin
        //             // keep result and its data until accepted
        //             if (res_ready_i) begin
        //                 state_q <= IDLE;
        //             end
        //         end
        //         default: state_q <= IDLE;
        //     endcase
        // end
        
    end

    always_comb begin
        res_packet_o = '0;
        res_packet_o.rob_id = meta_q[PIPE_REGS-1].rob_id;
        res_packet_o.pdst = meta_q[PIPE_REGS-1].pdst;
        res_packet_o.rd = meta_q[PIPE_REGS-1].rd;
        res_packet_o.rs1_data = meta_q[PIPE_REGS-1].rs1_data;
        res_packet_o.rs2_data = meta_q[PIPE_REGS-1].rs2_data;
        res_packet_o.data = meta_q[PIPE_REGS-1].high_half ? product[63:32] : product[31:0];
    end

endmodule
