#!/bin/sh
# tb/irqt/run.sh -- interrupts that arrive at any clock (session A7-guru; tests/irqt/README.md).
# Run from tb/ by `make late` and `make irqt` (B = the build directory of the benches, ROOT = the repository).
#   run.sh late   every reference record that can be used, with a request raised at a random clock of its
#                 instruction (tb_ref -L N -s SALT -X): taken before the instruction or after it, nothing between
#   run.sh irqt   compiled programs with requests of random levels at random clocks and a handler that only
#                 counts (tb_core, TB_IRQT): the result must be the one without them
# SEEDS=n (default 5 for late, 6 for irqt) widens or narrows both.
set -e
cd "$ROOT"
case "$1" in
late)
    mkdir -p build/ref
    [ -s build/ref/all.t68 ] || for f in tests/ref/random-*.t68.gz; do python3 tb/select.py all $f; done > build/ref/all.t68 2>/dev/null
    bad=0; n=0
    for L in 3 8 20 40; do for w in 0 3; do s=1; while [ $s -le ${SEEDS:-5} ]; do
        if [ "$CPU" = 030 ]; then
            # (S8b) the core as a 68030: the one kind of record that a 68030 answers differently from the 68020's
            # reference (a word $F000 to $F03F in user state: vector 8 for 11) is allowed, and no other
            # (tb/mmu_rx/ref030.py -late); `explained` counts the runs in which it was met
            out=$("$B/tb_ref" build/ref/all.t68 -L $L -s $s -w $w -X -f 4) || {
                echo "$out" > build/ref/late030.out
                if python3 tb/mmu_rx/ref030.py -late build/ref/all.t68 build/ref/late030.out > build/ref/late030.chk; then explained=$((explained+1))
                else bad=$((bad+1)); echo "L=$L waits=$w salt=$s:"; cat build/ref/late030.chk; echo "$out" | grep -v "^failing groups" | cut -c1-400; fi; }
        else
        out=$("$B/tb_ref" build/ref/all.t68 -L $L -s $s -w $w -X -f 4) || { bad=$((bad+1)); echo "L=$L waits=$w salt=$s:"; echo "$out" | grep -v "^failing groups" | cut -c1-400; }
        fi
        n=$((n+1)); last=$out; s=$((s+1))
    done; done; done
    echo "$last" | grep "^late interrupts"
    echo "late interrupts: $n runs, $bad with a failure${explained:+; in $explained runs the one record that a 68030 answers with vector 8 where the reference of the 68020 has 11, and nothing else}"
    [ $bad = 0 ]
    ;;
irqt)
    P=build/irqt; mkdir -p $P
    make -s -C bench/loads >/dev/null
    m68k-elf-gcc -m68020 -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie -fno-tree-loop-distribute-patterns \
        -fno-asynchronous-unwind-tables -c tests/irqt/mix.c -o $P/mix.o
    m68k-elf-ld -T bench/bench_c.ld $P/mix.o -o $P/mix.elf 2>/dev/null
    m68k-elf-objcopy -O binary $P/mix.elf $P/mix.bin
    bad=0; n=0; irqs=0
    for prog in $P/mix.bin build/loads/bench_c.bin build/loads/cc.bin build/loads/copy.bin build/loads/os.bin; do
        want=$("$B/tb_core" $prog 2 | sed -n 's/^result d0=\([0-9a-f]*\) .*/\1/p')
        [ -n "$want" ] || { echo "$prog: no result without interrupts"; exit 1; }
        for u in 0 1; do for t in 50 61 97 150 333; do for w in 0 1 3; do s=1; g=$((t*(1+w))); while [ $s -le ${SEEDS:-6} ]; do
            if [ $u = 1 ]; then r=$(TB_IRQT_USER=1 TB_IRQT=$g TB_WAITS=$w TB_SEED=$((s*7919+t)) TB_CLOCKS=100000000 "$B/tb_core" $prog 2 2>&1 | tr '\n' ' ')
            else r=$(TB_IRQT=$g TB_WAITS=$w TB_SEED=$((s*7919+t)) TB_CLOCKS=100000000 "$B/tb_core" $prog 2 2>&1 | tr '\n' ' '); fi
            n=$((n+1)); k=$(echo "$r" | sed -n 's/^interrupts taken \([0-9]*\), counted by the handler \([0-9]*\) .*/\1 \2/p')
            set -- $k; irqs=$((irqs + ${1:-0}))
            case "$r" in *"result d0=$want "*) [ "$1" = "$2" ] && [ "${1:-0}" -gt 0 ] || { bad=$((bad+1)); echo "$prog user=$u gap=$t waits=$w seed=$s: $r"; };;
                         *) bad=$((bad+1)); echo "$prog user=$u gap=$t waits=$w seed=$s: $r";; esac
            case "$r" in *BAD*) bad=$((bad+1)); echo "$prog user=$u gap=$t waits=$w seed=$s: $r";; esac
            s=$((s+1))
        done; done; done; done
        echo "$prog: d0=$want"
    done
    echo "transparent interrupts: $n runs, $irqs interrupts, $bad with a failure"
    [ $bad = 0 ]
    ;;
*) echo "usage: run.sh late|irqt"; exit 2;;
esac
