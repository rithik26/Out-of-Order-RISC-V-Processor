module rob
    import rv32im_types::*;
(
    input logic clk, 
    input logic rst, 
    
    // used to flush ROB when wrong PC
    input logic flush_i, 

    // for dispatch 
    input logic [1:0] rob_valid_i, 
    output logic [1:0] rob_ready_o,
    output rob_id_t rob_id_o [2], 
    input logic [4:0] reg_id_i [2], 
    input phys_id_t p_reg_id_i [2], 
    input rob_meta_t alloc_meta_i [2], // instruction and PC from dispatch

    input logic complete_valid_i [NUM_WB_LANES], // from writeback
    input wb_packet_t complete_packet_i [NUM_WB_LANES], // from writeback

    output logic [1:0] retire_valid_o, 
    output logic [4:0] retire_reg_id_o [2], 
    output phys_id_t retire_p_reg_id_o [2],
    output rob_meta_t retire_meta_o [2], // instruction and PC for retirement
    output logic [31:0] retire_rs1_data_o [2],
    output logic [31:0] retire_rs2_data_o [2],
    output logic [31:0] retire_rd_wdata_o [2], 

    output logic head_valid_o, // will interface with LSU
    output rob_id_t head_rob_id_o, // will also interface with LSU

    input logic branch_fire_i,
    input wb_packet_t branch_result_i,
    output logic [1:0] retire_redirect_o,
    output logic [31:0] retire_next_pc_rvfi [2],
    output logic [1:0]  retire_branch_taken_o
); 

// ROB entry structure 
typedef struct packed {
    logic [4:0] reg_id; 
    phys_id_t p_reg_id; 
    logic done; 
    rob_meta_t meta;
    logic [31:0] rs1_rdata; 
    logic [31:0] rs2_rdata; 
    logic [31:0] rd_wdata; 
    logic [31:0] next_pc; // will be used for branch or jump
    logic        branch_taken;
    logic        redirect_q;
} rob_entry_t; 
rob_entry_t rob_entries[ROB_SIZE]; 

// pointers for buffer
logic [ROB_ID_W:0] head; // extra bit to distinguish between full and empty
logic [ROB_ID_W:0] tail; 
logic [ROB_ID_W:0] next_tail; 
logic [ROB_ID_W:0] next_head; 
logic [ROB_ID_W:0] head_after_retire; 

