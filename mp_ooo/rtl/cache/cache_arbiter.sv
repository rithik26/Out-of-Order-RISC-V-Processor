module cache_arbiter (
    input logic clk,
    input logic rst,

    // i-cache: refill reads
    input logic [31:0]   ic_addr,
    input logic          ic_read,
    output logic [255:0] ic_rdata,
    output logic         ic_resp,

    // d-cache: refill reads and dirty evictions
    input logic [31:0]   dc_addr,
    input logic          dc_read,
    input logic          dc_write,
    input logic  [255:0] dc_wdata,
    output logic [255:0] dc_rdata,
    output logic         dc_resp,
    input logic dc_req_id, 
    output logic dc_req_ready, 
    output logic dc_resp_id, 
    input logic dc_resp_ready, 


    // cacheline adapter
    output logic [31:0]  line_addr,
    output logic         line_read,
    output logic         line_write,
    output logic [255:0] line_wdata,
    input logic  [255:0] line_rdata,
    input logic          line_resp, 
    output logic [1:0] line_req_id, 
    input logic line_req_ready, 
    input logic [1:0] line_resp_id, 
    output logic line_resp_ready
);

    typedef enum logic [1:0] {
        IDLE,
        ICACHE,
        DCACHE
    } owner_t;

    owner_t owner;

    logic prefer_dc;
    logic grant_ic, grant_dc;
    logic ic_pending; 

    always_comb begin
        grant_ic = 1'b0;
        grant_dc = 1'b0;

        if (!rst) begin
            if (owner == ICACHE) begin
                grant_ic = 1'b1; 
            end else if (owner == DCACHE) begin
                grant_dc = 1'b1; 
            end else if ((dc_read || dc_write) && (!ic_read || ic_pending || prefer_dc)) begin
                grant_dc = 1'b1; 
            end else if (ic_read && !ic_pending) begin
                grant_ic = 1'b1; 
            end
        end 
    end

    assign line_addr  = grant_dc ? dc_addr : ic_addr;
    assign line_read  = grant_ic || (grant_dc && dc_read);
    assign line_write = grant_dc && dc_write;
    assign line_wdata = dc_wdata;

    assign ic_rdata  = line_rdata;
    assign dc_rdata = line_rdata;
    assign line_req_id = grant_dc ? {1'b1, dc_req_id} : 2'b00; 
    assign dc_req_ready = grant_dc && line_req_ready; 

    assign ic_resp = line_resp && !line_resp_id[1]; 
    assign dc_resp = line_resp && line_resp_id[1]; 
    assign dc_resp_id = line_resp_id[0]; 
    assign line_resp_ready = !line_resp_id[1] || dc_resp_ready; 

    always_ff @(posedge clk) begin
        if (rst) begin 
            owner <= IDLE; 
            prefer_dc <= 1'b0; 
            ic_pending <= 1'b0; 
        end else begin
            if (grant_ic || grant_dc) begin
                if (line_req_ready) begin
                    owner <= IDLE; 
                    prefer_dc <= grant_ic; 
                end else begin
                    owner <= grant_dc ? DCACHE : ICACHE; 
                end 
            end 

            if (ic_resp) begin
                ic_pending <= 1'b0; 
            end else if (grant_ic && line_req_ready) begin
                ic_pending <= 1'b1; 
            end 
        end 
    end


endmodule : cache_arbiter