// Formal properties of dma8237 (included inside the module under FORMAL).
//
// Sections:
//   environment   assumptions about the CPU side of the HRQ/HLDA handshake
//   contract      with ARB_ABSTRACT: assumptions standing in for the arbiter
//   arbitration   which channel gets DACK, and when
//   handshake     DACK only while the DMA holds the bus
//   sequencing    address/count updates, terminal count, modes, config rules
//   invariants    facts about the state that make k-induction converge
//   covers        scenarios that must be reachable, so passing proofs are not vacuous

    reg past_valid = 1'b0;
    always @(posedge clk) past_valid <= 1'b1;
    always @(*) if (!past_valid) assume(rst);

    // ============================================================ environment
    // The CPU raises HLDA only after HRQ, and keeps it while HRQ stays high.
    always @(posedge clk) if (past_valid) begin
        if (!$past(hrq))                  assume(!hlda);
        if ($past(hrq) && $past(hlda) && hrq) assume(hlda);
    end

`ifdef ARB_ABSTRACT
    // ============================================================== contract
    // The arbiter's guarantees G1-G4, proven separately in dma_arbiter_props.sv.
    always @(*) begin
        assume((grant & (grant - 1'b1)) == '0);                 // G1
        assume((grant & ~eligible) == '0);                      // G2
        assume(eligible == '0 || grant != '0);                  // G3
        if (!rotate) assume((eligible & (grant - 1'b1)) == '0); // G4
    end
`endif

    // Copies of last cycle's values, for "what changed" checks.
    reg [AW-1:0] p_addr  [N];
    reg [CW-1:0] p_count [N];
    reg [1:0]    p_mode  [N];
    reg [N-1:0]  p_eligible, p_active;
    // Eligibility as the spec defines it, computed here independently of the
    // RTL's own `eligible` signal, so a bug in that signal cannot hide itself.
    wire [N-1:0] spec_eligible = dreq & ~mask & armed;
    reg          p_xfer, p_tc, p_rotate;
    state_t      p_state;
    reg [1:0]    p_ch;
    integer      i;
    always @(posedge clk) begin
        for (i = 0; i < N; i = i + 1) begin
            p_addr[i]  <= addr[i];
            p_count[i] <= count[i];
            p_mode[i]  <= mode[i];
        end
        p_eligible <= spec_eligible;
        p_active   <= active;
        p_xfer     <= xfer;
        p_tc       <= tc;
        p_rotate   <= rotate;
        p_state    <= state;
        p_ch       <= ch;
    end
    reg p_rst = 1'b1;
    always @(posedge clk) p_rst <= rst;
    wire checks_on = past_valid && !rst && !p_rst;

    // ============================================================ arbitration
    always @(*) if (past_valid && !rst) begin
        a_dack_onehot0: assert((dack & (dack - 1'b1)) == '0);
    end

    for (genvar g = 0; g < N; g = g + 1) begin : g_grant
        always @(posedge clk) if (checks_on)
            if (dack[g] && !$past(dack[g]))
                assert(p_eligible[g]);
    end

    always @(posedge clk) if (checks_on) begin
        // fixed priority: when a grant starts, no lower-numbered channel was eligible
        if (dack != '0 && $past(dack) == '0 && !p_rotate)
            a_fixed_priority: assert((p_eligible & (dack - 1'b1)) == '0);
    end

    // ============================================================== handshake
    always @(*) if (past_valid && !rst) begin
        a_dack_needs_bus: assert(dack == '0 || (hrq && hlda));
        a_req_no_dack:    assert(state != REQ || dack == '0);
        a_xfer_is_dack:   assert(xfer == (dack != '0));
    end

    // ============================================================= sequencing
    always @(posedge clk) if (checks_on) begin
        // each transfer steps the active channel's address up and count down
        if (p_xfer) begin
            a_addr_step:  assert(addr[p_ch]  == p_addr[p_ch] + 1'b1);
            a_count_step: assert(count[p_ch] == p_count[p_ch] - 1'b1);
        end
        // terminal count leaves the channel empty, disarmed and off the bus
        if (p_tc) begin
            a_tc_empties:  assert(count[p_ch] == '0 && !armed[p_ch]);
            a_tc_releases: assert(dack == '0 && state == RELEASE);
        end
        // single mode gives the bus back after one transfer
        if (p_xfer && p_mode[p_ch] == MODE_SINGLE)
            a_single_one_xfer: assert(state == RELEASE);
    end

    // registers change only by a transfer (active channel) or by the CPU in IDLE
    for (genvar g = 0; g < N; g = g + 1) begin : g_stable
        always @(posedge clk) if (checks_on) begin
            if (p_state != IDLE && !(p_xfer && p_ch == g)) begin
                assert(addr[g]  == p_addr[g]);
                assert(count[g] == p_count[g]);
            end
            if (p_state != IDLE)
                assert(mode[g] == p_mode[g]);
        end
        always @(*) if (past_valid && !rst)
            assert(mode[g] != 2'd3);
    end

    // never transfer on an empty channel
    always @(*) if (past_valid && !rst)
        a_no_empty_xfer: assert(!xfer || count[ch] != '0);

    // ============================================================= invariants
    always @(*) if (past_valid && !rst) begin
        a_active_onehot: assert(state != XFER || (active != '0 && (active & (active - 1'b1)) == '0));
        a_active_clear:  assert(state == XFER || active == '0);
    end

    // ================================================================= covers
    // consecutive transfers in the current run
    reg [CW:0] run_len;
    always @(posedge clk)
        if (rst || !xfer) run_len <= '0;
        else              run_len <= run_len + 1'b1;

    // remembers which channel the previous bus grant served
    reg       served_any = 1'b0;
    reg [1:0] last_served;
    always @(posedge clk)
        if (rst) served_any <= 1'b0;
        else if (xfer) begin
            served_any  <= 1'b1;
            last_served <= ch;
        end

    always @(posedge clk) if (checks_on) begin
        // a block-mode channel moves 3 words in one bus grant and ends with TC
        c_block_of_three:   cover(tc && mode[ch] == MODE_BLOCK && run_len == 2);
        // demand mode stops early when DREQ drops, before terminal count
        c_demand_pause:     cover(p_xfer && !p_tc && p_mode[p_ch] == MODE_DEMAND && state == RELEASE);
        // rotating priority lets channel 3 win while channel 0 is also requesting
        c_rotating_ch3_wins: cover(dack[3] && !$past(dack[3]) && p_eligible[0] && p_rotate);
        // two different channels served one after the other
        c_two_channels:     cover(dack[1] && !$past(dack[1]) && served_any && last_served == 2'd0);
        // a request withdrawn before the bus arrives
        c_request_withdrawn: cover(p_state == REQ && state == RELEASE);
    end
