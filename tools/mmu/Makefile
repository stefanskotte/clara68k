# tools/mmu/Makefile: the reference model of the 68030's MMU and its checks (row A20; docs/MMU_SPEC.md section 13).
#   make -C tools/mmu check      the model against the chip's recorded cases (three cache policies), the vector
#                                files are what the generator makes, the vectors replayed          (seconds)
#   make -C tools/mmu mutants    the must-fail checks: every rule broken in turn                   (about a minute)
#   make -C tools/mmu vectors    write tests/mmu/vec/ again
PY = python3

check:
	$(PY) test_chip.py
	$(PY) test_chip.py --policy unbounded
	$(PY) test_chip.py --policy idx512
	$(PY) gen_vectors.py --check
	$(PY) check_vectors.py

mutants:
	$(PY) mutants.py

vectors:
	$(PY) gen_vectors.py

all: check mutants

.PHONY: check mutants vectors all
