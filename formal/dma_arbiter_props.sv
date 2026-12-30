// Formal properties of dma_arbiter (included inside the module under FORMAL).
//
// These are the arbiter's guarantees G1-G5. The controller proof with
// ARB_ABSTRACT assumes G1-G4 instead of using this module, which is the
// assume-guarantee split: prove the contract here once, rely on it there.

    reg arb_past_valid = 1'b0;
    always @(posedge clk) arb_past_valid <= 1'b1;
    always @(*) if (!arb_past_valid) assume(rst);

    // ------------------------------------------------ G1-G4: combinational
    always @(*) if (arb_past_valid && !rst) begin
        // G1 one-hot or zero
        a_g1_onehot0:  assert((grant & (grant - 1'b1)) == '0);
        // G2 only eligible channels are granted
        a_g2_subset:   assert((grant & ~eligible) == '0);
        // G3 somebody is granted whenever somebody is eligible
        a_g3_nonzero:  assert(eligible == '0 || grant != '0);
        // G4 fixed priority: no eligible channel below the granted one
        if (!rotate)
            a_g4_fixed: assert((eligible & (grant - 1'b1)) == '0);
    end

    // ------------------------------------------ G5: rotating-priority fairness
    // wait_cnt[c] counts the grants that went to other channels while c was
    // eligible. The claim is that it never exceeds N-1. For k-induction the
    // claim is strengthened: waits plus c's distance from the top-priority
    // slot never exceed N-1, because each grant that skips c moves the top
    // slot past the winner, at least one step closer to c.
    reg [CW:0] wait_cnt [N];
    integer w;
    initial for (w = 0; w < N; w = w + 1) wait_cnt[w] = '0;

    always @(posedge clk) begin
        for (w = 0; w < N; w = w + 1) begin
            if (rst) begin
                wait_cnt[w] <= '0;
            end else if (advance && grant != '0) begin
                if (rotate && eligible[w] && !grant[w])
                    wait_cnt[w] <= wait_cnt[w] + 1'b1;
                else
                    wait_cnt[w] <= '0;
            end
        end
    end

    // distance from the top-priority slot to channel c, in scan order
    function automatic [CW:0] dist(input [CW-1:0] from, input integer c);
        dist = (c - from + N) % N;
    endfunction

    for (genvar gw = 0; gw < N; gw = gw + 1) begin : g_fair
        always @(*) if (arb_past_valid && !rst) begin
            assert(wait_cnt[gw] <= N - 1);                        // G5: at most N-1 grants skip a waiting channel
            assert(wait_cnt[gw] + dist(top, gw) <= N - 1);        // inductive strengthening of G5
        end
    end

    // A rotating grant can go to the last channel while channel 0 also requests.
    always @(*) if (arb_past_valid && !rst)
        c_rotation_skips_ch0: cover(rotate && eligible[0] && grant[N-1]);
