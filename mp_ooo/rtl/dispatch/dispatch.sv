module dispatch
    import rv32im_types::*;
(
    input  logic clk,
    input  logic rst,

    input  logic [1:0]  fifo_available_i,
    input  logic [FETCH_PACKET_W-1:0] fifo_data_i [2],
    output logic [1:0]  fifo_pop_o,

    input  logic [1:0] alloc_ready_i,
    input  rob_id_t    alloc_rob_id_i [2],
    output logic [1:0] alloc_valid_o,
    output logic [4:0] alloc_rd_o [2],
    output phys_id_t   alloc_phys_rd_o [2],
    output rob_meta_t  alloc_meta_o [2],

    input  logic [1:0]    issue_ready_i,
    output logic [1:0]    issue_valid_o,
    output issue_packet_t issue_packet_o [2],

    input  logic     redirect_i,
    input  phys_id_t committed_map_i [32],
    input  phys_id_t retire_phys_i [2],

    input  logic [1:0] load_ready_i,
    input  logic [1:0] store_ready_i,
    output logic [1:0] load_valid_o,
    output logic [1:0] store_valid_o,

    input  logic [NUM_WB_LANES-1:0] wb_valid_i,
    input  logic [4:0]              wb_rd_i [NUM_WB_LANES],
    input  phys_id_t                wb_pdst_i [NUM_WB_LANES],
    input  logic [1:0]              reclaim_valid_i,
    input  phys_id_t                reclaim_phys_i [2]
);
    decoded_t dec [2];
    fetch_packet_t fifo_packet [2];
    logic [4:0] rs1 [2], rs2 [2];
    phys_id_t ps1 [2], ps2 [2], free_phys [2];

    logic [1:0] src1_ready, src2_ready, free_available;
    logic [1:0] needs_phys, fire;
    logic [1:0] rename_valid, take;
    logic [1:0] is_load, is_store, dest_ready;
    logic restore_q;

    always_ff @(posedge clk) begin
        if (rst) begin
            restore_q <= 1'b0;
        end else begin
            restore_q <= redirect_i;
        end
    end

    for (genvar i = 0; i < 2; i++) begin
        assign fifo_packet[i] = fetch_packet_t'(fifo_data_i[i]);
        decode decoder (
            .instr_i   (fifo_packet[i].instr),
            .decoded_o (dec[i])
        );

        assign rs1[i] = dec[i].rs1;
        assign rs2[i] = dec[i].rs2;
        assign alloc_rd_o[i] = dec[i].rd;

        assign needs_phys[i] = (dec[i].rd != 5'd0);
        assign is_load[i] =    (dec[i].op == OP_LOAD);
        assign is_store[i] =   (dec[i].op == OP_STORE);
    end

    rat rename_table (
        .clk(clk), 
        .rst(rst),
        .restore_i(restore_q),
        .committed_map_i(committed_map_i),
        .rs1_i(rs1), 
        .rs2_i(rs2),
        .ps1_o(ps1), 
        .ps2_o(ps2),
        .src1_ready_o(src1_ready), 
        .src2_ready_o(src2_ready),
        .rename_valid_i(rename_valid),
        .rename_rd_i(alloc_rd_o), 
        .rename_pdst_i(alloc_phys_rd_o),
        .wb_valid_i(wb_valid_i),
        .wb_rd_i(wb_rd_i), 
        .wb_pdst_i(wb_pdst_i)
    );

    free_list physical_registers (
        .clk(clk), 
        .rst(rst),
        .restore_i(restore_q),
        .retire_phys_i(retire_phys_i),
        .available_o(free_available), 
        .phys_o(free_phys),
        .take_i(take),
        .reclaim_valid_i(reclaim_valid_i), 
        .reclaim_phys_i(reclaim_phys_i)
    );

    // always_comb begin
    //     if (is_load[0]) begin
    //         dest_ready[0] = load_ready_i[0];
    //     end else if (is_store[0]) begin
    //         dest_ready[0] = store_ready_i[0];
    //     end else begin
    //         dest_ready[0] = issue_ready_i[0];
    //     end

    //     if (is_load[1]) begin
    //         dest_ready[1] = is_load[0] ? load_ready_i[1] : load_ready_i[0];
    //     end else if (is_store[1]) begin
    //         dest_ready[1] = is_store[0] ? store_ready_i[1] : store_ready_i[0];
    //     end else begin
    //         dest_ready[1] = issue_ready_i[1];
    //     end
    // end

    always_comb begin
        if (is_load[0]) begin
            dest_ready[0] = load_ready_i[0];
        end else if (is_store[0]) begin
            dest_ready[0] = store_ready_i[0];
        end else begin
            dest_ready[0] = issue_ready_i[0];
        end

        if (is_load[1]) begin
            dest_ready[1] = !(is_load[0] || is_store[0]) && load_ready_i[0];
        end else if (is_store[1]) begin
            dest_ready[1] = !(is_load[0] || is_store[0]) && store_ready_i[0];
        end else begin
            // dest_ready[1] = (is_load[0] || is_store[0]) && issue_ready_i[0];
            dest_ready[1] = issue_ready_i[1];
        end
    end

    // oldest instruction gets the first use for the resources
    assign fire[0] = !rst && (fifo_available_i != 2'd0) && dec[0].supported &&
                  (!needs_phys[0] || free_available[0]) &&
                  alloc_ready_i[0] && dest_ready[0] &&
                  !redirect_i && !restore_q;

    // lane 1 can only fire if lane 0 is firing and it has resources
    assign fire[1] = fire[0] && (fifo_available_i == 2'd2) && dec[1].supported &&
                    (!needs_phys[1] || free_available[needs_phys[0]]) &&
                    alloc_ready_i[1] && dest_ready[1];
 
    // FIFO takes a count, ROB and dest. queues take lane-by-lane valid signals
    assign fifo_pop_o    = {1'b0, fire[0]} + {1'b0, fire[1]};
    assign alloc_valid_o = fire;
    assign issue_valid_o = fire & ~is_load & ~is_store;
    assign load_valid_o  = fire & is_load;
    assign store_valid_o = fire & is_store;

    assign alloc_phys_rd_o[0] = needs_phys[0] ? free_phys[0] : '0;
    assign alloc_phys_rd_o[1] = needs_phys[1] ? free_phys[needs_phys[0]] : '0;

    assign rename_valid = fire & needs_phys; // indexes instruction lanes
    assign take[0]      = rename_valid[0] || rename_valid[1]; // indexes free-list offers
    assign take[1]      = rename_valid[0] && rename_valid[1];

    always_comb begin
        for (integer i = 0; i < 2; i++) begin
            // save original PC and instruction for retirement
            alloc_meta_o[i] = fifo_packet[i];

            // save renamed operands and execution controls for issue queue
            issue_packet_o[i]            = '0;
            issue_packet_o[i].op         = dec[i].op;
            issue_packet_o[i].funct3     = dec[i].funct3;
            issue_packet_o[i].a_sel      = dec[i].a_sel;
            issue_packet_o[i].b_imm      = dec[i].b_imm;
            issue_packet_o[i].imm        = dec[i].imm;
            issue_packet_o[i].pc         = fifo_packet[i].pc;
            issue_packet_o[i].ps1        = ps1[i];
            issue_packet_o[i].ps2        = ps2[i];
            issue_packet_o[i].pdst       = alloc_phys_rd_o[i];
            issue_packet_o[i].src1_ready = src1_ready[i];
            issue_packet_o[i].src2_ready = src2_ready[i];
            issue_packet_o[i].rd         = dec[i].rd;
            issue_packet_o[i].rob_id     = alloc_rob_id_i[i];
        end
    end
endmodule : dispatch