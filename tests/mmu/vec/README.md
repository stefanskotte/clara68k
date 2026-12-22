# Test vectors for the MMU block

Made by `tools/mmu/gen_vectors.py` from the reference model (`tools/mmu/mmu_model.py`) with this design's
translation cache (512 entries by index). **Do not edit**: `make -C tools/mmu check` makes them again and
compares. The format is in the generator's head; `tools/mmu/check_vectors.py` reads them as the unit bench of
`docs/MMU_SPEC.md` 13.2 will. `tools/mmu/README.md` says what is in each file.
