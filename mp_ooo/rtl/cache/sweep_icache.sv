module sweep_icache (
    input   logic           clk,
    input   logic           rst,

    // cpu side signals, ufp -> upward facing port
    input   logic   [31:0]  ufp_addr,
    input   logic   [3:0]   ufp_rmask,
    input   logic   [3:0]   ufp_wmask,
    output  logic   [255:0]  ufp_rdata,
    input   logic   [31:0]  ufp_wdata,
    output  logic           ufp_resp,

    // memory side signals, dfp -> downward facing port
    output  logic   [31:0]  dfp_addr,
    output  logic           dfp_read,
    output  logic           dfp_write,
    input   logic   [255:0] dfp_rdata,
    output  logic   [255:0] dfp_wdata,
    input   logic           dfp_resp
);

    import cache_types::*;

    cache_state_t state, next_state;

    logic [31:0] req_addr;
    logic [3:0]  req_rmask;
    logic [3:0]  req_wmask;
    logic [31:0] req_wdata;
    logic        req_pending;

    logic accept_req;

    logic [20:0] req_tag;
    logic [5:0] req_index;
    logic [2:0]  req_word;

    logic [5:0] array_index;

    logic [1:0]   data_web;
    logic [31:0]  data_wmask;
    logic [255:0] data_din;
    logic [255:0] data_dout [2];

    logic [1:0]  tag_web;
    logic [20:0] tag_din;
    logic [20:0] tag_dout [2];

    logic [1:0] valid_web;
    logic       valid_din;
    logic [1:0] valid_dout;

    logic [1:0] dirty_web;
    logic       dirty_din;
    logic [1:0] dirty_dout;

    logic       plru_web;
    logic plru_din;
    logic plru_dout;

    logic [1:0] hit_vec;
    logic       hit;
    logic hit_way;

    logic replacement_way;
    logic victim_way;
    logic [20:0]  victim_tag;
    logic [255:0] victim_data;

    assign accept_req      = (((|ufp_rmask) || (|ufp_wmask)) && !req_pending && (state == IDLE) && !rst);
    
    assign req_tag         = req_addr[31:11];
    assign req_index       = req_addr[10:5];
    assign req_word        = req_addr[4:2];

    assign array_index     = req_pending ? req_index : ufp_addr[10:5];

    always_ff @(posedge clk) begin // State machine register
        if (rst) begin
            state <= IDLE;
        end else begin
            state <= next_state;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            req_addr    <= '0;
            req_rmask   <= '0;
            req_wmask   <= '0;
            req_wdata   <= '0;
            req_pending <= 1'b0;
        end else begin
            if (accept_req) begin
                req_addr    <= ufp_addr;
                req_rmask   <= ufp_rmask;
                req_wmask   <= ufp_wmask;
                req_wdata   <= ufp_wdata;
                req_pending <= 1'b1;
            end else if (ufp_resp) begin
                req_pending <= 1'b0;
            end
        end
    end


    generate for (genvar i = 0; i < 2; i++) begin : arrays
        sweep_ic_data data_array (
            .clk0       (clk),
            .csb0       (1'b0),
            .web0       (data_web[i]),
            .wmask0     (data_wmask),
            .addr0      (array_index),
            .din0       (data_din),
            .dout0      (data_dout[i])
        );
        sweep_ic_tag tag_array (
            .clk0       (clk),
            .csb0       (1'b0),
            .web0       (tag_web[i]),
            .addr0      (array_index),
            .din0       (tag_din),
            .dout0      (tag_dout[i])
        );
        sp_ff_array #(.S_INDEX(6)) valid_array (
            .clk0       (clk),
            .rst0       (rst),
            .csb0       (1'b0),
            .web0       (valid_web[i]),
            .addr0      (array_index),
            .din0       (valid_din),
            .dout0      (valid_dout[i])
        );
        sp_ff_array #(.S_INDEX(6)) dirty_array (
            .clk0       (clk),
            .rst0       (rst),
            .csb0       (1'b0),
            .web0       (dirty_web[i]),
            .addr0      (array_index),
            .din0       (dirty_din),
            .dout0      (dirty_dout[i])
        );

        assign hit_vec[i] = (valid_dout[i] && (tag_dout[i] == req_tag));

    end endgenerate

    sp_ff_array #(
        .S_INDEX(6),
        .WIDTH(1)
    ) lru_array (
        .clk0       (clk),
        .rst0       (rst),
        .csb0       (1'b0),
        .web0       (plru_web),
        .addr0      (array_index),
        .din0       (plru_din),
        .dout0      (plru_dout)
    );

    assign hit = |hit_vec;

    assign hit_way = hit_vec[1];
    assign replacement_way = plru_dout;
    assign plru_din = !hit_way;

    // Victim ff
    always_ff @(posedge clk) begin
        if (rst) begin
            victim_way  <= '0;
            victim_tag  <= '0;
            victim_data <= '0;
        end else if ((state == HIT) && req_pending && !hit) begin
            victim_way  <= replacement_way;
            victim_tag  <= tag_dout[replacement_way];
            victim_data <= data_dout[replacement_way];
        end
    end

    // FSM logic
    always_comb begin
        next_state = state;

        ufp_resp  = '0;
        ufp_rdata = '0;

        dfp_addr  = '0;
        dfp_read  = '0;
        dfp_write = '0;
        dfp_wdata = '0;

        data_web  = '1;
        tag_web   = '1;
        valid_web = '1;
        dirty_web = '1;
        plru_web  = '1;

        data_wmask = '0;
        data_din   = '0;
        tag_din    =  req_tag;
        valid_din  = '1;
        dirty_din  = '0;

        if (rst) begin
            next_state = IDLE;
        end else begin

            case (state) 

                IDLE: begin
                    if (req_pending || accept_req) begin
                        next_state = HIT;
                    end
                end

                HIT: begin

                    if (req_pending) begin
                        if (hit) begin
                            ufp_resp = 1'b1;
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

                            plru_web = 1'b0;
                            next_state = IDLE;
                        end else begin
                            if (valid_dout[replacement_way] && dirty_dout[replacement_way]) begin
                                next_state = WRITEBACK;
                            end else begin
                                next_state = ALLOCATE;
                            end
                        end
                    end else begin
                        next_state = IDLE;
                    end
                end

                WRITEBACK: begin
                    dfp_addr = {victim_tag, req_index, 5'b0};
                    dfp_wdata = victim_data;
                    dfp_write = 1'b1;

                    if (dfp_resp) begin
                        next_state = ALLOCATE;
                    end
                end

                ALLOCATE: begin
                    dfp_addr = {req_addr[31:5], 5'b0};
                    dfp_read = 1'b1;

                    if (dfp_resp) begin
                        data_web[victim_way] = 1'b0;
                        data_wmask           = '1;
                        data_din             = dfp_rdata;
                        
                        tag_web[victim_way]   = 1'b0;
                        valid_web[victim_way] = 1'b0;
                        dirty_web[victim_way] = 1'b0;

                        next_state = IDLE;
                    end
                end

                default: next_state = IDLE;

            endcase
        end
    end

endmodule