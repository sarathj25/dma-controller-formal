// Channel arbiter for the DMA controller: fixed or rotating priority.
//
// Fixed:    channel 0 always wins, then 1, 2, 3.
// Rotating: the channel just served drops to lowest priority, so every
//           channel that keeps requesting is served within N grants.
//
// The grant is combinational (one-hot, or zero when nobody is eligible);
// `advance` tells the arbiter that the grant was actually taken, which is
// when the rotation moves on.
//
// The contract this module guarantees (proven in formal/dma_arbiter_props.sv,
// and assumed by the controller proof):
//   G1  grant is one-hot or zero
//   G2  grant is a subset of eligible
//   G3  grant is non-zero whenever eligible is non-zero
//   G4  in fixed mode the grant is the lowest-numbered eligible channel
//   G5  in rotating mode, a channel that stays eligible is granted within N grants

module dma_arbiter #(
    parameter int N = 4                      // a power of two: the rotation pointer wraps by overflow
) (
    input  logic         clk,
    input  logic         rst,
    input  logic [N-1:0] eligible,
    input  logic         rotate,
    input  logic         advance,
    output logic [N-1:0] grant
);
    localparam int CW = $clog2(N);
    localparam logic [N-1:0] ONE = 1;

    logic [CW-1:0] top;          // highest-priority channel in rotating mode

    // Scan the channels starting at `start`, wrapping around; the first
    // eligible one wins.
    function automatic [N-1:0] pick(input [N-1:0] elig, input [CW-1:0] start);
        integer k;
        begin
            pick = '0;
            for (k = N - 1; k >= 0; k = k - 1)
                if (elig[(start + k) % N])
                    pick = ONE << ((start + k) % N);   // later (lower k) assignments win
        end
    endfunction

    assign grant = pick(eligible, rotate ? top : '0);

    function automatic [CW-1:0] index_of(input [N-1:0] onehot);
        integer c;
        begin
            index_of = '0;
            for (c = 0; c < N; c = c + 1)
                if (onehot[c]) index_of = c;
        end
    endfunction

    logic [CW-1:0] next_top;
    assign next_top = index_of(grant) + 1'b1;      // wraps naturally: N is a power of two

    always_ff @(posedge clk)
        if (rst)
            top <= '0;
        else if (advance && rotate && grant != '0)
            top <= next_top;
`ifdef FORMAL
    `include "dma_arbiter_props.sv"
`endif
endmodule
