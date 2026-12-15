module rrat 
    import rv32im_types::*; 
(
    input logic clk, 
    input logic rst, 
    
    // from rob
    input logic [1:0] retire_valid_i, 
    input logic [4:0] retire_reg_id_i [2], 
    input phys_id_t retire_p_reg_id_i [2],

    // for free list
    output logic [1:0] free_valid_o, 
    output phys_id_t free_p_reg_id_o [2],
    output phys_id_t committed_map_o [32]
);

phys_id_t committed_mapping[32]; // committed for arch regs

assign committed_map_o = committed_mapping;

always_comb begin
    for (integer lane = 0; lane < 2; lane++) begin
        free_valid_o[lane] = !rst && retire_valid_i[lane] && (retire_reg_id_i[lane] != 5'd0) && (retire_p_reg_id_i[lane] != '0); 
        free_p_reg_id_o[lane] = committed_mapping[retire_reg_id_i[lane]];  
    end

    if (free_valid_o[0] && free_valid_o[1] && (retire_reg_id_i[0] == retire_reg_id_i[1])) begin
        free_p_reg_id_o[1] = retire_p_reg_id_i[0]; 
    end
end

always_ff @(posedge clk) begin
    if (rst) begin
        for (integer i = 0; i < 32; i++) begin
            committed_mapping[i] <= phys_id_t'(i); // set to arch reg id
        end
    end else begin
        for (integer lane = 0; lane < 2; lane++) begin
            if (free_valid_o[lane]) begin
                committed_mapping[retire_reg_id_i[lane]] <= retire_p_reg_id_i[lane]; 
            end
        end 
    end
end

endmodule