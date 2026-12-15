module cache (
    input logic clk, 
    input logic rst,

    // LSU Interface 
    input logic ufp_req_valid, 
    output logic ufp_req_ready, 
    input logic [1:0] ufp_req_id, 
    input logic [31:0] ufp_addr, 
    input logic [3:0] ufp_rmask, 
    input logic [3:0] ufp_wmask, 
    input logic [31:0] ufp_wdata, 

    // LSU Completion
    output logic ufp_resp, 
    output logic [1:0] ufp_resp_id, 
    output logic [255:0] ufp_rdata, 

    // DFP Interface
    output logic dfp_read, 
    output logic dfp_write, 
    input logic dfp_req_ready, 
    output logic dfp_req_id, 
    output logic [31:0] dfp_addr, 
    output logic [255:0] dfp_wdata, 

    input logic dfp_resp, 
    output logic dfp_resp_ready, 
    input logic dfp_resp_id, 
    input logic [255:0] dfp_rdata
); 

logic lookup_valid; 
logic accept_req; 
logic lookup_done; 
logic hit_done; 
logic lookup_data_valid; 
logic wb_ack, fill_install; 
logic [255:0] refill_data; 

logic [31:0] req_addr; 
logic [1:0] req_id; 
logic [3:0] req_rmask, req_wmask; 
logic [31:0] req_wdata; 

logic [22:0] req_tag; 
logic [3:0] req_index, array_index; 
logic [2:0] req_word; 

typedef enum logic [1:0] {
    MISS_FREE, 
    MISS_WRITEBACK, 
    MISS_SEND_READ, 
    MISS_WAIT_FILL
} miss_state_t; 

typedef struct packed {
    miss_state_t state; 
    logic [31:0] addr; 
    logic [1:0] id; 
    logic [1:0] way; 
    logic [3:0] wmask; 
    logic [31:0] wdata; 
} miss_entry_t; 

miss_entry_t mshr_q [2]; 
miss_entry_t resp_mshr; 
logic hit_way_reserved;
logic miss_alloc; 
logic wb_sent; 
logic dfp_req_fire; 

assign req_tag = req_addr[31:9]; 
assign req_index = req_addr[8:5]; 
assign req_word = req_addr[4:2];

assign ufp_req_ready = !rst && !lookup_valid && !fill_install; 
assign accept_req = ufp_req_valid && ufp_req_ready; 
assign array_index = fill_install ? resp_mshr.addr[8:5] : (lookup_valid ? req_index : ufp_addr[8:5]); 

always_ff @(posedge clk) begin
    if (rst) begin
        lookup_valid <= 1'b0; 
    end else if (accept_req) begin
        lookup_valid <= 1'b1; 
        req_addr <= ufp_addr; 
        req_id <= ufp_req_id;
        req_rmask <= ufp_rmask;
        req_wmask <= ufp_wmask;
        req_wdata <= ufp_wdata;
    end else if (lookup_done) begin
        lookup_valid <= 1'b0; 
    end
end

always_ff @(posedge clk) begin
    if (rst || fill_install || lookup_done) begin
        lookup_data_valid <= 1'b0; 
    end else if (accept_req || lookup_valid) begin
        lookup_data_valid <= 1'b1; 
    end 
end

logic [3:0] data_web, tag_web, valid_web, dirty_web; 
logic [31:0] data_wmask; 
logic [255:0] data_din, data_dout [4]; 
logic [22:0] tag_din, tag_dout [4]; 
logic valid_din, dirty_din; 
logic [3:0] valid_dout, dirty_dout; 

logic [3:0] hit_vec; 
logic hit; 
logic [1:0] hit_way; 

