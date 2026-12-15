module free_list
    import rv32im_types::*;
(
    input  logic clk,
    input  logic rst,

    input  logic restore_i,
    input  phys_id_t retire_phys_i [2], // new committed tag from the ROB

    output logic [1:0] available_o,
    output phys_id_t   phys_o [2],

    input  logic [1:0] take_i,
    input  logic [1:0] reclaim_valid_i,
    input  phys_id_t reclaim_phys_i [2]
);
    // set bit == physical register is free
    logic [NUM_PHYS_REGS-1:0] free_q;            // dispatch can allocate this register currently
    logic [NUM_PHYS_REGS-1:0] committed_free_q;  // register would be free if all unretired instructions were thrown away

    always_comb begin
        available_o = '0;
        phys_o[0] = '0;
        phys_o[1] = '0;
        // offer the 2 lowest free tags, if just 1 then take offer 0
        for (integer i = 1; i < NUM_PHYS_REGS; i++) begin
            if (free_q[i]) begin
                if (!available_o[0]) begin
                    phys_o[0] = phys_id_t'(i);
                    available_o[0] = 1'b1;
                end else if (!available_o[1]) begin
                    phys_o[1] = phys_id_t'(i);
                    available_o[1] = 1'b1;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer i = 0; i < NUM_PHYS_REGS; i++) begin // p0-p31 start mapped, p32 and up start free
                free_q[i]           <= (i >= 32);
                committed_free_q[i] <= (i >= 32);
            end
        end else begin
            // keep track of old/new committed tags
            for (integer i = 0; i < 2; i++) begin
                if (reclaim_valid_i[i]) begin
                    committed_free_q[reclaim_phys_i[i]] <= 1'b1;
                    committed_free_q[retire_phys_i[i]]  <= 1'b0;
                end
            end

            if (restore_i) begin
                free_q <= committed_free_q;
            end else begin
                for (integer i = 0; i < 2; i++) begin
                    // return the previous committed tag
                    if (reclaim_valid_i[i]) begin
                        free_q[reclaim_phys_i[i]] <= 1'b1;
                    end
                    
                    // consume the offered ID only when dispatch takes it
                    if (take_i[i] && available_o[i]) begin
                        free_q[phys_o[i]] <= 1'b0;
                    end
                end
            end
        end
    end
endmodule : free_list