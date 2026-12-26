# syn/cpu.sh: which processor a build script builds.  Sourced by the scripts that build the whole design
# (syn/a19/build.sh, syn/a20/build.sh, syn/a16/build.sh, syn/a10/build.sh), from the repository root:
#   . syn/cpu.sh
# It reads CPU from the environment and sets CPUDEF (the define), CPUSRC (the source files that go with it) and
# CPUNAME, and prints one line that says which processor the build has, so that nobody builds the wrong one
# unnoticed.  It also runs syn/busdef.sh: no build with another bus timing pair than the one in b64_top.v
# unless the script that sets it is on that check's list.
#   CPU=030   the MC68030 with its MMU (the define CR68030; rtl/mmu/).  The default since 26 December 2026
#             (docs/MMU_SPEC.md 13.5, docs/LOG.md of that day).
#   CPU=020   the MC68020: the one switch that builds the 68020 (the owner's O-42: it stays a build option).
# The debug channel of a build says the same: the second digit of its item `b` is 0 or 1 for a 68020 (without and
# with the FPU) and 2 or 3 for a 68030 (docs/ADAPTER_SPEC.md 15.1).
CPU=${CPU:-030}
case $CPU in
  030|68030) CPU=030; CPUDEF="-DCR68030"; CPUSRC="rtl/mmu/cr_mmu.v rtl/mmu/cr030_mmu.v"; CPUNAME="the 68030 with its MMU (CR68030; debug item b ends in 2, or 3 with the FPU)" ;;
  020|68020) CPU=020; CPUDEF=""; CPUSRC=""; CPUNAME="the 68020 (the build option CPU=020; debug item b ends in 0, or 1 with the FPU)" ;;
  *) echo "syn/cpu.sh: CPU=$CPU is not a processor of this design (030, the default, or 020)"; exit 1 ;;
esac
echo "== $(basename "$(dirname "$0")")/$(basename "$0") ${N:-$1}: the processor is $CPUNAME"
sh syn/busdef.sh || exit 1
