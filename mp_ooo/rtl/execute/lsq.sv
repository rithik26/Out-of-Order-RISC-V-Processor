module lsq
    import rv32im_types::*;
#(
    parameter integer DEPTH = 4, // four entries per queue by default
    localparam integer W = (DEPTH > 1) ? $clog2(DEPTH) : 1
) (
    input logic clk, rst, flush_i,

    input logic dispatch_valid_i,
    output logic load_room_o, store_room_o,
    input issue_packet_t dispatch_packet_i,

    input logic [NUM_PHYS_REGS-1:0] busy_i,
    input logic head_valid_i,
    input rob_id_t head_id_i,
    input logic [31:0] base_data_i,

    output logic lsu_valid_o,
    input logic lsu_ready_i,
    output issue_packet_t lsu_packet_o,
    output logic operands_ready_o
);

    typedef logic [W-1:0] ptr_t;

    function automatic ptr_t bump(input ptr_t p);
        return (p == ptr_t'($unsigned(DEPTH-1))) ? '0 : p + 1'b1;
    endfunction

    issue_packet_t loads [DEPTH], stores [DEPTH];
    ptr_t lt, sh, st, prep_slot;
    logic [DEPTH-1:0] lh_oh;

    issue_packet_t head_load;
    logic [DEPTH-1:0] head_deps;
    logic head_load_valid, head_load_ready;

    logic [DEPTH-1:0] lv, sv, known;
    // for each load which older store slots must it check?
    logic [DEPTH-1:0] deps [DEPTH];
    logic [DEPTH-1:0] remaining;

    logic [29:0] sword [DEPTH];
    logic [3:0] smask [DEPTH];
    logic take_store, prep, blocked;
    logic pop_l, pop_s, push_l, push_s;
    logic [31:0] eff;
    logic [3:0] bytes;
    logic [DEPTH-1:0] lrdy1_q, srdy1_q, srdy2_q;

    // one-hot head selects oldest load and its store dependency mask directly
    // this avoids a binary pointer decode in read path
    always_comb begin
        head_load = '0;
        head_deps = '0;

        for (integer i = 0; i < DEPTH; i++) begin
            if (lh_oh[i]) begin
                head_load = head_load | loads[i];
                head_deps = head_deps | deps[i];
            end
        end
    end

    assign head_load_valid = |(lv & lh_oh);
    assign head_load_ready = |(lrdy1_q & lh_oh);

    assign load_room_o  = !rst && !flush_i && !lv[lt];
    assign store_room_o = !rst && !flush_i && !sv[st];
    assign push_l = dispatch_valid_i && dispatch_packet_i.op == OP_LOAD
                    && load_room_o;
    assign push_s = dispatch_valid_i && dispatch_packet_i.op == OP_STORE
                    && store_room_o;

    // compare all store ROB IDs in parallel
    // only valid head slot can match
    logic [DEPTH-1:0] store_head_match;

    for (genvar s = 0; s < DEPTH; s++) begin : gen_store_head_match
        localparam ptr_t SLOT = ptr_t'($unsigned(s));

        assign store_head_match[s] =
            (sh == SLOT) && sv[s] && (stores[s].rob_id == head_id_i);
    end

    assign take_store = head_valid_i && (|store_head_match);

    // borrow LSU base read port to resolve older store address
    // only calc address, not storing the store data
    always_comb begin
        prep = 1'b0;
        prep_slot = '0;
        for (integer i = 0; i < DEPTH; i++) begin
            if (!prep && head_load_valid && head_deps[i] && !known[i] &&
                srdy1_q[i]) begin
                prep = 1'b1;
                prep_slot = ptr_t'($unsigned(i));
            end
        end
    end

    always_comb begin
        lsu_packet_o = head_load;
        if (take_store)
            lsu_packet_o = stores[sh];
        else if (prep)
            lsu_packet_o = stores[prep_slot];
    end

    always_comb begin
        operands_ready_o = head_load_ready;
        if (take_store)
            operands_ready_o = srdy1_q[sh] && srdy2_q[sh];
        else if (prep)
            operands_ready_o = srdy1_q[prep_slot] && srdy2_q[prep_slot];
    end

    always_ff @(posedge clk) begin
        for (integer i = 0; i < DEPTH; i++) begin
            if (push_l && lt == ptr_t'($unsigned(i)))
                lrdy1_q[i] <= !busy_i[dispatch_packet_i.ps1];
            else
                lrdy1_q[i] <= !busy_i[loads[i].ps1];
            if (push_s && st == ptr_t'($unsigned(i))) begin
                srdy1_q[i] <= !busy_i[dispatch_packet_i.ps1];
                srdy2_q[i] <= !busy_i[dispatch_packet_i.ps2];
            end else begin
                srdy1_q[i] <= !busy_i[stores[i].ps1];
                srdy2_q[i] <= !busy_i[stores[i].ps2];
            end
        end
    end

    assign eff = base_data_i + lsu_packet_o.imm;

    always_comb begin
        case (lsu_packet_o.funct3[1:0])
            2'b00:   bytes = 4'b0001 << eff[1:0];
            2'b01:   bytes = 4'b0011 << eff[1:0];
            default: bytes = 4'b1111;
        endcase

        blocked = 1'b0;
        for (integer i = 0; i < DEPTH; i++) begin
            if (head_deps[i] &&
                (!known[i] ||
                 ((sword[i] == eff[31:2]) && (|(smask[i] & bytes)))))
                blocked = 1'b1;
        end
    end

    // prep cycle reads PRF but does not submit LSU request
    assign lsu_valid_o = !rst && !flush_i &&
                         (take_store || (head_load_valid && !prep && !blocked));
    assign pop_s = lsu_valid_o && lsu_ready_i && take_store;
    assign pop_l = lsu_valid_o && lsu_ready_i && !take_store;

    always_comb begin
        remaining = sv;
        if (pop_s)
            remaining[sh] = 1'b0;
    end

    always_ff @(posedge clk) begin
        if (rst || flush_i) begin
            lh_oh <= {{(DEPTH-1){1'b0}}, 1'b1};
            lt <= '0;
            sh <= '0;
            st <= '0;
            lv <= '0;
            sv <= '0;
            known <= '0;
        end else begin
            if (!take_store && prep) begin
                sword[prep_slot] <= eff[31:2];
                smask[prep_slot] <= bytes;
                known[prep_slot] <= 1'b1;
            end

            if (pop_s) begin
                sv[sh] <= 1'b0;
                sh <= bump(sh);
            end
            if (push_s) begin
                stores[st] <= dispatch_packet_i;
                sv[st] <= 1'b1;
                known[st] <= 1'b0;
                st <= bump(st);
            end

            // clear old dependency before the store q slot can be reused
            // new load coming in only looks at current stores in queue
            for (integer i = 0; i < DEPTH; i++) begin
                if (push_l && lt == ptr_t'($unsigned(i)))
                    deps[i] <= remaining;
                else if (pop_s)
                    deps[i][sh] <= 1'b0;
            end

            if (pop_l) begin
                for (integer i = 0; i < DEPTH; i++) begin
                    if (lh_oh[i]) begin
                        lv[i] <= 1'b0;
                    end
                end
                // rotate to next head slot, with wraparound
                lh_oh <= (lh_oh << 1) | (lh_oh >> (DEPTH-1));
            end
            if (push_l) begin
                loads[lt] <= dispatch_packet_i;
                lv[lt] <= 1'b1;
                lt <= bump(lt);
            end
        end
    end
endmodule
