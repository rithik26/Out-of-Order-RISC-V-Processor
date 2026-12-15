module predictor_bank #(
    parameter logic IS_BTB = 1'b0, // changed from bit to logic cause bit is a forbidden word
    localparam integer ADDR_W = IS_BTB ? 4 : 6,
    localparam integer DATA_W = IS_BTB ? 57 : 2
) (
    input  logic clk,
    input  logic rst,
    // port 0 - training read/write or PHT initializing
    input  logic              write_i,
    input  logic [ADDR_W-1:0] rw_addr_i,
    input  logic [DATA_W-1:0] write_data_i,
    output logic [DATA_W-1:0] train_data_o,
    // port 1 - fetch lookup
    input  logic              lookup_i,
    input  logic [ADDR_W-1:0] lookup_addr_i,
    output logic [DATA_W-1:0] lookup_data_o
);

    logic [DATA_W-1:0] sram_data;
    logic [DATA_W-1:0] sram_train_data;
    logic              train_bypass;
    logic              last_write;
    logic [ADDR_W-1:0] last_addr;
    logic [DATA_W-1:0] last_data;
    logic              match_new;
    logic              match_old;
    logic              read_enable;
    logic              bypass;
    logic [DATA_W-1:0] bypass_data;

    // SRAM model captures writes on one edge and applies them on next
    // forward any matching writes to reads that would see stale data otherwise
    assign match_new = write_i && (lookup_addr_i == rw_addr_i);
    assign match_old = last_write && (lookup_addr_i == last_addr);
    assign read_enable = lookup_i && !match_new && !match_old;

    always_ff @(posedge clk) begin
        if (rst) begin
            last_write   <= 1'b0;
            bypass       <= 1'b0;
            train_bypass <= 1'b0;
        end else begin
            // training read can arrive as previous write is happening
            train_bypass <= !write_i && last_write && (rw_addr_i == last_addr);
            last_write <= write_i;
            if (write_i) begin
                last_addr <= rw_addr_i;
                last_data <= write_data_i;
            end

            if (lookup_i) begin
                bypass <= match_new || match_old;
                if (match_new)      bypass_data <= write_data_i;
                else if (match_old) bypass_data <= last_data;
            end
        end
    end

    assign lookup_data_o = bypass ? bypass_data : sram_data;
    assign train_data_o  = train_bypass ? last_data : sram_train_data;

    if (IS_BTB) begin : gen_btb
        assign sram_train_data = '0;
        btb_bank mem (
            .clk0(clk), 
            .csb0(!write_i), 
            .addr0(rw_addr_i), 
            .din0(write_data_i), 
            .clk1(clk), 
            .csb1(!read_enable),
            .addr1(lookup_addr_i), 
            .dout1(sram_data)
        );
    end else begin : gen_pht
        pht_bank mem (
            .clk0(clk), 
            .csb0(1'b0), 
            .web0(!write_i),
            .addr0(rw_addr_i), 
            .din0(write_data_i), 
            .dout0(sram_train_data),
            .clk1(clk), 
            .csb1(!read_enable),
            .addr1(lookup_addr_i), 
            .dout1(sram_data)
        );
    end
endmodule : predictor_bank


module branch_predictor
    import rv32im_types::*;
(
    input  logic clk,
    input  logic rst,

    // lookup from fetch
    input  logic                      lookup_i,
    input  logic [31:0]               pc_i,
    input  logic [GSHARE_INDEX_W-1:0] history_i,

    // lookup results to fetch
    output logic                      initialized_o,
    output logic [3:0]                conditional_o,
    output logic [3:0]                taken_o,
    output logic [31:0]               target_o [4],
    output logic [GSHARE_INDEX_W-1:0] index_o [4],

    // training info from CPU retirement
    input  logic [1:0]  retire_valid_i,
    input  rob_meta_t   retire_meta_i [2],
    input  logic [1:0]  retire_taken_i,
    input  logic [31:0] retire_next_pc_i [2],
    output logic [1:0]  train_drop_o
);

    typedef struct packed {
        logic [31:0] pc;
        logic [31:0] target;
        logic [7:0]  index;
        logic        conditional;
        logic        taken;
    } train_t;

    train_t queue [8];
    train_t incoming [2], head;
    logic [2:0] rd_ptr, wr_ptr;
    logic [3:0] count, space;
    logic [1:0] want, push;
    logic pop, updating;

    logic [5:0] init_row;
    logic init_drain;

    logic [31:0] lookup_pc [4], saved_pc [4];
    logic [7:0]  lookup_index [4];
    logic [56:0] btb_data [4];
    logic [1:0]  pht_data [4], train_counter [4];
    logic [3:0]  btb_valid_result;

    logic [1:0]  rvalid_q, rtaken_q;
    rob_meta_t   rmeta_q [2];
    logic [31:0] rnpc_q [2];
    always_ff @(posedge clk) begin
        if (rst) begin
            rvalid_q <= '0;
        end else begin
            rvalid_q <= retire_valid_i;
        end

        for (integer k = 0; k < 2; k++) begin
            if (retire_valid_i[k]) begin
                rmeta_q[k]  <= retire_meta_i[k];
                rtaken_q[k] <= retire_taken_i[k];
                rnpc_q[k]   <= retire_next_pc_i[k];
            end
        end
    end

    // initialize 1 row in all 4 PHT banks per cycle
    always_ff @(posedge clk) begin
        if (rst) begin
            init_row      <= '0;
            init_drain    <= 1'b0;
            initialized_o <= 1'b0;
        end else if (!initialized_o) begin
            if (init_drain) begin
                initialized_o <= 1'b1;
            end else if (init_row == 6'd63) begin
                init_drain <= 1'b1;
            end else begin
                init_row <= init_row + 6'd1;
            end
        end
    end

    for (genvar i = 0; i < 2; i++) begin : retirement
        logic [31:0] instr, branch_offset;

        assign instr = rmeta_q[i].instr;
        assign branch_offset = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};

        assign incoming[i].pc          = rmeta_q[i].pc;
        assign incoming[i].index       = rmeta_q[i].pht_index;
        assign incoming[i].conditional = (instr[6:0] == op_b_br);
        assign incoming[i].taken       = rtaken_q[i];

        // not-taken branch's BTB entry must store the address it would branch to
        assign incoming[i].target = incoming[i].conditional ? rmeta_q[i].pc + branch_offset : rnpc_q[i];

        assign want[i] = rvalid_q[i] && (incoming[i].conditional || (instr[6:0] == op_b_jal) || (instr[6:0] == op_b_jalr));
    end

    assign head = queue[rd_ptr];

    // jumps only update BTB
    // conditional branches first read counter, then write updated value on second cycle
    assign pop = initialized_o && (count != 0) && (!head.conditional || updating);
    assign space   = 4'd8 - count + {3'b0, pop};
    assign push[0] = want[0] && (space != 0);
    assign push[1] = want[1] && (space > {3'b0, push[0]});
    assign train_drop_o = {1'b0, (want[0] && !push[0])} + {1'b0, (want[1] && !push[1])};

    always_ff @(posedge clk) begin
        if (rst) begin
            rd_ptr   <= '0;
            wr_ptr   <= '0;
            count    <= '0;
            updating <= 1'b0;
        end else begin
            if (push[0]) begin
                queue[wr_ptr] <= incoming[0];
            end

            if (push[1]) begin
                queue[3'(wr_ptr + 3'(push[0]))] <= incoming[1];
            end

            wr_ptr <= wr_ptr + 3'(push[0]) + 3'(push[1]);
            if (pop) begin
                rd_ptr <= rd_ptr + 3'd1;
            end
            count <= count + 4'(push[0]) + 4'(push[1]) - 4'(pop);

            updating <= initialized_o && (count != 0) && head.conditional && !updating;
        end
    end

    // all 4 lanes use the history at the start of lookup
    for (genvar i = 0; i < 4; i++) begin : lanes
        logic [56:0] entry;
        logic hit;

        assign lookup_pc[i]    = pc_i + 32'd4 * i;
        assign lookup_index[i] = lookup_pc[i][9:2] ^ history_i;

        always_ff @(posedge clk) begin
            if (rst) begin
                saved_pc[i] <= '0;
                index_o[i]  <= '0;
            end else if (lookup_i) begin
                saved_pc[i] <= lookup_pc[i];
                index_o[i]  <= lookup_index[i];
            end
        end

        // BTB entry: {24-bit PC tag, conditional bit, 32-bit target}
        assign entry = btb_data[saved_pc[i][3:2]];
        assign hit   = btb_valid_result[saved_pc[i][3:2]] && (entry[56:33] == saved_pc[i][31:8]);

        assign conditional_o[i] = hit && entry[32];
        assign target_o[i]      = entry[31:0];
        assign taken_o[i]       = hit && (!entry[32] || pht_data[index_o[i][1:0]][1]);
    end

    for (genvar b = 0; b < 4; b++) begin : banks
        // map each physical bank back to the requesting fetch lane
        logic [1:0]  b_lane, p_lane;
        logic [3:0]  b_row;
        logic [5:0]  p_row, p_rw_row;
        logic [15:0] valid_bits;
        logic        b_write, p_write, init_write;
        logic [1:0]  p_write_data;

        // calculate which lane accesses this physical bank
        // 2-bit subtraction allows wrap around
        // assign b_lane = 2'(b) - pc_i[3:2];
        // assign p_lane = (2'(b) ^ history_i[1:0]) - pc_i[3:2];
        assign b_lane = b[1:0] - pc_i[3:2];
        assign p_lane = (b[1:0] ^ history_i[1:0]) - pc_i[3:2];
        assign b_row  = lookup_pc[b_lane][7:4];
        assign p_row  = lookup_index[p_lane][7:2];

        assign b_write = !rst && pop && (head.pc[3:2] == b[1:0]);

        always_ff @(posedge clk) begin
            if (rst) begin
                valid_bits          <= '0;
                btb_valid_result[b] <= 1'b0;
            end else begin
                if (b_write) begin
                    valid_bits[head.pc[7:4]] <= 1'b1;
                end
                if (lookup_i) begin
                    btb_valid_result[b] <= valid_bits[b_row] || (b_write && (head.pc[7:4] == b_row));
                end
            end
        end

        assign init_write = !rst && !initialized_o && !init_drain;
        assign p_write = init_write || (!rst && pop && head.conditional && (head.index[1:0] == b[1:0]));
        assign p_rw_row = initialized_o ? head.index[7:2] : init_row;

        always_comb begin
            if (!initialized_o) begin
                p_write_data = 2'b01;
            end else begin
                p_write_data = train_counter[b];

                if (head.taken && train_counter[b] != 2'b11) begin
                    p_write_data = train_counter[b] + 2'd1;
                end else if (!head.taken && (train_counter[b] != 2'b00)) begin
                    p_write_data = train_counter[b] - 2'd1;
                end
            end
        end

        predictor_bank #(.IS_BTB(1'b1)) btb (
            .clk(clk), 
            .rst(rst),
            .write_i(b_write), 
            .rw_addr_i(head.pc[7:4]),
            .write_data_i({head.pc[31:8], head.conditional, head.target}),
            .train_data_o(), // BTB training only writes port 0
            .lookup_i(lookup_i), 
            .lookup_addr_i(b_row),
            .lookup_data_o(btb_data[b])
        );

        predictor_bank #(.IS_BTB(1'b0)) pht (
            .clk(clk), 
            .rst(rst),
            .write_i(p_write), 
            .rw_addr_i(p_rw_row),
            .write_data_i(p_write_data), 
            .train_data_o(train_counter[b]),
            .lookup_i(lookup_i), 
            .lookup_addr_i(p_row),
            .lookup_data_o(pht_data[b])
        );
    end
endmodule : branch_predictor