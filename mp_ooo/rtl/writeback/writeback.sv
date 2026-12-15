module writeback
    import rv32im_types::*; 
(
    input logic clk, 
    input logic rst,
    input logic flush_i,
    output logic alu_room_o, mul_room_o, branch_room_o,
    input logic alu_valid_i, 
    input wb_packet_t alu_packet_i, 
    output logic alu_ready_o, 

    input logic div_valid_i, 
    input wb_packet_t div_packet_i, 
    output logic div_ready_o, 

    input logic mul_valid_i,
    input wb_packet_t mul_packet_i,
    output logic mul_ready_o, 

    input logic branch_valid_i, 
    input wb_packet_t branch_packet_i, 
    output logic branch_ready_o, 

    input logic lsu_valid_i, 
    input wb_packet_t lsu_packet_i, 
    output logic lsu_ready_o, 

    output logic wb_valid_o [NUM_WB_LANES], 
    output wb_packet_t wb_packet_o [NUM_WB_LANES]
); 

typedef enum logic [2:0] {
    ALU, 
    MUL, 
    DIV, 
    BRANCH, 
    LSU
} wb_source_t; 

// Lane 1 (ALU + DIV)
wb_source_t lane0_winner;
wb_source_t lane0_next_grant;

// Lane 2 (MUL + BRANCH + LSU) 
wb_source_t lane1_winner; 
wb_source_t lane1_next_grant;  

// Arbitration uses raw pending bits. Architectural WB and FU handshakes use qualified grants.
assign alu_room_o = !alu_valid_i || (lane0_winner == ALU);
assign mul_room_o = !mul_valid_i || (lane1_winner == MUL);
assign branch_room_o = !branch_valid_i || (lane1_winner == BRANCH);

always_comb begin
    wb_valid_o[0] = !rst && !flush_i && (alu_valid_i || div_valid_i);
    wb_valid_o[1] = !rst && !flush_i && (mul_valid_i || branch_valid_i || lsu_valid_i); 

    wb_packet_o[0] = '0; 
    wb_packet_o[1] = '0; 

    alu_ready_o = 1'b0; 
    mul_ready_o = 1'b0; 
    div_ready_o = 1'b0; 
    branch_ready_o = 1'b0; 
    lsu_ready_o = 1'b0; 

    if (alu_valid_i || div_valid_i) begin
        case (lane0_winner)
            ALU: begin
                wb_packet_o[0] = alu_packet_i; 
                alu_ready_o = 1'b1; 
            end
            DIV: begin
                wb_packet_o[0] = div_packet_i; 
                div_ready_o = 1'b1; 
            end
            default: ; 
        endcase
    end

    if (mul_valid_i || branch_valid_i || lsu_valid_i) begin
        case (lane1_winner)
            MUL: begin
                wb_packet_o[1] = mul_packet_i; 
                mul_ready_o = 1'b1; 
            end 
            BRANCH: begin
                wb_packet_o[1] = branch_packet_i; 
                branch_ready_o = 1'b1;
            end
            LSU: begin
                wb_packet_o[1] = lsu_packet_i; 
                lsu_ready_o = 1'b1; 
            end
            default: ; 
        endcase
    end
end

always_comb begin
    lane0_winner = ALU;
    case (lane0_next_grant)
        ALU: begin
            if (alu_valid_i) lane0_winner = ALU; 
            else if (div_valid_i) lane0_winner = DIV; 
        end 

        DIV: begin
            if (div_valid_i) lane0_winner = DIV; 
            else if (alu_valid_i) lane0_winner = ALU; 
        end

        default: begin
            lane0_winner = ALU; 
        end
    endcase
end

always_comb begin
    lane1_winner = MUL; 
    case (lane1_next_grant)
        MUL: begin
            if (mul_valid_i) lane1_winner = MUL; 
            else if (branch_valid_i) lane1_winner = BRANCH; 
            else if (lsu_valid_i) lane1_winner = LSU; 
        end

        BRANCH: begin
            if (branch_valid_i) lane1_winner = BRANCH; 
            else if (lsu_valid_i) lane1_winner = LSU; 
            else if (mul_valid_i) lane1_winner = MUL; 
        end

        LSU: begin
            if (lsu_valid_i) lane1_winner = LSU; 
            else if (mul_valid_i) lane1_winner = MUL; 
            else if (branch_valid_i) lane1_winner = BRANCH; 
        end

        default: begin
            lane1_winner = MUL; 
        end
    endcase
end

always_ff @(posedge clk) begin
    if (rst) begin
        lane0_next_grant <= ALU; 
        lane1_next_grant <= MUL; 
    end else begin
        if (wb_valid_o[0]) begin
            case (lane0_winner)
                ALU: lane0_next_grant <= DIV; 
                DIV: lane0_next_grant <= ALU; 
                default: lane0_next_grant <= ALU; 
            endcase
        end

        if (wb_valid_o[1]) begin
            case (lane1_winner)
                MUL: lane1_next_grant <= BRANCH; 
                BRANCH: lane1_next_grant <= LSU; 
                LSU: lane1_next_grant <= MUL; 
                default: lane1_next_grant <= MUL; 
            endcase
        end
    end
end
endmodule 