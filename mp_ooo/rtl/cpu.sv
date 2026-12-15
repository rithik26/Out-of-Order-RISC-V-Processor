module cpu
(
    input   logic               clk,
    input   logic               rst,

    output  logic   [31:0]      dram_addr,
    output  logic               dram_read,
    output  logic               dram_write,
    output  logic   [63:0]      dram_wdata,
    input   logic               dram_ready,

    input   logic   [31:0]      dram_raddr,
    input   logic   [63:0]      dram_rdata,
    input   logic               dram_rvalid

);   

import rv32im_types::*;

logic [31:0]  fetch_addr;
logic [3:0]   fetch_rmask;
logic [255:0] fetch_rdata;
logic         fetch_resp;

// Fetch to instruction FIFO
logic [2:0]  iq_enqueue_count;
logic [FETCH_PACKET_W-1:0] iq_enqueue_data [4];
logic [2:0]  iq_enqueue_space;

logic [1:0]  iq_dequeue;
logic [FETCH_PACKET_W-1:0] iq_dequeue_data [2];
logic [1:0]  iq_dequeue_available;

logic [31:0] cache_addr;
logic cache_read;
logic [255:0] cache_rdata; 
logic cache_resp;

// Branch predictor
logic                      predictor_lookup;
logic [31:0]               predictor_pc;
logic [GSHARE_INDEX_W-1:0] predictor_history;
logic                      predictor_initialized;
logic [3:0]                predictor_conditional;
logic [3:0]                predictor_taken;
logic [31:0]               predictor_target [4];
logic [GSHARE_INDEX_W-1:0] predictor_index [4];
logic [1:0]                predictor_train_drop;

// LSU to data cache
logic [31:0] dcache_ufp_addr; 
logic [3:0] dcache_ufp_rmask; 
logic [3:0] dcache_ufp_wmask; 
logic [31:0] dcache_ufp_wdata; 
logic [255:0] dcache_ufp_rdata; 
logic dcache_ufp_resp; 

// data cache to arbiter
logic [31:0] dcache_dfp_addr; 
logic dcache_dfp_read; 
logic dcache_dfp_write; 
logic [255:0] dcache_dfp_wdata; 
logic [255:0] dcache_dfp_rdata; 
logic dcache_dfp_resp;

// Arbiter to cacheline adapter
logic [31:0]  line_addr;
logic         line_read;
logic         line_write;
logic         line_resp;
logic [255:0] line_wdata;
logic [255:0] line_rdata;

// Dispatch to ROB
logic [1:0] rob_alloc_valid;
logic [1:0] rob_alloc_ready;
rob_id_t rob_alloc_id [2];
logic [4:0] rob_alloc_rd [2];
phys_id_t rob_alloc_phys [2];
rob_meta_t rob_alloc_meta [2];
logic rob_head_valid; 
rob_id_t rob_head_id; 

// Dispatch to issue queue
logic [1:0] dispatch_valid; 
logic [1:0] dispatch_ready; 
issue_packet_t dispatch_packet [2];
logic [1:0] dispatch_fu [2];

// Dispatch to load/store queues
logic [1:0] lq_ready, lq_valid;
logic [1:0] sq_ready, sq_valid;
logic lq_room, sq_room; 

// calder adding for tying together
logic iq_dispatch_ready;
logic [1:0] mem_dispatch_valid;
issue_packet_t iq_dispatch_packet;
issue_packet_t lsq_dispatch_packet;

// lsq to lsu
logic lsq_valid; 
logic lsu_req_ready; 
issue_packet_t lsq_packet; 

// prf read port
logic lsu_operands_ready; 
logic lsu_issue_select; 
logic iq_issue_select; 

// issue queue sending to execution
logic issue_valid;
logic [1:0] issue_fu; 
issue_packet_t issue_packet;
phys_id_t issue_ps1, issue_ps2; 

// PRF values
logic [31:0] rs1_data, rs2_data; 
logic [NUM_PHYS_REGS-1:0] busy_list; 

logic alu_ready, mul_ready, div_ready, branch_ready;
logic alu_room, mul_room, branch_room, div_idle;
logic [3:0] live_ready;
assign live_ready = {branch_ready, div_ready, mul_ready, alu_ready};
logic execute_reset;  
// phys_id_t prf_read_ids[2]; 
// logic [31:0] prf_read_data [2];
phys_id_t prf_read_ids[6]; // changed from 4 to 6
logic [31:0] prf_read_data [6];

// From writeback
logic wb_valid [NUM_WB_LANES];
wb_packet_t wb_packet [NUM_WB_LANES]; 

logic [NUM_WB_LANES-1:0] wb_valid_packed; 
logic [4:0] wb_rd [NUM_WB_LANES];
phys_id_t wb_pdst [NUM_WB_LANES];
logic prf_write_valid [NUM_WB_LANES]; 
logic [31:0] prf_write_data [NUM_WB_LANES]; 