assign next_tail = tail + 1'b1; 
assign next_head = head + 1'b1; 
assign head_after_retire = retire_valid_o[1] ? (next_head + 1'b1) : retire_valid_o[0] ? next_head : head; 

//helper
rob_id_t head_id, tail_id; 
rob_id_t next_head_id; 
assign head_id = head[ROB_ID_W-1:0]; 
assign tail_id = tail[ROB_ID_W-1:0]; 
assign next_head_id = next_head[ROB_ID_W-1:0]; 
logic retire_lane0_redirect;

// flags 
logic full; 
logic empty; 

always_comb begin
    // internal
    case (rob_entries[head_id].meta.instr[6:0])
        op_b_br, op_b_jalr, op_b_jal:
            retire_lane0_redirect = rob_entries[head_id].redirect_q;
        default: retire_lane0_redirect = 1'b0;
    endcase

    full = (head[ROB_ID_W] != tail[ROB_ID_W]) && (head_id == tail_id); 
    empty = (head == tail); 
    head_valid_o = !empty; 
    head_rob_id_o = head_id; 

    // outputs for rename/dispatch
    rob_id_o[0] = tail_id; 
    rob_id_o[1] = next_tail[ROB_ID_W-1:0]; 

    // outputs for retire
    retire_reg_id_o[0] = rob_entries[head_id].reg_id; 
    retire_p_reg_id_o[0] = rob_entries[head_id].p_reg_id; 
    retire_meta_o[0] = rob_entries[head_id].meta;
    retire_rs1_data_o[0] = rob_entries[head_id].rs1_rdata;
    retire_rs2_data_o[0] = rob_entries[head_id].rs2_rdata;
    retire_rd_wdata_o[0] = rob_entries[head_id].rd_wdata;
    retire_next_pc_rvfi[0] = rob_entries[head_id].next_pc;
    retire_branch_taken_o[0] = rob_entries[head_id].branch_taken;

    retire_reg_id_o[1] = rob_entries[next_head_id].reg_id;
    retire_p_reg_id_o[1] = rob_entries[next_head_id].p_reg_id;
    retire_meta_o[1] = rob_entries[next_head_id].meta;
    retire_rs1_data_o[1] = rob_entries[next_head_id].rs1_rdata; 
    retire_rs2_data_o[1] = rob_entries[next_head_id].rs2_rdata;
    retire_rd_wdata_o[1] = rob_entries[next_head_id].rd_wdata; 
    retire_next_pc_rvfi[1] = rob_entries[next_head_id].next_pc;
    retire_branch_taken_o[1] = rob_entries[next_head_id].branch_taken;

    retire_valid_o[0] = !empty && rob_entries[head_id].done; 
    retire_valid_o[1] = retire_valid_o[0] && (next_head != tail) && rob_entries[next_head_id].done && !retire_lane0_redirect;

    retire_redirect_o[0] = retire_valid_o[0] && rob_entries[head_id].redirect_q;
    retire_redirect_o[1] = retire_valid_o[1] && rob_entries[next_head_id].redirect_q;

    // outputs for dispatch
    rob_ready_o[0] = !flush_i && (!full || retire_valid_o[0]); // can accept if not full or if going to retire or if about to flush 
    rob_ready_o[1] = !flush_i && (retire_valid_o[1] || (!full && ((next_tail != {~head[ROB_ID_W], head_id}) || retire_valid_o[0])));
end

always_ff @(posedge clk) begin
    if (rst) begin
        head <= '0; 
        tail <= '0;
    end else if (flush_i) begin
        head <= head_after_retire; 
        tail <= head_after_retire; 
    end else begin
        // accept new instruction into ROB
        if (rob_valid_i[0] && rob_ready_o[0]) begin
            tail <= next_tail; 
            for (integer lane = 0; lane < 2; lane++) begin
                if (rob_valid_i[lane] && rob_ready_o[lane]) begin
                    rob_entries[rob_id_o[lane]].reg_id <= reg_id_i[lane]; 
                    rob_entries[rob_id_o[lane]].p_reg_id <= p_reg_id_i[lane];
                    rob_entries[rob_id_o[lane]].done <= 1'b0;
                    rob_entries[rob_id_o[lane]].meta <= alloc_meta_i[lane];
                    rob_entries[rob_id_o[lane]].redirect_q <=
                        ((alloc_meta_i[lane].pc + 32'd4) != alloc_meta_i[lane].predicted_next_pc);
                end 
            end
            if (rob_valid_i[1] && rob_ready_o[1]) begin
                tail <= next_tail + 1'b1; 
            end
        end
        
        // mark instruction as complete in ROB 
        for (integer i = 0; i < NUM_WB_LANES; i++) begin
            if (complete_valid_i[i]) begin
                rob_entries[complete_packet_i[i].rob_id].done <= 1'b1; 
                rob_entries[complete_packet_i[i].rob_id].rs1_rdata <= complete_packet_i[i].rs1_data; 
                rob_entries[complete_packet_i[i].rob_id].rs2_rdata <= complete_packet_i[i].rs2_data;
                rob_entries[complete_packet_i[i].rob_id].rd_wdata <= (complete_packet_i[i].rd == 5'd0) ? 32'd0 : complete_packet_i[i].data; 
                rob_entries[complete_packet_i[i].rob_id].next_pc <= complete_packet_i[i].next_pc;
                rob_entries[complete_packet_i[i].rob_id].branch_taken <= complete_packet_i[i].branch_taken;
            end
        end

        if (branch_fire_i) begin
            rob_entries[branch_result_i.rob_id].redirect_q <=
                (branch_result_i.next_pc != rob_entries[branch_result_i.rob_id].meta.predicted_next_pc) ||
                ((rob_entries[branch_result_i.rob_id].meta.instr[6:0] == op_b_br) &&
                 (branch_result_i.branch_taken != rob_entries[branch_result_i.rob_id].meta.predicted_taken));
        end

        // retire instruction from ROB
        if (retire_valid_o[0]) begin
            head <= head_after_retire; // increment head by 1
        end
    end
end
endmodule