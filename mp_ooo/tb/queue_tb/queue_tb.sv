// define paramters 
localparam WIDTH = 64;
localparam DEPTH = 16; 

localparam logic [WIDTH-1:0] TEST_DATA = 'hECEB_0411; 
logic enqueue = 1'b0; 
logic dequeue = 1'b0; 
logic flush = 1'b0; 

logic [WIDTH-1:0] enqueue_data = '0; 
logic [WIDTH-1:0] dequeue_data; 

logic full; 
logic empty; 

i_fifo #(
    .WIDTH(WIDTH),
    .DEPTH(DEPTH)
) dut (
    .clk (clk), 
    .rst (rst), 
    .flush (flush), 
    .enqueue (enqueue), 
    .enqueue_data (enqueue_data), 
    .dequeue (dequeue), 
    .dequeue_data (dequeue_data), 
    .full (full), 
    .empty (empty)
); 

// Helper functions so stuff is easier to understand
// Helper Function (checks empty full flags)
task automatic check_empty_full(
    input logic expected_empty, 
    input logic expected_full
); 
    if (empty !== expected_empty || full !== expected_full) begin
        $fatal(1, "Mismatch Ocurred. Expected Empty:%b, Expected Full:%b, Got Empty: %b, Got Full: %b", expected_empty, expected_full, empty, full); 
    end
endtask

// Helper Function (checks popped data)
task automatic check_data(
    input logic [WIDTH-1:0] expected_data
); 
    if (dequeue_data !== expected_data) begin
        $fatal(1, "Mistmatched Data. Expected:%h, Got:%h", expected_data, dequeue_data); 
    end
endtask 

// Helper Function (pushes to queue)
task automatic push_one(
    input logic [WIDTH-1:0] data
); 
    enqueue = 1'b1; 
    enqueue_data = data; 
    dequeue = 1'b0; 

    @(negedge clk)
    enqueue = 1'b0; 
endtask

// Helper Function (pops from queue)
task automatic pop_one (
    input logic [WIDTH-1:0] expected_data
); 
    if (empty !== 1'b0) begin
        $fatal(1, "FIFO Empty before Dequeue"); 
    end

    check_data(expected_data); 
    enqueue = 1'b0; 
    dequeue = 1'b1; 

    @(negedge clk); 
    dequeue = 1'b0; 
endtask 

initial begin
    wait (rst == 1'b0); 
    @(negedge clk); 

    $display("Test 1: RESET at STARTUP"); // Checks if Empty == 1 & Full == 0 after reset
    check_empty_full(1'b1, 1'b0); 

    $display("Test 2: Single Push + Single Pop"); 
    push_one(TEST_DATA); // Push Test Data
    check_empty_full(1'b0, 1'b0); // Check Empty + Full Flags
    pop_one(TEST_DATA); // Pop Data
    check_empty_full(1'b1, 1'b0); // Check Flags Again

    $display("Test 3: Repeated Fills and Drains"); 
    for (int way = 0; way < 2; way++) begin // Multiple Rounds are Tested
        for (int i = 0; i < DEPTH; i++) begin
            push_one(WIDTH'(way * DEPTH + i)); // Fills FIFO
            check_empty_full(1'b0, (i == DEPTH - 1)); // Checks Flags
        end

        push_one(WIDTH'(666)); // Tries to Push while Full
        check_empty_full(1'b0, 1'b1); 

        for (int i = 0; i < DEPTH; i++) begin
            pop_one(WIDTH'(way * DEPTH + i)); // Empties FIFO while checking Data 
            check_empty_full((i == DEPTH - 1), 1'b0); // Checks Flags
        end
    end

    $display("Test 4: Dequeue while Empty"); 
    dequeue = 1'b1; 
    @(negedge clk); 
    dequeue = 1'b0; 
    check_empty_full(1'b1, 1'b0); // Checks if Empty
    push_one(TEST_DATA);  // Pushes One Element
    check_empty_full(1'b0, 1'b0); // Checks if Not Empty
    pop_one(TEST_DATA); // Pops
    check_empty_full(1'b1, 1'b0); // Checks to see if Empty Again 

    $display("Test 5: Simultaneous while Full"); 
    for (int i = 0; i < DEPTH; i++) begin
        push_one(WIDTH'(411+i)); 
        check_empty_full(1'b0, (i == DEPTH - 1));
    end
    check_data(WIDTH'(411)); 
    enqueue = 1'b1; 
    enqueue_data = WIDTH'(511); 
    dequeue = 1'b1; 
    @(negedge clk); 
    enqueue = 1'b0; 
    dequeue = 1'b0; 
    check_empty_full(1'b0, 1'b1); 
    for (int i = 1; i < DEPTH; i++) begin
        pop_one(WIDTH'(411 + i)); 
        check_empty_full(1'b0, 1'b0); 
    end
    pop_one(WIDTH'(511)); 
    check_empty_full(1'b1, 1'b0); 

    $display("Test 6: Simultaneous while Empty"); 
    enqueue = 1'b1; 
    enqueue_data = TEST_DATA; 
    dequeue = 1'b1; 
    @(negedge clk); 
    enqueue = 1'b0; 
    dequeue = 1'b0; 
    check_empty_full(1'b0, 1'b0); 
    check_data(TEST_DATA); 
    pop_one(TEST_DATA); 
    check_empty_full(1'b1, 1'b0); 

    $display("Test 7: Flush"); 
    for (int i = 0; i < DEPTH; i++) begin
        push_one(WIDTH'(i)); 
        check_empty_full(1'b0, (i == DEPTH-1)); 
    end
    flush = 1'b1; 
    @(negedge clk); 
    flush = 1'b0; 
    check_empty_full(1'b1, 1'b0); 
    push_one(TEST_DATA); 
    check_empty_full(1'b0, 1'b0); 
    pop_one(TEST_DATA); 
    check_empty_full(1'b1, 1'b0); 
    $finish; 
end