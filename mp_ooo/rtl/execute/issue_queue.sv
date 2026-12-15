module issue_queue
    import rv32im_types::*;
#(
    parameter integer DEPTH = 8,
    parameter integer NUM_P_REGS = NUM_PHYS_REGS,

    parameter integer PAYLOAD_WIDTH = $bits(issue_packet_t),
    localparam integer P_REG_ID_WIDTH = $clog2(NUM_P_REGS),
    localparam integer SLOT_WIDTH = (DEPTH > 1) ? $clog2(DEPTH) : 1
) (
    input logic clk,
    input logic rst,
    input logic flush_i,

    input logic dispatch_valid_i,
    output logic dispatch_ready_o,
    input logic [P_REG_ID_WIDTH-1:0] dispatch_psrc1_i,
    input logic [P_REG_ID_WIDTH-1:0] dispatch_psrc2_i,
    input logic [1:0] dispatch_src_used_i,
    input logic [1:0] dispatch_fu_i,
    input logic [PAYLOAD_WIDTH-1:0] dispatch_payload_i,

    input logic [NUM_P_REGS-1:0] busy_i,
    input logic [3:0] fu_ready_i,
    input logic issue_grant_i,

    output logic issue_valid_o,
    output logic issue_candidate_valid_o,
    output logic [P_REG_ID_WIDTH-1:0] issue_psrc1_o,
    output logic [P_REG_ID_WIDTH-1:0] issue_psrc2_o,
    output logic [1:0] issue_fu_o,
    output logic [PAYLOAD_WIDTH-1:0] issue_payload_o
);

    typedef struct packed {
        logic [P_REG_ID_WIDTH-1:0] psrc1;
        logic [P_REG_ID_WIDTH-1:0] psrc2;
        logic [1:0] fu;
        logic [PAYLOAD_WIDTH-1:0] payload;
    } entry_t;

    entry_t entries_q [DEPTH];
    logic [DEPTH-1:0] valid_q;
    logic [DEPTH-1:0] eligible;
    logic [NUM_P_REGS-1:0] source_busy;
    logic [SLOT_WIDTH-1:0] free_slot, issue_slot;
    entry_t dispatch_entry, issue_entry;

    assign source_busy = {busy_i[NUM_P_REGS-1:1], 1'b0};

    // source use mask: bit 0 is rs1, bit 1 is rs2. unused source reads p0
    assign dispatch_entry = {
        dispatch_src_used_i[0] ? dispatch_psrc1_i : P_REG_ID_WIDTH'(0),
        dispatch_src_used_i[1] ? dispatch_psrc2_i : P_REG_ID_WIDTH'(0),
        dispatch_fu_i,
        dispatch_payload_i
    };

    // FU id: 0 = ALU, 1 = MUL, 2 = DIV, 3 = branch
    for (genvar i = 0; i < DEPTH; i++) begin : gen_eligibility
        entry_t slot_entry;
        assign slot_entry = entries_q[i];
        logic ready1_q, ready2_q;
        always_ff @(posedge clk) begin
            if (!rst && !flush_i) begin
                if (dispatch_valid_i && dispatch_ready_o &&
                    free_slot == SLOT_WIDTH'($unsigned(i))) begin
                    ready1_q <= !source_busy[dispatch_entry.psrc1];
                    ready2_q <= !source_busy[dispatch_entry.psrc2];
                end else if (valid_q[i]) begin
                    ready1_q <= !source_busy[slot_entry.psrc1];
                    ready2_q <= !source_busy[slot_entry.psrc2];
                end
            end
        end
        assign eligible[i] = valid_q[i]
            && ready1_q && ready2_q
            && fu_ready_i[slot_entry.fu];
    end

    // A redirect cancels transfers; it need not choose their addresses.
    logic issue_found, free_found;

    always_comb begin
        issue_found = 1'b0;
        free_found = 1'b0;
        issue_slot = '0;
        free_slot = '0;

        for (integer i = 0; i < DEPTH; i++) begin
            if (!issue_found && eligible[i]) begin
                issue_found = 1'b1;
                issue_slot = SLOT_WIDTH'($unsigned(i));
            end
            if (!free_found && !valid_q[i]) begin
                free_found = 1'b1;
                free_slot = SLOT_WIDTH'($unsigned(i));
            end
        end
    end

    assign issue_candidate_valid_o = issue_found;
    assign issue_valid_o = issue_found && !rst && !flush_i;
    assign dispatch_ready_o = free_found && !rst && !flush_i;

    // payload only valid when issue_valid_o is asserted
    assign issue_entry = entries_q[issue_slot];
    assign issue_psrc1_o = issue_entry.psrc1;
    assign issue_psrc2_o = issue_entry.psrc2;
    assign issue_fu_o = issue_entry.fu;
    assign issue_payload_o = issue_entry.payload;

    always_ff @(posedge clk) begin
        if (rst || flush_i) begin
            valid_q <= '0;
        end else begin
            if (issue_valid_o && issue_grant_i) begin
                valid_q[issue_slot] <= 1'b0;
            end
            if (dispatch_valid_i && dispatch_ready_o) begin
                entries_q[free_slot] <= dispatch_entry;
                valid_q[free_slot] <= 1'b1;
            end
        end
    end

endmodule