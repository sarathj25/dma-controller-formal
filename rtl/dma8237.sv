// A four-channel DMA controller in the style of the Intel 8237A.
//
// What it does: peripherals raise DREQ when they need data moved. The
// controller asks the CPU for the bus (HRQ), waits for hold acknowledge
// (HLDA), grants one channel (DACK) and runs memory transfers for it, each
// one stepping that channel's address up and its word count down. When the
// count runs out it pulses terminal count (TC) and the channel disarms until
// the CPU programs it again.
//
// Per channel: current address, remaining word count, transfer mode, mask.
// Modes, as on the 8237A:
//   SINGLE  one transfer per bus grant, then the bus goes back to the CPU
//   BLOCK   transfers continue until terminal count
//   DEMAND  transfers continue while DREQ stays high (and the count lasts)
//
// Simplifications against the real part: one transfer per clock, no
// memory-to-memory mode, no auto-initialize, and the CPU programs a channel
// through a simple write port instead of the 8-bit register file.
//
// States:
//   IDLE     CPU owns the bus; configuration writes are accepted here only
//   REQ      HRQ high, waiting for HLDA
//   XFER     DACK high for the granted channel; one transfer per clock
//   RELEASE  HRQ low, waiting for the CPU to drop HLDA

module dma8237 #(
    parameter int N  = 4,      // channels
    parameter int AW = 8,      // address bits
    parameter int CW = 4       // count bits
) (
    input  logic          clk,
    input  logic          rst,
    // CPU programming port
    input  logic          cfg_we,
    input  logic [1:0]    cfg_ch,
    input  logic [AW-1:0] cfg_addr,
    input  logic [CW-1:0] cfg_count,
    input  logic [1:0]    cfg_mode,
    input  logic          mask_we,
    input  logic [N-1:0]  mask_val,
    input  logic          rotate_in,     // 1 = rotating priority, 0 = fixed
    // peripherals
    input  logic [N-1:0]  dreq,
    output logic [N-1:0]  dack,
    // CPU bus handshake
    output logic          hrq,
    input  logic          hlda,
    // memory side
    output logic          xfer,          // one transfer this cycle
    output logic [AW-1:0] mem_addr,
    output logic          tc             // terminal count: last transfer of a channel
);
    localparam logic [1:0] MODE_SINGLE = 2'd0, MODE_BLOCK = 2'd1, MODE_DEMAND = 2'd2;
    typedef enum logic [1:0] {IDLE, REQ, XFER, RELEASE} state_t;

    state_t        state;
    logic [AW-1:0] addr  [N];
    logic [CW-1:0] count [N];
    logic [1:0]    mode  [N];
    logic [N-1:0]  mask;
    logic          rotate;
    logic [N-1:0]  active;              // one-hot: the channel being served in XFER

    // A channel is armed while it still has words to move.
    logic [N-1:0] armed;
    genvar gc;
    for (gc = 0; gc < N; gc = gc + 1) begin : g_armed
        assign armed[gc] = (count[gc] != '0);
    end

    logic [N-1:0] eligible, grant;
    assign eligible = dreq & ~mask & armed;

    // ---------------------------------------------------------------- arbiter
`ifdef ARB_ABSTRACT
    // For the assume-guarantee proof the real arbiter is replaced by an
    // unconstrained one; formal/dma8237_props.sv assumes only its contract.
    (* anyseq *) logic [N-1:0] free_grant;
    assign grant = free_grant;
`else
    dma_arbiter #(.N(N)) u_arb (
        .clk(clk), .rst(rst), .eligible(eligible), .rotate(rotate),
        .advance(state == REQ && hlda && eligible != '0), .grant(grant)
    );
`endif

    // ------------------------------------------------------------ helpers
    function automatic [1:0] index_of(input [N-1:0] onehot);
        integer c;
        begin
            index_of = 2'd0;
            for (c = 0; c < N; c = c + 1)
                if (onehot[c]) index_of = c;
        end
    endfunction

    logic [1:0] ch;                      // index of the active channel
    assign ch = index_of(active);

    // -------------------------------------------------------------- outputs
    assign hrq      = (state == REQ) || (state == XFER);
    assign dack     = (state == XFER) ? active : '0;
    assign xfer     = (state == XFER);
    assign mem_addr = addr[ch];
    assign tc       = xfer && (count[ch] == 1);

    // Whether to keep the bus after this cycle's transfer.
    logic keep_going;
    always_comb begin
        case (mode[ch])
            MODE_BLOCK:  keep_going = !tc;
            MODE_DEMAND: keep_going = !tc && dreq[ch];
            default:     keep_going = 1'b0;         // SINGLE
        endcase
    end

    // ------------------------------------------------------------ the FSM
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= IDLE;
            active <= '0;
            mask   <= '1;                  // all channels masked after reset, as on the 8237A
            rotate <= 1'b0;
            for (int c = 0; c < N; c = c + 1) begin
                addr[c]  <= '0;
                count[c] <= '0;
                mode[c]  <= MODE_SINGLE;
            end
        end else begin
            case (state)
                IDLE: begin
                    // The CPU owns the bus, so it may reprogram the controller.
                    if (cfg_we) begin
                        addr[cfg_ch]  <= cfg_addr;
                        count[cfg_ch] <= cfg_count;
                        mode[cfg_ch]  <= (cfg_mode == 2'd3) ? MODE_SINGLE : cfg_mode;
                    end
                    if (mask_we) mask <= mask_val;
                    rotate <= rotate_in;
                    if (eligible != '0 && !cfg_we && !mask_we)
                        state <= REQ;
                end
                REQ: begin
                    if (eligible == '0) begin
                        state <= RELEASE;          // the request went away: give up the bus
                    end else if (hlda) begin
                        active <= grant;           // channel chosen as the bus arrives
                        state  <= XFER;
                    end
                end
                XFER: begin
                    addr[ch]  <= addr[ch] + 1'b1;
                    count[ch] <= count[ch] - 1'b1;
                    if (!keep_going) begin
                        active <= '0;
                        state  <= RELEASE;
                    end
                end
                RELEASE: begin
                    if (!hlda) state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end

`ifdef FORMAL
    `include "dma8237_props.sv"
`endif
endmodule
