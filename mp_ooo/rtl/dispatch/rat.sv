module rat
    import rv32im_types::*;
(
    input  logic clk,
    input  logic rst,

    input  logic     restore_i,
    input  phys_id_t committed_map_i [32],

    input  logic [4:0] rs1_i [2], rs2_i [2],
    output phys_id_t ps1_o [2], ps2_o [2],
    output logic [1:0] src1_ready_o, src2_ready_o,

    input  logic [1:0] rename_valid_i,
    input  logic [4:0] rename_rd_i [2],
    input  phys_id_t rename_pdst_i [2],

    input  logic [NUM_WB_LANES-1:0] wb_valid_i,
    input  logic [4:0] wb_rd_i [NUM_WB_LANES],
    input  phys_id_t wb_pdst_i [NUM_WB_LANES]
);
    // track architectural register's current physical ID and ready status
    phys_id_t map_q [32];
    logic [31:0] ready_q;

    always_comb begin
        for (integer i = 0; i < 2; i++) begin
            ps1_o[i] = map_q[rs1_i[i]];
            ps2_o[i] = map_q[rs2_i[i]];

            src1_ready_o[i] = ready_q[rs1_i[i]];
            src2_ready_o[i] = ready_q[rs2_i[i]]; 

            // if we have a matching writeback, source can be ready this cycle
            for (integer w = 0; w < NUM_WB_LANES; w++) begin
                if (wb_valid_i[w] && (wb_rd_i[w] == rs1_i[i]) && (wb_pdst_i[w] == ps1_o[i])) begin
                    src1_ready_o[i] = 1'b1;
                end
                if (wb_valid_i[w] && (wb_rd_i[w] == rs2_i[i]) && (wb_pdst_i[w] == ps2_o[i])) begin
                    src2_ready_o[i] = 1'b1;
                end
            end

            if (rs1_i[i] == 5'd0) begin
                ps1_o[i] = '0;
                src1_ready_o[i] = 1'b1;
            end
            if (rs2_i[i] == 5'd0) begin
                ps2_o[i] = '0;
                src2_ready_o[i] = 1'b1;
            end
        end

        // lane 1 reads lane 0's new tag if it uses lane 0's destination
        if (rename_valid_i[0] && (rename_rd_i[0] != 5'd0)) begin
            if (rs1_i[1] == rename_rd_i[0]) begin
                ps1_o[1] = rename_pdst_i[0];
                src1_ready_o[1] = 1'b0;
            end

            if (rs2_i[1] == rename_rd_i[0]) begin
                ps2_o[1] = rename_pdst_i[0];
                src2_ready_o[1] = 1'b0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer i = 0; i < 32; i++) begin // x0-x31 mapped to p0-p31, all ready
                map_q[i]   <= phys_id_t'(i); 
                ready_q[i] <= 1'b1;
            end
        end else if (restore_i) begin
            for (integer i = 0; i < 32; i++) begin // restoring committed register mappings
                map_q[i] <= committed_map_i[i];
            end
            ready_q <= '1;
        end else begin
            // ignore writeback for physical ID that is not current mapping (stale writeback)
            for (integer w = 0; w < NUM_WB_LANES; w++) begin
                if (wb_valid_i[w] && (wb_rd_i[w] != 5'd0) && (map_q[wb_rd_i[w]] == wb_pdst_i[w])) begin
                    ready_q[wb_rd_i[w]] <= 1'b1;
                end
            end

            // new mapping starts as not ready and takes priority over writeback
            // older rename applied first so if both write --> younger lane wins
            for (integer i = 0; i < 2; i++) begin
                if (rename_valid_i[i] && (rename_rd_i[i] != 5'd0)) begin
                    map_q[rename_rd_i[i]] <= rename_pdst_i[i];
                    ready_q[rename_rd_i[i]] <= 1'b0;
                end
            end
        end
    end
endmodule : rat