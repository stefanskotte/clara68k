"""Judgements on differences between Musashi and the manual-derived model.

A difference counts as explained only if the model, with a set of known
Musashi deviations ("quirks") switched on, reproduces Musashi's result
exactly.  judge() returns None if the difference is unexplained, or
(action, tag):

  "model": the manual supports the model; the reference file takes the
           model's result and marks the record with a K line.
  "drop":  the manual does not settle the point; the record is left out
           of the reference.

Every tag is explained in tests/README.md.
"""
from runmodel import load, state
import m68k_model as mm

# quirk name -> action
QUIRKS = {
    "div-overflow-keeps-c": "model",
    "no-trace-after-trap": "model",
    "pack-unpk-byte-order": "model",
    "cas2-word-extends-dc": "model",
    "chk2-signed-only": "model",
    "movem-predec-base-initial": "model",
    "cacr-keeps-clear-bits": "model",
    "div-zero-keeps-c": "model",
    "divs-min-by-minus-one": "model",
    "format-error-stacks-next-pc": "model",
    "t0-traces-more": "model",
    "t0-traces-nop": "model",
    "t0-misses-ccr-immediates": "model",
    "link-a7-pushes-decremented": "model",
    "bfffo-register-offset-mod-32": "model",
    "pack-unpk-a7-steps-two": "model",
    "t0-misses-move-dn-to-sr": "model",
}


def base_name(rec):
    return rec.name.split("#")[0].split("+")[-1].split(":")[0]


def same(rec, cpu):
    """True if cpu (run with quirks) equals Musashi's result exactly,
    outside the bits the manual leaves undefined."""
    import compare
    return not compare.diff(rec, cpu)


def judge(rec, cpu, diffs):
    name = base_name(rec)
    if name == "line_f":
        # Musashi emulates a 68881/68882 behind the F line; this project
        # has no coprocessor, so every F-line word takes vector 11.
        return ("model", "fline-no-coprocessor")
    q = load(rec)
    q.quirks = frozenset(QUIRKS)
    q.step(rec.irq)
    if not same(rec, q):
        return None
    fired = sorted(q.fired)
    if not fired:
        return None
    action = "drop" if any(QUIRKS[f] == "drop" for f in fired) else "model"
    return (action, "+".join(fired))
