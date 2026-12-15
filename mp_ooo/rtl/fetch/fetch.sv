module fetch 
    import rv32im_types::*;
(
    input logic clk,
    input logic rst,

    input  logic [255:0] cache_rdata,
    input  logic         cache_resp,
    output logic [31:0]  cache_addr,
    output logic [3:0]   cache_rmask,

    input  logic [2:0]   fifo_space,
    output logic [2:0]   enqueue_count,
    output logic [FETCH_PACKET_W-1:0]  enqueue_data [4],

    input logic          redirect_i,
    input logic  [31:0]  redirect_pc_i,
    input logic  [GSHARE_INDEX_W-1:0] redirect_history_i,

    output logic                      lookup_o,
    output logic [31:0]               lookup_pc_o,
    output logic [GSHARE_INDEX_W-1:0] lookup_history_o,

    input  logic                      predictor_initialized_i,
    input  logic [3:0]                lane_is_branch,
    input  logic [3:0]                lane_predicted_taken,
    input  logic [31:0]               lane_target [4],
    input  logic [GSHARE_INDEX_W-1:0] lane_index [4]

);

    logic [31:0] pc;

    logic [255:0] linebuffer;
    logic [26:0]  line_addr;
    logic         line_valid;

    logic cache_pending;
    logic line_hit;

    logic [26:0] request_line;
    logic        start_read;

    logic [2:0]  line_count;

    logic [GSHARE_INDEX_W-1:0] speculative_history;
    logic [GSHARE_INDEX_W-1:0] accepted_history_next;
    logic                      prediction_pending;
    logic [2:0]                candidate_count;
    logic [31:0]               fetch_next_pc;

    assign lookup_pc_o      = pc;
    assign lookup_history_o = speculative_history;

    // addresses with matching bits [31:5] are in the same 32-byte cacheline
    assign line_hit = line_valid && (line_addr == pc[31:5]);

    assign start_read = !rst && !redirect_i && !cache_pending && !line_hit && (fifo_space != 3'd0);

    assign cache_addr = {(cache_pending ? request_line : pc[31:5]), 5'b0};

    // fetch up to 4 words (without crossing the cacheline)
    always_comb begin
        case (pc[4:2])
            3'd5: line_count = 3'd3;
            3'd6: line_count = 3'd2;
            3'd7: line_count = 3'd1;
            default: line_count = 3'd4;
        endcase
    end

    // launch only when at least 1 instruction fits
    assign lookup_o = !rst && !redirect_i && predictor_initialized_i && !prediction_pending
        && !cache_pending && line_hit && (fifo_space != 3'd0);

    // hold PC until prediction is consumed (redirect cancels it)
    always_ff @(posedge clk) begin
        if (rst || redirect_i) begin
            prediction_pending <= 1'b0;
        end else if (lookup_o) begin
            prediction_pending <= 1'b1;
        end else if (enqueue_count != 3'd0) begin
            prediction_pending <= 1'b0;
        end
    end


    for (genvar i = 0; i < 4; i++) begin
        logic [2:0]  word_index;
        logic [31:0] lane_pc;
        logic [31:0] lane_instr;

        assign word_index = pc[4:2] + 3'(i);
        assign lane_pc = pc + 32'd4 * 3'(i);
        assign lane_instr = linebuffer[{word_index, 5'b0} +: 32];

        assign enqueue_data[i] = fetch_packet_t'{
            pc:                lane_pc,
            instr:             lane_instr,
            predicted_next_pc: lane_predicted_taken[i] ? lane_target[i] : (lane_pc + 32'd4),
            predicted_taken:   lane_predicted_taken[i],
            pht_index:         lane_index[i]
        };
    end

    // build the next speculative history from predictions for conditional branches entering FIFO
    always_comb begin
        accepted_history_next = speculative_history;
        for (integer unsigned i = 0; i < 4; i++) begin
            if ((3'(i) < enqueue_count) && lane_is_branch[i]) begin
                accepted_history_next = {accepted_history_next[GSHARE_INDEX_W-2:0], lane_predicted_taken[i]};
            end
        end
    end

    // advance speculative history on fetch, or restore it on a redirect
    always_ff @(posedge clk) begin
        if (rst) begin
            speculative_history <= '0;
        end else if (redirect_i) begin
            speculative_history <= redirect_history_i;
        end else begin
            speculative_history <= accepted_history_next;
        end
    end

    assign candidate_count = (fifo_space < line_count) ? fifo_space : line_count;

    always_comb begin
        cache_rmask = 4'b0000;
        enqueue_count = 3'b0;
        fetch_next_pc = pc;

        if (!rst) begin
            if (cache_pending || start_read) begin
                // Hold request until cache responds
                cache_rmask = 4'b1111;
            end
            
            if (!redirect_i && line_hit && prediction_pending) begin
                enqueue_count = candidate_count;
                fetch_next_pc = pc + {27'b0, candidate_count, 2'b00};

                // check only lanes that fit
                // visit oldest last so it wins if more than one candidate predicts taken

                // for (integer i = 3; i  >= 0; i--) begin
                //     if ((i[2:0] < candidate_count) && lane_predicted_taken[i]) begin
                //         enqueue_count = i[2:0] + 3'd1;
                //     // if ((3'(i) < candidate_count) && lane_predicted_taken[i]) begin
                //     //     enqueue_count = 3'(i + 1);
                //         fetch_next_pc = lane_target[i];
                //     end
                // end
                for (integer unsigned n = 4; n > 0; n--) begin
                    if ((3'(n) <= candidate_count) && lane_predicted_taken[n - 1]) begin
                        enqueue_count = 3'(n);
                        fetch_next_pc = lane_target[n - 1];
                    end
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            pc            <= 32'hAAAA_A000;
            linebuffer    <= '0;
            line_addr     <= '0;
            line_valid    <= 1'b0;
            cache_pending <= 1'b0;
            request_line  <= '0;
        end else begin
            if (redirect_i) begin // redirect should have priority over fetch prediction
                pc <= redirect_pc_i;
            end else if (enqueue_count != 3'd0) begin
                pc <= fetch_next_pc;
            end
            
            if (cache_pending) begin
                if (cache_resp) begin
                    linebuffer    <= cache_rdata;
                    line_addr     <= request_line;
                    line_valid    <= 1'b1;
                    cache_pending <= 1'b0;
                end
            end else if (start_read) begin
                cache_pending <= 1'b1;
                request_line  <= pc[31:5];
            end
        end
    end

endmodule : fetch