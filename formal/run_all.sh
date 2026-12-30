#!/usr/bin/env bash
# Runs every proof, the covers and the mutation check, and writes a summary.
#
#   ./formal/run_all.sh          (about 1 minute; needs SymbiYosys, Yosys and Yices)
set -u
cd "$(dirname "$0")"
out=../results/proofs.txt
mkdir -p ../results
{
    echo "SymbiYosys results for formal/dma.sby"
    echo
    sby -f dma.sby > sby.log 2>&1
    for t in arbiter controller full cover; do
        printf "%-12s %s\n" "$t" "$(grep -m1 -o "\[dma_$t\] DONE (.*" sby.log | sed "s/\[dma_$t\] //")"
        grep -o "\[dma_$t\] summary: successful proof by k-induction." sby.log | sed "s/\[dma_$t\] summary: /             /"
    done
    echo
    echo "Covers reached (step = clock cycles from reset in the witness trace):"
    grep -o "Reached cover statement in step [0-9]* at [^ ]*: [a-z_0-9]*" sby.log | sed 's/Reached cover statement in /  /'
    echo
    echo "Mutation check: each planted bug must make a proof fail"
    ./mutants.sh
} | tee "$out"
rm -f sby.log
