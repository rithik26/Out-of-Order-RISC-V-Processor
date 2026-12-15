module lsu
    import rv32im_types::*;
(
    input logic clk,
    input logic rst,
    input logic flush_i,

    input logic req_valid_i,
    output logic req_ready_o,
    input issue_packet_t req_packet_i,
    input logic [31:0] req_rs1_i,
    input logic [31:0] req_rs2_i,
    input logic operands_ready_i,
    input logic rob_head_valid_i,
    input rob_id_t rob_head_id_i,

    output logic ufp_req_valid, // added for non blocking d cache
    input  logic ufp_req_ready,
    output logic [1:0] ufp_req_id,
    input  logic [1:0] ufp_resp_id,//
    output logic [31:0] ufp_addr,
    output logic [3:0] ufp_rmask,
    output logic [3:0] ufp_wmask,
    output logic [31:0] ufp_wdata,
    input logic [255:0] ufp_rdata,
    input logic ufp_resp,

    output logic res_valid_o,
    input logic res_ready_i,
    output wb_packet_t res_packet_o,

    output logic [31:0] mem_addr_o,
    output logic [3:0] mem_rmask_o,
    output logic [3:0] mem_wmask_o,
    output logic [31:0] mem_rdata_o,
    output logic [31:0] mem_wdata_o
);

    // typedef enum logic [1:0] {IDLE, CACHE, RESPONSE} state_t;
        typedef enum logic [2:0] {
            IDLE, CACHE_SEND, CACHE_WAIT, RESPONSE, DRAIN
        } state_t;

    localparam integer NUM_SLOTS = 3; 

    typedef struct packed {
        state_t state;
        logic [31:0] addr; 
        logic [2:0] funct3; 
        logic store; 
        logic [3:0] mask; 
        logic [31:0] wdata; 
        wb_packet_t packet; 
        logic [31:0] mem_rdata; 
    } lsu_slot_t; 

    lsu_slot_t slots_q [NUM_SLOTS]; 

    logic [31:0] addr; 
    logic [3:0] mask; 
    logic [31:0] line_word, shifted_word, load_data;

    logic free_found; // at least one slot is idle
    logic slots_empty; // all slots are IDLE (needed for stores)
    logic store_active; // store occupies a slot
    logic [1:0] alloc_id; // index of first idle slot

    always_comb begin
        free_found = 1'b0; 
        alloc_id = '0; 
        slots_empty = 1'b1; 
        store_active = 1'b0; 

        for (integer i = 0; i < NUM_SLOTS; i++) begin
            if (slots_q[i].state == IDLE) begin
                if (!free_found) begin
                    free_found = 1'b1; 
                    alloc_id = 2'($unsigned(i)); 
                end
            end else begin
                slots_empty = 1'b0; 
                store_active = store_active || slots_q[i].store; 
            end 
        end
    end

    assign req_ready_o = !rst && !flush_i && operands_ready_i && rob_head_valid_i && free_found && (((req_packet_i.op == OP_LOAD) && !store_active) || ((req_packet_i.op == OP_STORE) && slots_empty && (req_packet_i.rob_id == rob_head_id_i))); 
    assign addr = req_rs1_i + req_packet_i.imm;

    always_comb begin
        case (req_packet_i.funct3[1:0])
            2'b00: mask = 4'b0001 << addr[1:0];
            2'b01: mask = 4'b0011 << addr[1:0];
            2'b10: mask = 4'b1111;
            default: mask = '0;
        endcase
    end

    // assign ufp_addr = {addr_q[31:2], 2'b00};
    // assign ufp_rmask = (state_q == CACHE && !store_q) ? mask_q : '0;
    // assign ufp_wmask = (state_q == CACHE && store_q) ? mask_q : '0;
    // assign ufp_wdata = wdata_q;

    logic send_found, send_held; 
    logic [1:0] send_id, held_send_id; 
    logic cache_req_fire; 
    logic resp_id_valid; 
    logic [1:0] resp_id; 
    logic wb_found, wb_held; 
    logic [1:0] wb_id, held_wb_id; 
    logic wb_fire; 

    always_comb begin
        send_found = send_held; 
        send_id = send_held ? held_send_id : '0; 

        for (integer i = 0; i < NUM_SLOTS; i++) begin
            if (!send_found && slots_q[i].state == CACHE_SEND) begin
                send_found = 1'b1; 
                send_id = 2'($unsigned(i)); 
            end
        end 
    end

    assign ufp_req_valid = !rst && !flush_i && send_found; 
    assign ufp_req_id = send_id; 
    assign ufp_addr = {slots_q[send_id].addr[31:2], 2'b00}; 
    assign ufp_rmask = (ufp_req_valid && !slots_q[send_id].store) ? slots_q[send_id].mask : '0; 
    assign ufp_wmask = (ufp_req_valid && slots_q[send_id].store) ? slots_q[send_id].mask : '0; 
    assign ufp_wdata = slots_q[send_id].wdata; 
    assign cache_req_fire = ufp_req_valid && ufp_req_ready; 

    always_ff @(posedge clk) begin
        if (rst || flush_i) begin
            send_held <= 1'b0; 
            held_send_id <= '0; 
        end else if (cache_req_fire) begin
            send_held <= 1'b0; 
        end else if (ufp_req_valid && !send_held) begin
            send_held <= 1'b1; 
            held_send_id <= send_id; 
        end 
    end

    // Pick the word from the cacheline, then the byte within the word.
    assign resp_id_valid = (32'(ufp_resp_id) < $unsigned(NUM_SLOTS)); 
    assign resp_id = resp_id_valid ? ufp_resp_id : 2'd0; 
    
    assign line_word = ufp_rdata[{slots_q[resp_id].addr[4:2], 5'b0} +: 32]; 
    assign shifted_word = line_word >> {slots_q[resp_id].addr[1:0], 3'b0}; 

    always_comb begin
        case (slots_q[resp_id].funct3)
            3'b000: load_data = {{24{shifted_word[7]}}, shifted_word[7:0]};
            3'b001: load_data = {{16{shifted_word[15]}}, shifted_word[15:0]};
            3'b010: load_data = line_word;
            3'b100: load_data = {24'b0, shifted_word[7:0]};
            3'b101: load_data = {16'b0, shifted_word[15:0]};
            default: load_data = '0;
        endcase
    end

    always_comb begin
        wb_found = wb_held; 
        wb_id = wb_held ? held_wb_id : '0; 

        for (integer i = 0; i < NUM_SLOTS; i++) begin
            if (!wb_found && slots_q[i].state == RESPONSE) begin
                wb_found = 1'b1; 
                wb_id = 2'($unsigned(i)); 
            end 
        end 
    end

    assign res_valid_o = wb_found; 
    assign res_packet_o = slots_q[wb_id].packet; 
    assign mem_addr_o = {slots_q[wb_id].addr[31:2], 2'b00}; 
    assign mem_rmask_o = slots_q[wb_id].store ? '0 : slots_q[wb_id].mask;
    assign mem_wmask_o = slots_q[wb_id].store ? slots_q[wb_id].mask : '0;
    assign mem_rdata_o = slots_q[wb_id].mem_rdata;
    assign mem_wdata_o = slots_q[wb_id].store ? slots_q[wb_id].wdata : '0;
    assign wb_fire = !rst && !flush_i && res_valid_o && res_ready_i;
    
    always_ff @(posedge clk) begin
        if (rst || flush_i) begin
            wb_held <= 1'b0; 
            held_wb_id <= '0; 
        end else if (wb_fire) begin
            wb_held <= 1'b0; 
        end else if (res_valid_o && !wb_held) begin
            wb_held <= 1'b1; 
            held_wb_id <= wb_id; 
        end 
    end



    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer i = 0; i < NUM_SLOTS; i++) begin
                slots_q[i].state <= IDLE; 
            end
        end else if (flush_i) begin
            for (integer i = 0; i < NUM_SLOTS; i++) begin 
                case (slots_q[i].state)
                    CACHE_WAIT, DRAIN: begin
                        if (ufp_resp && resp_id_valid && resp_id == 2'($unsigned(i))) begin
                            slots_q[i].state <= IDLE; 
                        end else begin
                            slots_q[i].state <= DRAIN; 
                        end 
                    end

                    default: slots_q[i].state <= IDLE; 
                endcase
            end
        end else begin
            if (req_valid_i && req_ready_o) begin
                slots_q[alloc_id].state <= CACHE_SEND; 
                slots_q[alloc_id].addr <= addr; 
                slots_q[alloc_id].funct3 <= req_packet_i.funct3; 
                slots_q[alloc_id].store <= (req_packet_i.op == OP_STORE); 
                slots_q[alloc_id].mask <= mask; 
                slots_q[alloc_id].wdata <= req_rs2_i << {addr[1:0], 3'b0}; 
                slots_q[alloc_id].packet.rob_id <= req_packet_i.rob_id; 
                slots_q[alloc_id].packet.rd <= req_packet_i.rd; 
                slots_q[alloc_id].packet.pdst <= req_packet_i.pdst; 
                slots_q[alloc_id].packet.rs1_data <= req_rs1_i; 
                slots_q[alloc_id].packet.rs2_data <= (req_packet_i.op == OP_STORE) ? req_rs2_i : '0; 
                slots_q[alloc_id].packet.next_pc <= req_packet_i.pc + 32'd4; 
                slots_q[alloc_id].packet.branch_taken <= 1'b0; 
            end

            if (cache_req_fire) begin
                slots_q[send_id].state <= CACHE_WAIT; 
            end

            if (ufp_resp && resp_id_valid) begin
                case (slots_q[resp_id].state)
                    DRAIN: begin
                        slots_q[resp_id].state <= IDLE; 
                    end

                    CACHE_WAIT: begin
                        slots_q[resp_id].packet.data <= slots_q[resp_id].store ? '0 : load_data; 
                        slots_q[resp_id].mem_rdata <= slots_q[resp_id].store ? '0 : line_word; 
                        slots_q[resp_id].state <= RESPONSE; 
                    end 

                    default: begin end
                endcase
            end

            if (wb_fire) begin
                slots_q[wb_id].state <= IDLE; 
            end
        end 
    end

endmodule