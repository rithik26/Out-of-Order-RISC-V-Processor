module i_fifo #(
    parameter WIDTH = 64,
    parameter DEPTH = 16 // can change these values during instantiation
    // do not choose a depth of 1 or non power of 2, logic doesn't cover those cases
) (
    input logic clk,
    input logic rst,
    input logic flush,

    input logic  [2:0]        enqueue_count, // supports simultaneous enqueue and dequeue
    input logic  [WIDTH-1:0]  enqueue_data [4],
    output logic [2:0]        enqueue_space,

    input logic  [1:0]       dequeue_count,
    output logic [WIDTH-1:0] dequeue_data [2],
    output logic [1:0]       dequeue_available
);

    localparam SEL_WIDTH = $clog2(DEPTH); // parameterizable select bits for DEPTH

    logic [WIDTH-1:0] storage [DEPTH];

    logic [SEL_WIDTH-1:0] read_ptr; // position 0 through DEPTH-1
    logic [SEL_WIDTH-1:0] write_ptr;
    logic [SEL_WIDTH:0] count; // spaces occupied 0 through DEPTH
    logic [SEL_WIDTH:0] free_space;

    // assign free_space = (SEL_WIDTH+1)'(DEPTH) - count; // signed to unsigned error
    assign free_space = (SEL_WIDTH+1)'($unsigned(DEPTH)) - count;

    // tell fetch how many entries fit and dispatch how many it can take
    assign enqueue_space     = (free_space >= 4) ? 3'd4 : 3'(free_space);
    assign dequeue_available = (count >= 2) ? 2'd2 : count[1:0];

    // lane 0 is oldest instruction, lane 1 is valid if lane 0 already valid
    assign dequeue_data[0] = storage[read_ptr];
    assign dequeue_data[1] = storage[SEL_WIDTH'(read_ptr + 1'b1)];

    always_ff @(posedge clk) begin
        if (rst || flush) begin
            read_ptr <= '0; // reset read pointer
            write_ptr <= '0; // reset write pointer
            count <= '0; // 0 spaces filled in FIFO
        end else begin
            for (integer unsigned i = 0; i < 4; i++) begin // write consecutive entries to storage
                if (3'(i) < enqueue_count) begin
                    storage[SEL_WIDTH'(write_ptr + i)] <= enqueue_data[i];
                end
            end

            // advance by the number written/taken
            write_ptr <= write_ptr + enqueue_count;
            read_ptr  <= read_ptr + dequeue_count;
            count     <= count + enqueue_count - dequeue_count;
        end
    end


endmodule : i_fifo