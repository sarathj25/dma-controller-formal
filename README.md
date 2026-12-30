# Multi-Channel DMA Controller: Formal Verification

A four-channel DMA controller in the style of the Intel 8237A, with a full formal property set proven by k-induction in SymbiYosys: arbitration, the CPU bus handshake and transfer sequencing. The proof is split assume-guarantee style, the cover points show every scenario is reachable, and a mutation check plants seven bugs to show each one makes a proof fail.

> **About this repository.** This is a clean, fully commented rebuild of my multi-channel DMA controller formal verification project, written with AI assistance in December 2026. The original was proven with SVA in Synopsys VC Formal and Cadence JasperGold; this version expresses the same kinds of properties in the subset that open-source Yosys accepts and proves them with SymbiYosys, so anyone can rerun every proof.

## Results from this code

| Task | What it proves | Result |
| --- | --- | --- |
| `arbiter` | The arbiter's contract G1-G5 on the arbiter alone | Proven by k-induction |
| `controller` | Every controller property, against an abstract arbiter that only satisfies G1-G4 | Proven by k-induction |
| `full` | Every property on the complete design, real arbiter included | Proven by k-induction |
| `cover` | 6 scenarios reachable, each with a witness trace | All 6 reached within 12 cycles of reset |
| Mutation check | 7 planted bugs, one at a time | All 7 caught |

The whole run takes about 35 seconds. Full output: [`results/proofs.txt`](results/proofs.txt).

## The design

```
                 +---------------------------- dma8237 ----------------------------+
 DREQ[3:0] ----> | eligible = DREQ & ~mask & armed --> dma_arbiter --> grant       |
                 |                                    (fixed or rotating)          |
 DACK[3:0] <---- |                                                                 |
                 |   IDLE --(eligible)--> REQ --(HLDA)--> XFER --(done)--> RELEASE |
 HRQ  ---------> |    ^  CPU may program            one transfer      waits for    |
 HLDA <--------- |    |  channels here              per clock         HLDA low     |
                 |    +------------------------------------------------------+     |
 mem_addr, xfer, |   per channel: address, word count, mode, mask              |    |
 TC  <---------- +-----------------------------------------------------------------+
```

- **Channels** hold a current address, a remaining word count, a mode and a mask bit. A channel is armed while its count is non-zero.
- **Modes**, as on the 8237A: single (one transfer per bus grant), block (until terminal count) and demand (while DREQ stays high).
- **Bus handshake**: the controller raises HRQ, waits for HLDA, grants one channel and transfers; when done it drops HRQ and waits for the CPU to take HLDA back.
- **Arbitration**: fixed priority (channel 0 first) or rotating (the channel just served drops to last place).

Simplified against the real part: one transfer per clock, no memory-to-memory mode, no auto-initialize, and a simple programming port.

## The properties

| Group | Property | Meaning |
| --- | --- | --- |
| Arbiter contract | G1 | The grant is one-hot or zero |
| | G2 | Only eligible channels are granted |
| | G3 | Someone is granted whenever someone is eligible |
| | G4 | In fixed mode, the lowest-numbered eligible channel wins |
| | G5 | In rotating mode, a channel that stays eligible waits at most 3 grants |
| Arbitration | `a_dack_onehot0` | At most one DACK at a time |
| | grant was eligible | A channel gets DACK only if, as the spec defines it, it was requesting, unmasked and armed |
| | `a_fixed_priority` | In fixed mode, no lower-numbered channel was eligible when a grant started |
| Handshake | `a_dack_needs_bus` | DACK only while HRQ and HLDA are both high |
| | `a_req_no_dack`, `a_xfer_is_dack` | No DACK while requesting; a transfer happens exactly when DACK is high |
| Sequencing | `a_addr_step`, `a_count_step` | Each transfer adds 1 to the address and takes 1 off the count |
| | `a_tc_empties`, `a_tc_releases` | After terminal count the channel is empty, disarmed and off the bus |
| | `a_single_one_xfer` | Single mode gives the bus back after one transfer |
| | stable registers | Address, count and mode change only by a transfer of that channel, or by the CPU in IDLE |
| | `a_no_empty_xfer` | Never a transfer on an empty channel |
| Invariants | `a_active_onehot`, `a_active_clear`, legal mode | Facts about the state that let k-induction close |

Two environment assumptions describe the CPU: HLDA rises only after HRQ, and stays high while HRQ does.

Two choices that make the properties trustworthy:

- **Eligibility in the properties is computed from the spec,** `dreq & ~mask & armed`, not taken from the RTL's own `eligible` signal. A bug in that signal would otherwise hide itself; the `mask_ignored` mutant is the proof that this matters.
- **G5 is strengthened for induction.** The plain claim "waits at most N-1" is true but not inductive: an unreachable start state could already be at the limit. The proven form adds the channel's distance from the top-priority slot, which every skipping grant reduces by at least one.

## Assume-guarantee

The `arbiter` task proves G1-G5 on the arbiter alone. The `controller` task builds the controller with `ARB_ABSTRACT`, which replaces the arbiter with a free signal and assumes only G1-G4 about it. So the controller is proven correct with any arbiter that meets the contract, and the real arbiter is proven to meet it. The `full` task re-proves everything on the complete design as an end-to-end check.

## Covers

| Cover | Scenario | Reached at cycle |
| --- | --- | --- |
| `c_request_withdrawn` | DREQ drops before the bus arrives; the controller gives up the request | 5 |
| `c_rotation_skips_ch0` | Rotating priority grants channel 3 while channel 0 also requests | 6 |
| `c_demand_pause` | A demand-mode transfer stops early because DREQ dropped | 7 |
| `c_block_of_three` | A block-mode channel moves 3 words in one grant and ends with terminal count | 8 |
| `c_two_channels` | Channel 0 is served, then channel 1 | 12 |
| `c_rotating_ch3_wins` | At the controller level, channel 3 wins a rotating grant over channel 0 | 12 |

## Mutation check

| Planted bug | Caught by |
| --- | --- |
| Grant taken without waiting for HLDA | `a_dack_needs_bus` |
| Count not decremented | `a_count_step` |
| Single mode keeps the bus | `a_single_one_xfer` |
| Mask ignored | grant was eligible |
| Configuration accepted during a transfer | legal mode / stable registers |
| Rotation pointer never moves | G5 |
| Priority scan reversed | G4 |

## How to run

Needs SymbiYosys, Yosys and Yices, all in the [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build).

```
./formal/run_all.sh                    # every proof, the covers and the mutants, about 35 s
cd formal && sby -f dma.sby controller # one task
```

Cover witness traces land in `formal/dma_cover/engine_0/*.vcd` and open in GTKWave.

## Files

| File | What it holds |
| --- | --- |
| [`rtl/dma8237.sv`](rtl/dma8237.sv) | The controller: channel registers, modes, FSM, outputs |
| [`rtl/dma_arbiter.sv`](rtl/dma_arbiter.sv) | Fixed and rotating priority |
| [`formal/dma8237_props.sv`](formal/dma8237_props.sv) | Environment, contract assumptions, controller properties, invariants, covers |
| [`formal/dma_arbiter_props.sv`](formal/dma_arbiter_props.sv) | G1-G5 and the inductive strengthening |
| [`formal/dma.sby`](formal/dma.sby) | The four SymbiYosys tasks |
| [`formal/mutants.sh`](formal/mutants.sh), [`formal/run_all.sh`](formal/run_all.sh) | Mutation check and the full run |

## License

MIT, see [LICENSE](LICENSE).