for (genvar way = 0; way < 4; way++) begin : arrays
    mp_cache_data_array data_array (
        .clk0       (clk),
        .csb0       (1'b0),
        .web0       (data_web[way]),
        .wmask0     (data_wmask),
        .addr0      (array_index),
        .din0       (data_din),
        .dout0      (data_dout[way])
    );

    mp_cache_tag_array tag_array (
        .clk0       (clk),
        .csb0       (1'b0),
        .web0       (tag_web[way]),
        .addr0      (array_index),
        .din0       (tag_din),
        .dout0      (tag_dout[way])
    );

    sp_ff_array valid_array (
        .clk0       (clk),
        .rst0       (rst),
        .csb0       (1'b0),
        .web0       (valid_web[way]),
        .addr0      (array_index),
        .din0       (valid_din),
        .dout0      (valid_dout[way])
    );

    sp_ff_array dirty_array (
        .clk0       (clk),
        .rst0       (rst),
        .csb0       (1'b0),
        .web0       (dirty_web[way]),
        .addr0      (array_index),
        .din0       (dirty_din),
        .dout0      (dirty_dout[way])
    );

    assign hit_vec[way] = valid_dout[way] && (tag_dout[way] == req_tag);
end

// hit decoder
assign hit = |hit_vec; 
always_comb begin
    case (hit_vec)
        4'b0001: hit_way = 2'd0;
        4'b0010: hit_way = 2'd1; 
        4'b0100: hit_way = 2'd2; 
        4'b1000: hit_way = 2'd3; 
        default: hit_way = 2'd0;
    endcase
end

assign hit_done = !rst && lookup_valid && lookup_data_valid && hit && !hit_way_reserved; 
assign lookup_done = hit_done || miss_alloc; 
assign ufp_resp = hit_done || fill_install; 
assign ufp_resp_id = fill_install ? resp_mshr.id : req_id; 

always_comb begin
    data_web = '1; 
    tag_web = '1; 
    valid_web = '1;
    dirty_web = '1;

    data_wmask = '0;
    data_din = '0;
    tag_din = '0; 
    valid_din = 1'b0;
    dirty_din = 1'b0;
    ufp_rdata = '0; 

    if (hit_done) begin
        if (|req_rmask) begin
            ufp_rdata = data_dout[hit_way]; 
        end 

        if (|req_wmask) begin
            data_web[hit_way] = 1'b0; 
            data_wmask = {28'b0, req_wmask} << {req_word, 2'b00}; 
            data_din = {8{req_wdata}}; 
            dirty_web[hit_way] = 1'b0; 
            dirty_din = 1'b1; 
        end 
    end
    if (fill_install) begin
        data_web[resp_mshr.way] = 1'b0; 
        tag_web[resp_mshr.way] = 1'b0; 
        valid_web[resp_mshr.way] = 1'b0; 
        dirty_web[resp_mshr.way] = 1'b0; 
        data_wmask = '1; 
        data_din = refill_data; 
        tag_din = resp_mshr.addr[31:9]; 
        valid_din = 1'b1; 
        dirty_din = |resp_mshr.wmask; 
        ufp_rdata = refill_data; 
    end
end

logic [1:0] replacement_way; 
logic [2:0] plru_din, plru_dout; 
logic plru_web; 

sp_ff_array #(
    .WIDTH (3)
) plru_array (
    .clk0       (clk),
    .rst0       (rst),
    .csb0       (1'b0),
    .web0       (plru_web),
    .addr0      (array_index),
    .din0       (plru_din),
    .dout0      (plru_dout)
);

always_comb begin
    if (!valid_dout[0]) begin
        replacement_way = 2'd0; 
    end else if (!valid_dout[1]) begin
        replacement_way = 2'd1; 
    end else if (!valid_dout[2]) begin
        replacement_way = 2'd2; 
    end else if (!valid_dout[3]) begin
        replacement_way = 2'd3; 
    end else if (plru_dout[0] == 1'b0) begin
        replacement_way = {1'b0, plru_dout[1]};
    end else begin
        replacement_way = {1'b1, plru_dout[2]};
    end 
end

assign plru_web = !hit_done; 

always_comb begin
    plru_din = plru_dout; 
    
    plru_din[0] = ~hit_way[1]; 

    if (hit_way[1] == 1'b0) begin
        plru_din[1] = ~hit_way[0]; 
    end else begin
        plru_din[2] = ~hit_way[0]; 
    end 
end

// non-blocking part
assign resp_mshr = mshr_q[dfp_resp_id]; 

assign fill_install = !rst && dfp_resp && !hit_done && (resp_mshr.state == MISS_WAIT_FILL); 
assign dfp_resp_ready = wb_ack || fill_install; 
assign wb_ack = !rst && dfp_resp && wb_sent && (resp_mshr.state == MISS_WRITEBACK); 
always_comb begin
    refill_data = dfp_rdata; 
    for (integer b = 0; b < 4; b++) begin 
        if (resp_mshr.wmask[b]) begin
            refill_data[32 * integer'(resp_mshr.addr[4:2]) + 8 * b +: 8] = resp_mshr.wdata[8 * b +: 8]; 
        end 
    end 
end

logic [31:0] victim_addr; 
logic [255:0] victim_data; 

logic mshr_available, mshr_idx; 
logic set_reserved; 
logic victim_dirty, wb_busy; 

assign mshr_available = (mshr_q[0].state == MISS_FREE) || (mshr_q[1].state == MISS_FREE); 
assign mshr_idx = (mshr_q[0].state == MISS_FREE) ? 1'b0 : 1'b1; 
assign victim_dirty = valid_dout[replacement_way] && dirty_dout[replacement_way]; 
assign wb_busy = (mshr_q[0].state == MISS_WRITEBACK) || (mshr_q[1].state == MISS_WRITEBACK); 

always_comb begin
    set_reserved = 1'b0; 
    hit_way_reserved = 1'b0; 

    for (integer i = 0; i < 2; i++) begin
        if ((mshr_q[i].state != MISS_FREE) && (mshr_q[i].addr[8:5] == req_index)) begin
            set_reserved = 1'b1; 
            if (mshr_q[i].way == hit_way) begin
                hit_way_reserved = 1'b1; 
            end 
        end 
    end 
end

assign miss_alloc = !rst && lookup_valid && lookup_data_valid && !fill_install && !hit && mshr_available && !set_reserved && (!victim_dirty || !wb_busy); 


always_ff @(posedge clk) begin
    if (rst) begin
        for (integer i = 0; i < 2; i++) begin
            mshr_q[i].state <= MISS_FREE; 
        end 
        wb_sent <= 1'b0; 
    end else begin
        if (miss_alloc) begin
            mshr_q[mshr_idx].state <= victim_dirty ? MISS_WRITEBACK : MISS_SEND_READ; 
            mshr_q[mshr_idx].addr <= req_addr; 
            mshr_q[mshr_idx].id <= req_id; 
            mshr_q[mshr_idx].way <= replacement_way; 
            mshr_q[mshr_idx].wmask <= req_wmask; 
            mshr_q[mshr_idx].wdata <= req_wdata; 
            if (victim_dirty) begin
                victim_addr <= {tag_dout[replacement_way], req_index, 5'b0}; 
                victim_data <= data_dout[replacement_way]; 
            end
        end
        if (dfp_req_fire && dfp_read) begin
            mshr_q[dfp_req_id].state <= MISS_WAIT_FILL; 
        end 

        if (dfp_req_fire && dfp_write) begin
            wb_sent <= 1'b1; 
        end

        if (wb_ack) begin
            mshr_q[dfp_resp_id].state <= MISS_SEND_READ; 
            wb_sent <= 1'b0; 
        end 

        if (fill_install) begin 
            mshr_q[dfp_resp_id].state <= MISS_FREE; 
        end
    end 
end

logic refill_req_valid, refill_req_idx; 
logic wb_req_valid, wb_req_idx; 

logic req_held, held_write, held_idx; 
logic send_valid, send_write, send_idx; 

assign refill_req_valid = (mshr_q[0].state == MISS_SEND_READ) || (mshr_q[1].state == MISS_SEND_READ); 
assign refill_req_idx = (mshr_q[0].state == MISS_SEND_READ) ? 1'b0 : 1'b1; 

assign wb_req_valid = wb_busy && !wb_sent; 
assign wb_req_idx = (mshr_q[1].state == MISS_WRITEBACK); 

assign send_valid = req_held || wb_req_valid || refill_req_valid; 
assign send_write = req_held ? held_write : wb_req_valid; 
assign send_idx = req_held ? held_idx : (wb_req_valid ? wb_req_idx : refill_req_idx); 
assign dfp_read = !rst && send_valid && !send_write;
assign dfp_write = !rst && send_valid && send_write; 
assign dfp_req_id = send_idx; 
assign dfp_addr = send_write ? victim_addr : {mshr_q[send_idx].addr[31:5], 5'b0}; 
assign dfp_wdata = victim_data; 
assign dfp_req_fire = (dfp_read || dfp_write) && dfp_req_ready; 

always_ff @(posedge clk) begin
    if (rst) begin
        req_held <= 1'b0; 
        held_write <= 1'b0; 
        held_idx <= 1'b0; 
    end else if (dfp_req_fire) begin
        req_held <= 1'b0; 
    end else if (send_valid && !req_held) begin
        req_held <= 1'b1; 
        held_write <= send_write; 
        held_idx <= send_idx; 
    end 
end
endmodule