wb_packet_t alu_wb_packet; 
wb_packet_t mul_wb_packet;
wb_packet_t div_wb_packet; 
wb_packet_t branch_wb_packet;
wb_packet_t lsu_wb_packet; 

logic alu_wb_valid, mul_wb_valid, div_wb_valid, branch_wb_valid, lsu_wb_valid; 
logic alu_wb_ready, mul_wb_ready, div_wb_ready, branch_wb_ready, lsu_wb_ready; 

logic [31:0] lsu_mem_addr, lsu_mem_rdata, lsu_mem_wdata; 
logic [3:0] lsu_mem_rmask, lsu_mem_wmask; 

// logic [3:0] retire_mem_rmask, retire_mem_wmask; // wiring up initial test with new signals
// the new signals in question
logic [3:0] retire_mem_rmask [2];
logic [3:0] retire_mem_wmask [2];
logic [31:0] retire_mem_addr [2];
logic [31:0] retire_mem_rdata [2];
logic [31:0] retire_mem_wdata [2];

// ROB to retirement
logic [1:0] retire_valid;
logic [4:0] retire_rd [2];
phys_id_t retire_phys [2];
rob_meta_t retire_meta [2];
logic [31:0] retire_rs1_data [2];
logic [31:0] retire_rs2_data [2];
logic [31:0] retire_rd_wdata [2];

logic [63:0] retire_order_base; 
logic [63:0] retire_order [2]; 
logic [4:0] retire_rs1_addr [2]; 
logic [4:0] retire_rs2_addr [2]; 
logic [31:0] retire_next_pc [2]; 
logic [31:0] retire_next_pc_conditional [2]; 
logic redirect_pc_valid;
logic [31:0] redirect_pc; 
logic [1:0] retire_redirect; 
logic [1:0] retire_branch_taken;
logic [GSHARE_INDEX_W-1:0] committed_history;
logic [GSHARE_INDEX_W-1:0] committed_history_next;

// LSU to data cache
logic dcache_ufp_req_valid; 
logic dcache_ufp_req_ready;
logic [1:0] dcache_ufp_req_id; 
logic [1:0] dcache_ufp_resp_id; 

// dcache to arbiter
logic dcache_dfp_req_id; 
logic dcache_dfp_req_ready;
logic dcache_dfp_resp_id;
logic dcache_dfp_resp_ready; 

// arbiter to cacheline adapter
logic [1:0] line_req_id; 
logic line_req_ready;
logic [1:0] line_resp_id; 
logic line_resp_ready; 

// Retirement to free list
logic [1:0] reclaim_valid;
phys_id_t reclaim_phys [2];

phys_id_t committed_map [32]; // RRAT to dispatch (redirect recovery)

