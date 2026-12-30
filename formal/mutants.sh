#!/usr/bin/env bash
# Mutation check for the property set: plant one bug at a time and make sure
# a proof fails. A property set that still passes on a broken design is
# missing a property.
#
#   ./formal/mutants.sh
#
# Each mutant is a one-line sed edit applied to a scratch copy of the RTL.
set -u
cd "$(dirname "$0")"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

#        name                      file             task        sed edit
MUTANTS=(
  "grant_without_hlda|dma8237.sv|controller|s/end else if (hlda) begin/end else if (1'b1) begin/"
  "count_not_decremented|dma8237.sv|controller|s/count\[ch\] <= count\[ch\] - 1'b1;/count[ch] <= count[ch];/"
  "single_mode_keeps_bus|dma8237.sv|controller|s/default:     keep_going = 1'b0;/default:     keep_going = !tc;/"
  "mask_ignored|dma8237.sv|controller|s/assign eligible = dreq \& ~mask \& armed;/assign eligible = dreq \& armed;/"
  "config_while_busy|dma8237.sv|controller|s/XFER: begin/XFER: begin if (cfg_we) mode[cfg_ch] <= cfg_mode;/"
  "rotation_never_moves|dma_arbiter.sv|arbiter|s/assign next_top = index_of(grant) + 1'b1;/assign next_top = index_of(grant);/"
  "fixed_priority_reversed|dma_arbiter.sv|arbiter|s/for (k = N - 1; k >= 0; k = k - 1)/for (k = 0; k < N; k = k + 1)/"
)

printf "%-26s %-12s %-10s %s\n" "mutant" "task" "result" "property that failed"
for m in "${MUTANTS[@]}"; do
    IFS='|' read -r name file task edit <<< "$m"
    dir="$WORK/$name"
    mkdir -p "$dir/rtl" "$dir/formal"
    cp ../rtl/*.sv "$dir/rtl/"
    cp ./*.sv ./dma.sby "$dir/formal/"
    sed -i "$edit" "$dir/rtl/$file"
    if cmp -s "../rtl/$file" "$dir/rtl/$file"; then
        printf "%-26s %-12s %-10s %s\n" "$name" "$task" "NOT APPLIED" "(sed edit matched nothing)"
        continue
    fi
    ( cd "$dir/formal" && timeout 600 sby -f dma.sby "$task" > run.log 2>&1 )
    if grep -q "DONE (FAIL" "$dir/formal/run.log"; then
        prop=$(grep -m1 -o "Assert failed in [^:]*: [^ ]*\|failed assertion [^ ]*" "$dir/formal/run.log" | head -1)
        [ -z "$prop" ] && prop=$(grep -m1 -o "Assert failed.*" "$dir/formal/run.log")
        # unlabeled assertions report file:line; show the assertion text instead
        if [[ "$prop" =~ ([a-z0-9_]+_props\.sv):([0-9]+) ]]; then
            prop="${prop%%:*}: $(sed -n "${BASH_REMATCH[2]}p" "${BASH_REMATCH[1]}" | sed 's/^ *//; s/ *\/\/.*$//')"
        fi
        printf "%-26s %-12s %-10s %s\n" "$name" "$task" "caught" "$prop"
    elif grep -q "DONE (ERROR" "$dir/formal/run.log"; then
        printf "%-26s %-12s %-10s %s\n" "$name" "$task" "ERROR" "(mutant did not compile)"
    else
        printf "%-26s %-12s %-10s %s\n" "$name" "$task" "MISSED" "every proof still passes"
    fi
done
