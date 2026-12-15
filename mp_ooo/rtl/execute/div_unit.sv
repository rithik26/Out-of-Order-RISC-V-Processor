module div_unit
    import rv32im_types::*;
#(
    parameter integer DIV_CYCLES = 16
) (
    input logic clk,
    input logic rst,

    input logic req_valid_i,
    output logic req_ready_o,
    output logic idle_for_issue_o,
    input issue_packet_t req_packet_i,
    input logic [31:0] req_rs1_i,
    input logic [31:0] req_rs2_i,

    output logic res_valid_o,
    input logic res_ready_i,
    output wb_packet_t res_packet_o
);

    // DIV reuse registers (single entry for now)
    logic reuse_valid_q;
    logic reuse_hit;
    logic [31:0] reuse_rs1_q, reuse_rs2_q;
    logic reuse_signed_q; // is it signed DIV/REM or unsigned DIVU/REMU
    logic [31:0] reuse_quotient_q, reuse_remainder_q;


    typedef enum logic [1:0] {IDLE, RUN, RESPONSE} state_t;
    state_t state_q;
    logic req_fire, start, complete;
    logic signed_op, want_remainder, want_remainder_q, signed_op_q;
    logic zero_divisor, signed_overflow;
    logic [32:0] dividend, divisor, quotient, remainder;

    assign idle_for_issue_o = (state_q == IDLE);
    assign req_ready_o = !rst && idle_for_issue_o;
    assign res_valid_o = (state_q == RESPONSE); // raw offer; WB masks every acceptance on reset/redirect
    assign req_fire = req_valid_i && req_ready_o;

    assign signed_op = (req_packet_i.op == OP_DIV) || (req_packet_i.op == OP_REM);
    assign want_remainder = (req_packet_i.op == OP_REM) || (req_packet_i.op == OP_REMU);
    assign dividend = {signed_op && req_rs1_i[31], req_rs1_i};
    assign divisor = {signed_op && req_rs2_i[31], req_rs2_i};

    assign zero_divisor = (req_rs2_i == 32'h0000_0000);
    assign signed_overflow = signed_op && (req_rs1_i == 32'h8000_0000)
        && (req_rs2_i == 32'hFFFF_FFFF);
    assign start = (req_fire && !zero_divisor && !signed_overflow) && !reuse_hit; // only start if cant reuse

    assign reuse_hit = reuse_valid_q && (req_rs1_i == reuse_rs1_q) && (req_rs2_i == reuse_rs2_q) && (signed_op == reuse_signed_q);

    DW_div_seq #(
        .a_width (33),
        .b_width (33),
        .tc_mode (1),
        .num_cyc (DIV_CYCLES),
        .rst_mode (1),
        .input_mode (1),
        .output_mode (1),
        .early_start (0)
    ) divider (
        .clk (clk),
        .rst_n (!rst),
        .hold (1'b0),
        .start (start),
        .a (dividend),
        .b (divisor),
        .complete (complete),
        .divide_by_0 (),
        .quotient (quotient),
        .remainder (remainder)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            reuse_valid_q <= 1'b0;
            state_q <= IDLE;
        end else begin
            case (state_q)
                IDLE: begin
                    if (req_fire) begin
                        res_packet_o.rob_id <= req_packet_i.rob_id;
                        res_packet_o.next_pc <= '0;
                        res_packet_o.branch_taken <= 1'b0; // added for branch predictor
                        res_packet_o.pdst <= req_packet_i.pdst;
                        res_packet_o.rd <= req_packet_i.rd;
                        res_packet_o.rs1_data <= req_rs1_i;
                        res_packet_o.rs2_data <= req_rs2_i;

                        if (zero_divisor) begin
                            res_packet_o.data <= want_remainder ? req_rs1_i : 32'hFFFF_FFFF;
                            state_q <= RESPONSE;
                        end else if (signed_overflow) begin
                            res_packet_o.data <= want_remainder ? 32'h0000_0000 : req_rs1_i;
                            state_q <= RESPONSE;
                        end else if (reuse_hit) begin
                            res_packet_o.data <= want_remainder ? reuse_remainder_q : reuse_quotient_q;
                            state_q <= RESPONSE;
                        end else begin
                            want_remainder_q <= want_remainder;
                            signed_op_q <= signed_op;
                            state_q <= RUN;
                        end
                    end
                end
                RUN: begin
                    if (complete) begin
                        res_packet_o.data <= want_remainder_q ? remainder[31:0] : quotient[31:0];
                        reuse_rs1_q <= res_packet_o.rs1_data; // adding reuse
                        reuse_rs2_q <= res_packet_o.rs2_data;
                        reuse_signed_q <= signed_op_q;
                        reuse_quotient_q <= quotient[31:0];
                        reuse_remainder_q <= remainder[31:0];
                        reuse_valid_q <= 1'b1;
                        state_q <= RESPONSE;
                    end
                end
                RESPONSE: begin
                    if (res_ready_i) begin
                        state_q <= IDLE;
                    end
                end
                default: state_q <= IDLE;
            endcase
        end
    end

endmodule : div_unit