// writeback assignments
for (genvar w = 0; w < NUM_WB_LANES; w++) begin: gen_wb_assignments
    assign wb_valid_packed[w] = wb_valid[w]; 
    assign wb_rd[w] = wb_packet[w].rd; 
    assign wb_pdst[w] = wb_packet[w].pdst; 
    assign prf_write_valid[w] = wb_valid[w] && (wb_pdst[w] != '0);
    assign prf_write_data[w] = wb_packet[w].data; 
end



always_comb begin
    for (integer i = 0; i < 2; i++) begin
        case (dispatch_packet[i].op)
            OP_MUL, OP_MULH, OP_MULHSU, OP_MULHU: begin
                dispatch_fu[i] = 2'd1; 
            end

            OP_DIV, OP_DIVU, OP_REM, OP_REMU: begin
                dispatch_fu[i] = 2'd2; 
            end 

            OP_BRANCH, OP_JAL, OP_JALR: begin
                dispatch_fu[i] = 2'd3; 
            end

            default: begin
                dispatch_fu[i] = 2'd0; 
            end
        endcase
    end
end 

logic [NUM_PHYS_REGS-1:0] iq_busy_next;
always_comb begin
    iq_busy_next = busy_list;
    if (rst || redirect_pc_valid) begin
        iq_busy_next = '0; 
    end else begin
        for (integer w = 0; w < NUM_WB_LANES; w++) begin
            if (prf_write_valid[w]) begin
                iq_busy_next[wb_pdst[w]] = 1'b0; 
            end 
        end

        for (integer lane = 0; lane < 2; lane++) begin
            if (rob_alloc_valid[lane] && rob_alloc_ready[lane] && (rob_alloc_phys[lane] != '0)) begin 
                iq_busy_next[rob_alloc_phys[lane]] = 1'b1; 
            end 
        end
    end
end


always_ff @(posedge clk) busy_list <= iq_busy_next;
assign retire_order[0] = retire_order_base; 
assign retire_order[1] = retire_order_base + 64'd1; 

always_ff @(posedge clk) begin
    if (rst) begin
        retire_order_base <= '0;
    end else if (retire_valid[1]) begin
        retire_order_base <= retire_order_base + 64'd2;
    end else if (retire_valid[0]) begin
        retire_order_base <= retire_order_base + 64'd1;
    end
end 

always_comb begin
    for (integer lane = 0; lane < 2; lane++) begin
        retire_rs1_addr[lane] = 5'd0; 
        retire_rs2_addr[lane] = 5'd0;

        case (retire_meta[lane].instr[6:0])
            op_b_reg, op_b_br, op_b_store: begin
                retire_rs1_addr[lane] = retire_meta[lane].instr[19:15]; 
                retire_rs2_addr[lane] = retire_meta[lane].instr[24:20]; 
            end

            op_b_imm, op_b_load, op_b_jalr: begin
                retire_rs1_addr[lane] = retire_meta[lane].instr[19:15]; 
            end 

            default: begin end
        endcase 
    end 
end

always_comb begin
    for (integer lane = 0; lane < 2; lane++) begin
        case(retire_meta[lane].instr[6:0])
            op_b_br, op_b_jalr, op_b_jal: 
                retire_next_pc[lane] = retire_next_pc_conditional[lane];
            default: 
                retire_next_pc[lane] = retire_meta[lane].pc + 32'd4;
        endcase

    end
end

// assign retire_mem_rmask = (retire_valid && retire_meta.instr[6:0] == op_b_load) ? lsu_mem_rmask : 4'b0000; // commenting out for now
// assign retire_mem_wmask = (retire_valid && retire_meta.instr[6:0] == op_b_store) ? lsu_mem_wmask: 4'b0000; 
// Keep memory trace data until the owning ROB entry retires.
typedef struct packed {
    logic [31:0] addr, rdata, wdata;
    logic [3:0] rmask, wmask;
} mem_trace_t;
mem_trace_t mem_trace_q [ROB_SIZE];

always_ff @(posedge clk) begin
    if (!rst && !redirect_pc_valid && lsu_wb_valid && lsu_wb_ready)
        mem_trace_q[lsu_wb_packet.rob_id] <= {lsu_mem_addr, lsu_mem_rdata,
            lsu_mem_wdata, lsu_mem_rmask, lsu_mem_wmask};
end

for (genvar lane = 0; lane < 2; lane++) begin : gen_retire_mem
    rob_id_t trace_id;
    assign trace_id = rob_head_id + rob_id_t'($unsigned(lane));
    logic is_load;
    logic is_store;

    assign is_load = retire_valid[lane] && (retire_meta[lane].instr[6:0] == op_b_load);
    assign is_store = retire_valid[lane] && (retire_meta[lane].instr[6:0] == op_b_store);

    assign retire_mem_rmask[lane] = is_load ? mem_trace_q[trace_id].rmask : '0;
    assign retire_mem_wmask[lane] = is_store ? mem_trace_q[trace_id].wmask : '0;
    assign retire_mem_addr[lane] = (is_load || is_store) ? mem_trace_q[trace_id].addr : '0;
    assign retire_mem_rdata[lane] = is_load ? mem_trace_q[trace_id].rdata : '0;
    assign retire_mem_wdata[lane] = is_store ? mem_trace_q[trace_id].wdata : '0;
end

assign redirect_pc_valid = |retire_redirect; 
assign redirect_pc = retire_redirect[0] ? retire_next_pc[0] : retire_next_pc[1];

// shift in actual outcomes of retiring conditional branches
always_comb begin
    committed_history_next = committed_history;

    for (integer lane = 0; lane < 2; lane++) begin
        if (retire_valid[lane] && (retire_meta[lane].instr[6:0] == op_b_br)) begin
            committed_history_next = {committed_history_next[GSHARE_INDEX_W-2:0], retire_branch_taken[lane]};
        end
    end
end

always_ff @(posedge clk) begin
    if (rst) begin
        committed_history <= '0;
    end else begin
        committed_history <= committed_history_next;
    end
end

// recovery
assign execute_reset = rst || redirect_pc_valid; 

logic lsq_operands_ready;
assign lsu_operands_ready = lsq_operands_ready; 

assign lsu_issue_select = lsq_valid && lsu_req_ready; 
// assign iq_issue_select = issue_valid && !lsu_issue_select; 

// assign prf_read_ids[0] = lsu_issue_select ? lsq_packet.ps1 : issue_ps1; 
// assign prf_read_ids[1] = lsu_issue_select ? lsq_packet.ps2 : issue_ps2; 
// moved down assignments

assign rs1_data = prf_read_data[0]; 
assign rs2_data = prf_read_data[1]; 

fetch fetch_stage (
    .clk          (clk),
    .rst          (rst),

    .cache_addr   (fetch_addr),
    .cache_rmask  (fetch_rmask),
    .cache_rdata  (fetch_rdata),
    .cache_resp   (fetch_resp),

    .fifo_space    (iq_enqueue_space),
    .enqueue_count (iq_enqueue_count),
    .enqueue_data  (iq_enqueue_data),

    .redirect_i         (redirect_pc_valid),
    .redirect_pc_i      (redirect_pc),
    .redirect_history_i (committed_history_next),

    .lookup_o                 (predictor_lookup),
    .lookup_pc_o              (predictor_pc),
    .lookup_history_o         (predictor_history),
    .predictor_initialized_i  (predictor_initialized),
    .lane_is_branch           (predictor_conditional),
    .lane_predicted_taken     (predictor_taken),
    .lane_target              (predictor_target),
    .lane_index               (predictor_index)
);

branch_predictor predictor (
    .clk              (clk),
    .rst              (rst),

    .lookup_i         (predictor_lookup),
    .pc_i             (predictor_pc),
    .history_i        (predictor_history),
    .initialized_o    (predictor_initialized),
    .conditional_o    (predictor_conditional),
    .taken_o          (predictor_taken),
    .target_o         (predictor_target),
    .index_o          (predictor_index),

    .retire_valid_i   (retire_valid),
    .retire_meta_i    (retire_meta),
    .retire_taken_i   (retire_branch_taken),
    .retire_next_pc_i (retire_next_pc),
    .train_drop_o     (predictor_train_drop)
);

i_fifo #(
    .WIDTH (FETCH_PACKET_W),
    .DEPTH (16)
) instruction_queue (
    .clk          (clk),
    .rst          (rst),
    .flush        (redirect_pc_valid),
    .enqueue_count     (iq_enqueue_count),
    .enqueue_data      (iq_enqueue_data),
    .enqueue_space     (iq_enqueue_space),
    .dequeue_count     (iq_dequeue),
    .dequeue_data      (iq_dequeue_data),
    .dequeue_available (iq_dequeue_available)
);

// cache instruction_cache (
sweep_icache instruction_cache (
    .clk (clk), 
    .rst (rst), 
    
    .ufp_addr  (fetch_addr), // fetch address 
    .ufp_rmask (fetch_rmask), // fetch rmask
    .ufp_wmask (4'b0000), 
    .ufp_rdata (fetch_rdata), // fetch read data
    .ufp_wdata (32'b0),
    .ufp_resp  (fetch_resp), // fetch outwards response

    .dfp_addr  (cache_addr), 
    .dfp_read  (cache_read), 
    .dfp_write (), 
    .dfp_rdata (cache_rdata),
    .dfp_wdata (),
    .dfp_resp  (cache_resp)
); 

cache data_cache (
    .clk (clk), 
    .rst (rst), 
    
    // lsu to data cache
    .ufp_addr  (dcache_ufp_addr), // fetch address 
    .ufp_rmask (dcache_ufp_rmask), // fetch rmask
    .ufp_wmask (dcache_ufp_wmask), 
    .ufp_rdata (dcache_ufp_rdata), // fetch read data
    .ufp_wdata (dcache_ufp_wdata),
    .ufp_resp  (dcache_ufp_resp), // fetch outwards response
    .ufp_req_valid (dcache_ufp_req_valid), 
    .ufp_req_ready (dcache_ufp_req_ready), 
    .ufp_req_id (dcache_ufp_req_id), 
    .ufp_resp_id (dcache_ufp_resp_id), 

    .dfp_addr  (dcache_dfp_addr), 
    .dfp_read  (dcache_dfp_read), 
    .dfp_write (dcache_dfp_write), 
    .dfp_rdata (dcache_dfp_rdata),
    .dfp_wdata (dcache_dfp_wdata),
    .dfp_resp  (dcache_dfp_resp), 
    .dfp_req_id (dcache_dfp_req_id), 
    .dfp_req_ready (dcache_dfp_req_ready), 
    .dfp_resp_id (dcache_dfp_resp_id), 
    .dfp_resp_ready (dcache_dfp_resp_ready)
);

cache_arbiter memory_arbiter (
    .clk        (clk),
    .rst        (rst),

    .ic_addr    (cache_addr),
    .ic_read    (cache_read),
    .ic_rdata   (cache_rdata),
    .ic_resp    (cache_resp),

    .dc_addr    (dcache_dfp_addr),
    .dc_read    (dcache_dfp_read),
    .dc_write   (dcache_dfp_write),
    .dc_wdata   (dcache_dfp_wdata),
    .dc_rdata   (dcache_dfp_rdata),
    .dc_resp    (dcache_dfp_resp),
    .dc_req_id (dcache_dfp_req_id), 
    .dc_req_ready (dcache_dfp_req_ready),
    .dc_resp_id (dcache_dfp_resp_id), 
    .dc_resp_ready (dcache_dfp_resp_ready),

    .line_addr  (line_addr),
    .line_read  (line_read),
    .line_write (line_write),
    .line_wdata (line_wdata),
    .line_rdata (line_rdata),
    .line_resp  (line_resp), 
    .line_req_id (line_req_id), 
    .line_req_ready (line_req_ready), 
    .line_resp_id (line_resp_id), 
    .line_resp_ready (line_resp_ready)
);

cacheline_adapter adapter (
    .clk (clk), 
    .rst (rst), 
    // cache side signals
    .ufp_addr  (line_addr),
    .ufp_read  (line_read),
    .ufp_write (line_write),
    .ufp_wdata (line_wdata),
    .ufp_rdata (line_rdata), 
    .ufp_resp  (line_resp),
    .ufp_req_id (line_req_id), 
    .ufp_req_ready (line_req_ready), 
    .ufp_resp_id (line_resp_id), 
    .ufp_resp_ready (line_resp_ready), 

    // memory side signals
    .dfp_addr (dram_addr), 
    .dfp_read (dram_read), 
    .dfp_write (dram_write), 
    .dfp_wdata (dram_wdata), 
    .dfp_rdata (dram_rdata), 
    .dfp_raddr (dram_raddr), 
    .dfp_ready (dram_ready), 
    .dfp_rvalid (dram_rvalid)
); 

dispatch dispatch_stage (
    .clk                  (clk),
    .rst                  (rst),

    .fifo_available_i     (iq_dequeue_available),
    .fifo_data_i          (iq_dequeue_data),
    .fifo_pop_o           (iq_dequeue),

    .alloc_ready_i        (rob_alloc_ready),
    .alloc_rob_id_i       (rob_alloc_id),
    .alloc_valid_o        (rob_alloc_valid),
    .alloc_rd_o           (rob_alloc_rd),
    .alloc_phys_rd_o      (rob_alloc_phys),
    .alloc_meta_o         (rob_alloc_meta),

    .issue_ready_i        (dispatch_ready),
    .issue_valid_o        (dispatch_valid),
    .issue_packet_o       (dispatch_packet),

    .redirect_i           (redirect_pc_valid),
    .committed_map_i      (committed_map),
    .retire_phys_i        (retire_phys),

    .load_ready_i         (lq_ready),
    .store_ready_i        (sq_ready),
    .load_valid_o         (lq_valid),
    .store_valid_o        (sq_valid),

    .wb_valid_i           (wb_valid_packed),
    .wb_rd_i              (wb_rd),
    .wb_pdst_i            (wb_pdst),

    .reclaim_valid_i      (reclaim_valid),
    .reclaim_phys_i       (reclaim_phys)
);

logic [3:0] q_room, q_valid, q_grant, q_candidate_valid;
phys_id_t q_ps1 [4], q_ps2 [4];
issue_packet_t q_packet [4];

logic lane0_mem;
logic [1:0] special_sel, special_first_q;
logic special_valid;
logic special_read_active;

assign special_read_active = |q_candidate_valid[3:1];


assign prf_read_ids[0] = q_ps1[0];
assign prf_read_ids[1] = q_ps2[0];
assign prf_read_ids[2] = lsq_packet.ps1;
assign prf_read_ids[3] = lsq_packet.ps2;
assign prf_read_ids[4] = special_read_active ? q_ps1[special_sel] : '0;
assign prf_read_ids[5] = special_read_active ? q_ps2[special_sel] : '0;

// assign lq_ready = lsq_dispatch_ready; 
// assign sq_ready = lsq_dispatch_ready; 

// assign dispatch_ready = {1'b0, iq_dispatch_ready};
assign lane0_mem = (dispatch_packet[0].op == OP_LOAD) || (dispatch_packet[0].op == OP_STORE);
assign dispatch_ready[0] = q_room[dispatch_fu[0]];
assign dispatch_ready[1] = q_room[dispatch_fu[1]] && (lane0_mem || dispatch_fu[1] != dispatch_fu[0]);
assign lq_ready = {1'b0, lq_room};
assign sq_ready = {1'b0, sq_room};

assign mem_dispatch_valid = lq_valid | sq_valid;
// assign iq_dispatch_packet = dispatch_valid[1] ? dispatch_packet[1] : dispatch_packet[0];
assign lsq_dispatch_packet = mem_dispatch_valid[1] ? dispatch_packet[1] : dispatch_packet[0];

lsq memory_queue (
    .clk (clk), 
    .rst (rst), 
    .flush_i (redirect_pc_valid), 
    // .dispatch_valid_i (lq_valid || sq_valid), 
    // .dispatch_ready_o (lsq_dispatch_ready), 
    // .dispatch_packet_i (dispatch_packet),
    .dispatch_valid_i (|mem_dispatch_valid), // OR all bits for 1 bit result tied as signal
    .load_room_o (lq_room),
    .store_room_o (sq_room),
    .busy_i (iq_busy_next),
    .head_valid_i (rob_head_valid),
    .head_id_i (rob_head_id),
    .base_data_i (prf_read_data[2]),
    .dispatch_packet_i (lsq_dispatch_packet),
    .lsu_valid_o (lsq_valid), 
    .lsu_ready_i (lsu_req_ready), 
    .lsu_packet_o (lsq_packet),
    .operands_ready_o (lsq_operands_ready)
); 


// issue_queue reservation_station (
//     .clk (clk), 
//     .rst (rst), 
//     .flush_i (redirect_pc_valid), 

//     // .dispatch_valid_i (dispatch_valid), 
//     // .dispatch_ready_o (dispatch_ready), 
//     // .dispatch_psrc1_i (dispatch_packet.ps1), 
//     // .dispatch_psrc2_i (dispatch_packet.ps2),
//     // .dispatch_src_used_i ({!dispatch_packet.b_imm, (dispatch_packet.a_sel == A_REG)}),
//     // .dispatch_fu_i (dispatch_fu), 
//     // .dispatch_payload_i (dispatch_packet), 

//     .dispatch_valid_i (|dispatch_valid), // again, an OR reduction
//     .dispatch_ready_o (iq_dispatch_ready),
//     .dispatch_psrc1_i (iq_dispatch_packet.ps1),
//     .dispatch_psrc2_i (iq_dispatch_packet.ps2),
//     .dispatch_src_used_i ({!iq_dispatch_packet.b_imm, (iq_dispatch_packet.a_sel == A_REG)}),
//     .dispatch_fu_i (dispatch_valid[1] ? dispatch_fu[1] : dispatch_fu[0]),
//     .dispatch_payload_i (iq_dispatch_packet),

//     .busy_i (busy_list), 
//     .fu_ready_i ({branch_room, div_idle, mul_room, alu_room}), 
//     .issue_grant_i (!lsu_issue_select && live_ready[issue_fu]), // will need to change this once we add multiple IQ'sjj

//     .issue_valid_o (issue_valid), 
//     .issue_psrc1_o (issue_ps1), 
//     .issue_psrc2_o (issue_ps2), 
//     .issue_fu_o (issue_fu), 
//     .issue_payload_o (issue_packet)
// ); 

logic alu_accept;
logic [NUM_PHYS_REGS-1:0] alu_wakeup, alu_iq_busy;
logic [31:0] alu_op1, alu_op2;
assign alu_accept = q_valid[0] && (!alu_wb_valid || alu_wb_ready);
always_comb begin
    alu_wakeup = '0;
    if (alu_accept && (q_packet[0].pdst != '0))
        alu_wakeup[q_packet[0].pdst] = 1'b1;
end
assign alu_iq_busy = iq_busy_next & ~alu_wakeup;
assign alu_op1 = (alu_wb_valid && (alu_wb_packet.pdst != '0) && (alu_wb_packet.pdst == q_ps1[0])) ? alu_wb_packet.data : prf_read_data[0];
assign alu_op2 = (alu_wb_valid && (alu_wb_packet.pdst != '0) && (alu_wb_packet.pdst == q_ps2[0])) ? alu_wb_packet.data : prf_read_data[1];

for (genvar q = 0; q < 4; q++) begin : gen_fu_iq
    localparam logic [1:0] FU_ID = 2'($unsigned(q));
    localparam integer Q_DEPTH = (q == 0) ? 8 : 2;

    logic from0, from1;
    issue_packet_t incoming;

    assign from0 = dispatch_valid[0] && (dispatch_fu[0] == FU_ID);
    assign from1 = dispatch_valid[1] && (dispatch_fu[1] == FU_ID);
    assign incoming = from1 ? dispatch_packet[1] : dispatch_packet[0];

    issue_queue #(
        .DEPTH(Q_DEPTH)
        ) iq (
        .clk                 (clk),
        .rst                 (rst),
        .flush_i             (redirect_pc_valid),
        .dispatch_valid_i    (from0 || from1),
        .dispatch_ready_o    (q_room[q]),
        .dispatch_psrc1_i    (incoming.ps1),
        .dispatch_psrc2_i    (incoming.ps2),
        .dispatch_src_used_i ({!incoming.b_imm, (incoming.a_sel == A_REG)}),
        .dispatch_fu_i       (FU_ID),
        .dispatch_payload_i  (incoming),
        .busy_i ((q == 0) ? alu_iq_busy : iq_busy_next),
        .fu_ready_i          ({branch_room, div_idle, mul_room, alu_room}),
        .issue_grant_i       (q_grant[q]),
        .issue_valid_o       (q_valid[q]),
        .issue_candidate_valid_o (q_candidate_valid[q]),
        .issue_psrc1_o       (q_ps1[q]),
        .issue_psrc2_o       (q_ps2[q]),
        .issue_fu_o          (),
        .issue_payload_o     (q_packet[q])
    );
end


always_comb begin
    case (special_first_q)
        2'd2:    special_sel = q_candidate_valid[2] ? 2'd2 : q_candidate_valid[3] ? 2'd3 : 2'd1;
        2'd3:    special_sel = q_candidate_valid[3] ? 2'd3 : q_candidate_valid[1] ? 2'd1 : 2'd2;
        default: special_sel = q_candidate_valid[1] ? 2'd1 : q_candidate_valid[2] ? 2'd2 : 2'd3;
    endcase
end

assign special_valid = |q_valid[3:1];

assign q_grant[0] = !execute_reset && alu_ready;
assign q_grant[1] = !execute_reset && special_valid && (special_sel == 2'd1) && mul_ready;
assign q_grant[2] = !execute_reset && special_valid && (special_sel == 2'd2) && div_ready;
assign q_grant[3] = !execute_reset && special_valid && (special_sel == 2'd3) && branch_ready;

always_ff @(posedge clk) begin
    if (execute_reset)
        special_first_q <= 2'd1;
    else if (|(q_valid[3:1] & q_grant[3:1]))
        special_first_q <= (special_sel == 2'd3) ? 2'd1 : special_sel + 2'd1;
end


prf #(
    .NUM_P_REGS (NUM_PHYS_REGS), 
    // .NUM_READ_PORTS (2)
    .NUM_READ_PORTS(6),
    .NUM_WRITE_PORTS(NUM_WB_LANES)
) physical_register_file (
    .clk (clk), 
    .rst (rst), 

    .read_id_i (prf_read_ids), 
    .read_data_o (prf_read_data), 

    .write_valid_i (prf_write_valid), 
    .write_id_i (wb_pdst), 
    .write_data_i (prf_write_data)
); 

alu alu_fu (
    .clk (clk), 
    .rst (execute_reset), 

    // .req_valid_i (iq_issue_select && (issue_fu == 2'd0)),
    .req_valid_i(!execute_reset && q_valid[0]), 
    .req_ready_o (alu_ready), 
    // .req_packet_i (issue_packet), 
    .req_packet_i(q_packet[0]),
    // .req_rs1_i (rs1_data),
    .req_rs1_i (alu_op1), 
    // .req_rs2_i (rs2_data), 
    .req_rs2_i (alu_op2), 

    .res_valid_o (alu_wb_valid), 
    .res_ready_i (alu_wb_ready), 
    .res_packet_o (alu_wb_packet)
); 

mul_unit mul_fu (
    .clk (clk), 
    .rst (execute_reset), 

    // .req_valid_i (iq_issue_select && (issue_fu == 2'd1)),
    .req_valid_i (!execute_reset && q_valid[1] && special_sel == 2'd1), 
    .req_ready_o (mul_ready), 
    // .req_packet_i (issue_packet),
    .req_packet_i (q_packet[1]), 
    // .req_rs1_i (rs1_data),
    .req_rs1_i (prf_read_data[4]),
    // .req_rs2_i (rs2_data),
    .req_rs2_i (prf_read_data[5]),
    
    .res_valid_o (mul_wb_valid), 
    .res_ready_i (mul_wb_ready),
    .res_packet_o (mul_wb_packet)
); 

div_unit div_fu (
    .clk (clk), 
    .rst (execute_reset), 

    // .req_valid_i (iq_issue_select && (issue_fu == 2'd2)),
    .req_valid_i (!execute_reset && q_valid[2] && special_sel == 2'd2),
    .req_ready_o (div_ready),
    .idle_for_issue_o (div_idle),
    // .req_packet_i (issue_packet),
    .req_packet_i (q_packet[2]),
    // .req_rs1_i (rs1_data),
    // .req_rs2_i (rs2_data),
    .req_rs1_i (prf_read_data[4]),
    .req_rs2_i (prf_read_data[5]),

    .res_valid_o (div_wb_valid),
    .res_ready_i (div_wb_ready),
    .res_packet_o (div_wb_packet)
); 

branch_unit branch_fu (
    .clk (clk), 
    .rst (execute_reset), 
    // .req_valid_i (iq_issue_select && (issue_fu == 2'd3)), 
    .req_valid_i (!execute_reset && q_valid[3] && special_sel == 2'd3),
    .capture_i (q_valid[3] && special_sel == 2'd3),
    .req_ready_o (branch_ready), 
    // .req_packet_i (issue_packet), 
    .req_packet_i (q_packet[3]),
    // .req_rs1_i (rs1_data), 
    // .req_rs2_i (rs2_data), 
    .req_rs1_i (prf_read_data[4]),
    .req_rs2_i (prf_read_data[5]),
    .res_valid_o (branch_wb_valid), 
    .res_ready_i (branch_wb_ready), 
    .res_packet_o (branch_wb_packet)
); 

lsu load_store_unit (
    .clk (clk), 
    .rst (rst), 
    .flush_i (redirect_pc_valid), 
    .req_valid_i (lsq_valid), 
    .req_ready_o (lsu_req_ready), 
    .req_packet_i (lsq_packet), 
    // .req_rs1_i (rs1_data), 
    // .req_rs2_i (rs2_data),
    .req_rs1_i (prf_read_data[2]),
    .req_rs2_i (prf_read_data[3]), 
    .operands_ready_i (lsu_operands_ready),
    .rob_head_valid_i (rob_head_valid), 
    .rob_head_id_i (rob_head_id),
    .ufp_req_valid (dcache_ufp_req_valid),
    .ufp_req_ready (dcache_ufp_req_ready),
    .ufp_req_id (dcache_ufp_req_id),
    .ufp_resp_id (dcache_ufp_resp_id),
    .ufp_addr (dcache_ufp_addr), 
    .ufp_rmask (dcache_ufp_rmask), 
    .ufp_wmask (dcache_ufp_wmask), 
    .ufp_wdata (dcache_ufp_wdata), 
    .ufp_rdata (dcache_ufp_rdata), 
    .ufp_resp (dcache_ufp_resp), 
    .res_valid_o (lsu_wb_valid), 
    .res_ready_i (lsu_wb_ready), 
    .res_packet_o (lsu_wb_packet), 
    .mem_addr_o (lsu_mem_addr), 
    .mem_rmask_o (lsu_mem_rmask), 
    .mem_wmask_o (lsu_mem_wmask), 
    .mem_rdata_o (lsu_mem_rdata), 
    .mem_wdata_o (lsu_mem_wdata)
); 

rob reorder_buffer (
    .clk                  (clk),
    .rst                  (rst),
    .flush_i (redirect_pc_valid), 

    .rob_valid_i          (rob_alloc_valid),
    .rob_ready_o          (rob_alloc_ready),
    .rob_id_o             (rob_alloc_id),
    .reg_id_i             (rob_alloc_rd),
    .p_reg_id_i           (rob_alloc_phys),
    .alloc_meta_i         (rob_alloc_meta),

    .branch_fire_i        (branch_wb_valid && branch_wb_ready),
    .branch_result_i      (branch_wb_packet),
    .retire_redirect_o    (retire_redirect),
    .complete_valid_i     (wb_valid),
    .complete_packet_i    (wb_packet),

    .retire_valid_o       (retire_valid),
    .retire_reg_id_o      (retire_rd),
    .retire_p_reg_id_o    (retire_phys),
    .retire_meta_o        (retire_meta), 
    .retire_rs1_data_o (retire_rs1_data), 
    .retire_rs2_data_o (retire_rs2_data), 
    .retire_rd_wdata_o (retire_rd_wdata), 
    .head_valid_o (rob_head_valid), 
    .head_rob_id_o (rob_head_id), 
    .retire_next_pc_rvfi (retire_next_pc_conditional),
    .retire_branch_taken_o (retire_branch_taken)
);

rrat retirement_mapping (
    .clk (clk), 
    .rst (rst), 

    .retire_valid_i (retire_valid), 
    .retire_reg_id_i (retire_rd), 
    .retire_p_reg_id_i (retire_phys), 

    .free_valid_o (reclaim_valid), 
    .free_p_reg_id_o (reclaim_phys),
    .committed_map_o (committed_map)
); 

writeback wb_arbiter (
    .flush_i (redirect_pc_valid),
    .alu_room_o (alu_room),
    .mul_room_o (mul_room),
    .branch_room_o (branch_room),
    .clk (clk), 
    .rst (rst), 

    .alu_valid_i (alu_wb_valid), 
    .alu_packet_i (alu_wb_packet),
    .alu_ready_o (alu_wb_ready), 

    .div_valid_i (div_wb_valid), 
    .div_packet_i (div_wb_packet),
    .div_ready_o (div_wb_ready),

    .mul_valid_i (mul_wb_valid),
    .mul_packet_i (mul_wb_packet),
    .mul_ready_o (mul_wb_ready),

    .branch_valid_i (branch_wb_valid), 
    .branch_packet_i (branch_wb_packet), 
    .branch_ready_o (branch_wb_ready),

    .lsu_valid_i (lsu_wb_valid), 
    .lsu_packet_i (lsu_wb_packet), 
    .lsu_ready_o (lsu_wb_ready), 

    .wb_valid_o (wb_valid), 
    .wb_packet_o (wb_packet)
); 
endmodule : cpu