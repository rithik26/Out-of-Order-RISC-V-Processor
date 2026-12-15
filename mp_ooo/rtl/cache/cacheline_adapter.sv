module cacheline_adapter (
    input logic clk,
    input logic rst,

    // cache side signals
    input logic [31:0] ufp_addr,
    input logic ufp_read,
    input logic ufp_write,         // d-cache dirty eviction
    input logic [255:0] ufp_wdata, // victim line
    output logic [255:0] ufp_rdata,
    output logic ufp_resp,
    input logic [1:0] ufp_req_id,
    output logic ufp_req_ready,
    output logic [1:0] ufp_resp_id,
    input logic ufp_resp_ready,

    // memory side signals
    output logic [31:0] dfp_addr,
    output logic dfp_read,
    output logic dfp_write,
    output logic [63:0] dfp_wdata,

    input logic [63:0] dfp_rdata,
    input logic [31:0] dfp_raddr,
    input logic dfp_ready,
    input logic dfp_rvalid
);

typedef enum logic [2:0] {
    IDLE,
    REQUEST,
    WRITE_LINE, // For sending dirty d-cache line to DRAM
    RESPOND
} adapter_state;

adapter_state state, next_state;

logic [255:0] rdata_buffer [2];
logic [1:0] read_count [2];
logic [31:0] read_addr [2];
logic [1:0] read_id [2];
logic [1:0] read_busy, read_done;

logic [31:0] requested_addr;
logic [1:0] requested_id;
logic requested_slot;
logic [255:0] write_buffer;
logic [1:0] write_count;

logic [31:0] incoming_addr;
logic addr_busy;

logic resp_held, held_resp_write, held_resp_slot;
logic resp_write, resp_slot, resp_fire;

assign incoming_addr = {ufp_addr[31:5], 5'b0};

// DRAM returns the line address, so each outstanding read needs a unique address.
assign addr_busy = (read_busy[0] && (read_addr[0] == incoming_addr)) ||
                   (read_busy[1] && (read_addr[1] == incoming_addr));

assign ufp_req_ready = !rst && (state == IDLE) && !addr_busy &&
                       (ufp_write || (read_busy != 2'b11));

assign resp_write = resp_held ? held_resp_write : (state == RESPOND);
assign resp_slot = resp_held ? held_resp_slot : !read_done[0];

assign ufp_resp = !rst && (resp_held || (state == RESPOND) || (|read_done));
assign ufp_resp_id = ufp_resp ? (resp_write ? requested_id : read_id[resp_slot]) : '0;
assign ufp_rdata = (ufp_resp && !resp_write) ? rdata_buffer[resp_slot] : '0;
assign resp_fire = ufp_resp && ufp_resp_ready;


always_ff @(posedge clk) begin
    if (rst) begin
        state <= IDLE;
    end else begin
        state <= next_state;
    end
end

always_ff @(posedge clk) begin
    if (rst) begin
        read_busy <= '0;
        read_done <= '0;
        requested_addr <= '0;
        requested_id <= '0;
        requested_slot <= 1'b0;
        write_count <= '0;
        resp_held <= 1'b0;
        held_resp_write <= 1'b0;
        held_resp_slot <= 1'b0;
    end else begin
        case (state)
            IDLE: begin
                if ((ufp_read || ufp_write) && ufp_req_ready) begin
                    requested_addr <= incoming_addr;
                    requested_id <= ufp_req_id;
                    requested_slot <= read_busy[0];
                    write_count <= '0;

                    if (ufp_write) begin
                        write_buffer <= ufp_wdata;
                    end
                end
            end

            WRITE_LINE: begin
                if (dfp_ready && (write_count != 2'd3)) begin
                    write_count <= write_count + 2'd1;
                end
            end

            default: begin end
        endcase

        // Once DRAM accepts a read, its slot tracks it independently of the FSM.
        if ((state == REQUEST) && dfp_ready) begin
            read_busy[requested_slot] <= 1'b1;
            read_done[requested_slot] <= 1'b0;
            read_addr[requested_slot] <= requested_addr;
            read_id[requested_slot] <= requested_id;
            read_count[requested_slot] <= 2'd0;
        end

        for (integer i = 0; i < 2; i++) begin
            if (dfp_rvalid && read_busy[i] && !read_done[i] &&
                (dfp_raddr == read_addr[i])) begin
                rdata_buffer[i][{read_count[i], 6'b0} +: 64] <= dfp_rdata;

                if (read_count[i] == 2'd3) begin
                    read_done[i] <= 1'b1;
                end else begin
                    read_count[i] <= read_count[i] + 2'd1;
                end
            end
        end

        // Keep the selected response stable until the cache accepts it.
        if (resp_fire) begin
            resp_held <= 1'b0;
            if (!resp_write) begin
                read_busy[resp_slot] <= 1'b0;
                read_done[resp_slot] <= 1'b0;
            end
        end else if (ufp_resp && !resp_held) begin
            resp_held <= 1'b1;
            held_resp_write <= resp_write;
            held_resp_slot <= resp_slot;
        end
    end
end

always_comb begin
    next_state = state;

    dfp_addr = '0;
    dfp_read = '0;
    dfp_write = '0;
    dfp_wdata = '0;

    if (rst) begin
        next_state = IDLE;
    end else begin
        case (state)

            IDLE: begin
                if (ufp_write && ufp_req_ready) begin
                    next_state = WRITE_LINE;
                end else if (ufp_read && ufp_req_ready) begin
                    next_state = REQUEST;
                end
            end

            REQUEST: begin
                dfp_addr = requested_addr;
                dfp_read = 1'b1;
                if (dfp_ready) begin
                    next_state = IDLE;
                end
            end

            WRITE_LINE: begin
                dfp_addr = requested_addr;
                dfp_write = 1'b1;
                dfp_wdata = write_buffer[{write_count, 6'b0} +: 64];

                if (dfp_ready && (write_count == 2'd3)) begin
                    next_state = RESPOND;
                end
            end

            RESPOND: begin
                if (resp_fire && resp_write) begin
                    next_state = IDLE;
                end
            end

            default: begin
                next_state = IDLE;
            end

        endcase
    end
end
endmodule