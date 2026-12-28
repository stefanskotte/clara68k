#!/usr/bin/env python3
"""tb/restart/gen.py: the instruction forms of the restart sweep.  Writes cases.s (one set-up and one block of
code per form) and cases.txt (index, name, state, class) into the directory given.

A form is: a name, the state it runs in (u user, s supervisor), a class (for the tables of README.md), lines of
set-up (run in supervisor state after the common register values are loaded; they may use any register and must
leave it as the form wants it), and the instruction under test.  TGT is a label 64 bytes into the form's block
that leads to the epilogue; R1, R2 and SSP0 are the two data areas and the stack pointer the form starts with."""
import sys

F = []
def form(name, mode, cls, setup, insn):
    F.append((name, mode, cls, setup if isinstance(setup, list) else [setup] if setup else [], insn))

# ---- MOVEM
form('movem_w_pd',      'u', 'movem_w', '', 'movem.l %d0-%d7/%a0-%a6,-(%sp)')
form('movem_r_pi',      'u', 'movem_r', '', 'movem.l (%sp)+,%d0-%d7/%a0-%a6')
form('movem_w_ctl',     'u', 'movem_w', '', 'movem.l %d0-%d3/%a2-%a3,(%a0)')
form('movem_r_ctl',     'u', 'movem_r', '', 'movem.l (%a0),%d0-%d3/%a2-%a3')
form('movem_r_base',    'u', 'movem_r', '', 'movem.l (%a0),%d0-%d1/%a0-%a1/%a3')
form('movem_r_pi_base', 'u', 'movem_r', '', 'movem.l (%a0)+,%d0/%a0/%a2')
form('movem_w_pd_base', 'u', 'movem_w', '', 'movem.l %d0/%a0/%a2,-(%a0)')
form('movem_w_word',    'u', 'movem_w', '', 'movem.w %d0-%d3,(%a1)')
form('movem_r_word',    'u', 'movem_r', '', 'movem.w (%a1),%d0-%d1/%a2')
form('movem_r_cross',   'u', 'movem_r', 'lea R1+0x4F8,%a4', 'movem.l (%a4),%d0-%d3')
form('movem_w_cross',   'u', 'movem_w', 'lea R2+0x4F8,%a4', 'movem.l %d0-%d3,(%a4)')
form('movem_r_d16',     'u', 'movem_r', '', 'movem.l 16(%a0),%d0-%d2')
form('movem_w_idx',     'u', 'movem_w', '', 'movem.l %d0-%d2,(8,%a1,%d7.w)')
form('movem_w_pd_sup',  's', 'movem_w', '', 'movem.l %d0-%d3/%a0-%a1,-(%sp)')
form('movem_r_pi_sup',  's', 'movem_r', '', 'movem.l (%sp)+,%d0-%d3/%a0-%a1')

# ---- MOVE memory to memory, every pair of classes
SRC = [('ind', '(%a0)', []), ('pi', '(%a0)+', []), ('pd', '-(%a0)', []), ('d16', '8(%a0)', []),
       ('idx', '(4,%a0,%d7.w)', []), ('mi', '([%a0])', ['move.l #R2+0x180,(%a0)']),
       ('mipost', '([8,%a2],%d7.w*4,4)', ['move.l #R2+0x680,8(%a2)']), ('abs', 'R1+0x700', []),
       ('pc', 'TGT+8(%pc)', []), ('imm', '#0x13572468', [])]
DST = [('ind', '(%a1)', []), ('pi', '(%a1)+', []), ('pd', '-(%a1)', []), ('d16', '8(%a1)', []),
       ('idx', '(4,%a1,%d7.w)', []), ('mi', '([%a3])', ['move.l #R1+0x380,(%a3)']), ('abs', 'R2+0x700', [])]
for sn, s, ss in SRC:
    for dn, d, ds in DST:
        form('move_l_%s_%s' % (sn, dn), 'u', 'move_mm' if sn != 'imm' else 'move_w1', ss + ds, 'move.l %s,%s' % (s, d))
form('move_b_ind_pi',   'u', 'move_mm', '', 'move.b (%a0),(%a1)+')
form('move_w_pi_pd',    'u', 'move_mm', '', 'move.w (%a0)+,-(%a1)')
form('move_l_r_d',      'u', 'move_r1', '', 'move.l (%a0),%d0')
form('move_l_d_w',      'u', 'move_w1', '', 'move.l %d0,(%a1)')
form('move_l_pi_d',     'u', 'move_r1', '', 'move.l (%a0)+,%d0')
form('move_l_d_pd',     'u', 'move_w1', '', 'move.l %d0,-(%a1)')
form('move_l_mis_r',    'u', 'move_r1', 'lea R1+0x82,%a0', 'move.l (%a0),%d0')
form('move_l_mis_mm',   'u', 'move_mm', ['lea R1+0x82,%a0', 'lea R2+0x83,%a1'], 'move.l (%a0),(%a1)')
form('move_l_cross_r',  'u', 'move_mm', '', 'move.l (%a4),(%a1)')
form('move_l_cross_w',  'u', 'move_mm', '', 'move.l (%a0),(%a4)')
form('move_w_cross',    'u', 'move_mm', 'lea R1+0x4FF,%a4', 'move.w (%a4),(%a1)')

# ---- two reads feeding a calculation
form('cmpm_b', 'u', 'two_reads', '', 'cmpm.b (%a0)+,(%a1)+')
form('cmpm_w', 'u', 'two_reads', '', 'cmpm.w (%a0)+,(%a1)+')
form('cmpm_l', 'u', 'two_reads', '', 'cmpm.l (%a0)+,(%a1)+')
form('addx_b', 'u', 'two_reads_w', '', 'addx.b -(%a0),-(%a1)')
form('addx_l', 'u', 'two_reads_w', '', 'addx.l -(%a0),-(%a1)')
form('subx_w', 'u', 'two_reads_w', '', 'subx.w -(%a0),-(%a1)')
form('abcd',   'u', 'two_reads_w', '', 'abcd -(%a0),-(%a1)')
form('sbcd',   'u', 'two_reads_w', '', 'sbcd -(%a0),-(%a1)')
form('pack',   'u', 'two_reads_w', '', 'pack -(%a0),-(%a1),#0x30')
form('unpk',   'u', 'two_reads_w', '', 'unpk -(%a0),-(%a1),#0x3030')

# ---- the same, with both operands in one page of 256 bytes (what a protected page or a snooped register block gives)
SP = 'lea R1+0x90,%a1'
form('cmpm_l_same',   'u', 'same_page', SP, 'cmpm.l (%a0)+,(%a1)+')
form('addx_l_same',   'u', 'same_page', SP, 'addx.l -(%a0),-(%a1)')
form('abcd_same',     'u', 'same_page', SP, 'abcd -(%a0),-(%a1)')
form('move_l_same',   'u', 'same_page', '', 'move.l (%a0),8(%a0)')
form('move_l_same_pi','u', 'same_page', SP, 'move.l (%a0)+,(%a1)+')
form('move_w_same_pd','u', 'same_page', SP, 'move.w -(%a0),-(%a1)')
form('move_mi_same',  'u', 'same_page', 'move.l #R1+0x90,(%a0)', 'move.l ([%a0]),%d0')
form('add_mi_same',   'u', 'same_page', 'move.l #R1+0x90,(%a0)', 'add.l %d1,([%a0])')
form('pea_stack_r',   'u', 'same_page', 'lea SSP0+0x20,%a0', 'move.l (%a0),-(%sp)')
form('pop_stack_w',   'u', 'same_page', 'lea SSP0+0x20,%a0', 'move.l (%sp)+,(%a0)')

# ---- MOVEP
form('movep_l_w', 'u', 'movep_w', '', 'movep.l %d0,0(%a0)')
form('movep_w_w', 'u', 'movep_w', '', 'movep.w %d0,0(%a0)')
form('movep_l_r', 'u', 'movep_r', '', 'movep.l 0(%a0),%d0')
form('movep_w_r', 'u', 'movep_r', '', 'movep.w 0(%a0),%d1')

# ---- the locked instructions
form('tas',        'u', 'rmw', '', 'tas (%a0)')
form('tas_d16',    'u', 'rmw', '', 'tas 8(%a0)')
form('cas_l_eq',   'u', 'rmw', 'move.l (%a0),%d0', 'cas.l %d0,%d1,(%a0)')
form('cas_l_ne',   'u', 'rmw', '', 'cas.l %d0,%d1,(%a0)')
form('cas_w_eq',   'u', 'rmw', 'move.w (%a0),%d0', 'cas.w %d0,%d1,(%a0)')
form('cas_b_eq',   'u', 'rmw', 'move.b (%a0),%d0', 'cas.b %d0,%d1,(%a0)')
form('cas2_l_eq',  'u', 'rmw2', ['move.l (%a0),%d0', 'move.l (%a1),%d1'], 'cas2.l %d0:%d1,%d2:%d3,(%a0):(%a1)')
form('cas2_l_ne1', 'u', 'rmw2', ['move.l (%a1),%d1'], 'cas2.l %d0:%d1,%d2:%d3,(%a0):(%a1)')
form('cas2_l_ne2', 'u', 'rmw2', ['move.l (%a0),%d0'], 'cas2.l %d0:%d1,%d2:%d3,(%a0):(%a1)')
form('cas2_w_eq',  'u', 'rmw2', ['move.w (%a0),%d0', 'move.w (%a1),%d1'], 'cas2.w %d0:%d1,%d2:%d3,(%a0):(%a1)')

# ---- bit fields
for n in ('bfchg', 'bfset', 'bfclr', 'bftst'):
    form(n + '_5', 'u', 'bf5_w' if n != 'bftst' else 'bf5_r', '', '%s (%%a0){#6:#32}' % n)
form('bfins_5',  'u', 'bf5_w', '', 'bfins %d0,(%a0){#6:#32}')
form('bfextu_5', 'u', 'bf5_r', '', 'bfextu (%a0){#6:#32},%d1')
form('bfexts_5', 'u', 'bf5_r', '', 'bfexts (%a0){#6:#32},%d1')
form('bfffo_5',  'u', 'bf5_r', '', 'bfffo (%a0){#6:#32},%d1')
form('bfset_5z', 'u', 'bf5_w', ['clr.l (%a0)', 'clr.b 4(%a0)'], 'bfset (%a0){#6:#32}')
form('bfclr_5z', 'u', 'bf5_w', ['clr.l (%a0)', 'move.b #0xFF,4(%a0)'], 'bfclr (%a0){#6:#32}')
form('bfchg_2',  'u', 'bf_w', '', 'bfchg (%a0){#4:#12}')
form('bfchg_3',  'u', 'bf_w', '', 'bfchg (%a0){#4:#20}')
form('bfins_4',  'u', 'bf_w', '', 'bfins %d0,(%a0){#3:#29}')
form('bfextu_3', 'u', 'bf_r', '', 'bfextu (%a0){#4:#20},%d1')
form('bfchg_5d', 'u', 'bf5_w', ['moveq #-10,%d2', 'moveq #0,%d3'], 'bfchg 4(%a0){%d2:%d3}')

# ---- CHK2, CMP2, CHK
B = ['move.l #0,(%a0)', 'move.l #0x7FFFFFFF,4(%a0)']
form('cmp2_l',     'u', 'two_reads', B, 'cmp2.l (%a0),%d0')
form('chk2_l_in',  'u', 'two_reads', B, 'chk2.l (%a0),%d0')
form('chk2_l_out', 'u', 'exc_own', B, 'chk2.l (%a0),%d1')
form('cmp2_b',     'u', 'two_reads', '', 'cmp2.b (%a0),%d4')
form('chk_w_in',   'u', 'read1', 'move.w #0x100,(%a0)', 'chk.w (%a0),%d4')
form('chk_w_out',  'u', 'exc_own', 'move.w #2,(%a0)', 'chk.w (%a0),%d4')

# ---- flow and stack
form('pea',        'u', 'push', '', 'pea 8(%a0)')
form('pea_mi',     'u', 'push', 'move.l #R2+0x180,(%a0)', 'pea ([%a0],12)')
form('lea_mi',     'u', 'read1', 'move.l #R2+0x180,(%a0)', 'lea ([%a0],12),%a2')
form('jsr_abs',    'u', 'push', '', 'jsr TGT')
form('jsr_mi',     'u', 'push', 'move.l #TGT,(%a0)', 'jsr ([%a0])')
form('jmp_mi',     'u', 'read1', 'move.l #TGT,(%a0)', 'jmp ([%a0])')
form('bsr',        'u', 'push', '', 'bsr.w TGT')
form('rts',        'u', 'pop', 'move.l #TGT,SSP0', 'rts')
form('rtd',        'u', 'pop', 'move.l #TGT,SSP0', 'rtd #8')
form('rtr',        'u', 'pop2', ['move.w #0x000A,SSP0', 'move.l #TGT,SSP0+2'], 'rtr')
form('rte_0',      's', 'pop2', ['clr.w -(%sp)', 'pea TGT', 'move.w #0x000A,-(%sp)'], 'rte')
form('rte_0_sup',  's', 'pop2', ['clr.w -(%sp)', 'pea TGT', 'move.w #0x200A,-(%sp)'], 'rte')
form('rte_2',      's', 'pop2', ['move.l #0x55AA1234,-(%sp)', 'move.w #0x2018,-(%sp)', 'pea TGT', 'move.w #0x000A,-(%sp)'], 'rte')
form('rte_1',      's', 'pop2', ['clr.w -(%sp)', 'pea TGT', 'move.w #0x200A,-(%sp)', 'move.w #0x1000,-(%sp)', 'pea TGT', 'move.w #0x2000,-(%sp)'], 'rte')
form('link',       'u', 'push', '', 'link.w %a5,#-16')
form('link_l',     'u', 'push', '', 'link.l %a5,#-0x40')
form('unlk',       'u', 'pop', 'lea SSP0+0x20,%a5', 'unlk %a5')
form('rts_odd',    'u', 'exc_own', 'move.l #TGT+1,SSP0', 'rts')
form('jmp_odd',    'u', 'exc_own', 'lea TGT+1,%a2', 'jmp (%a2)')

# ---- SR and CCR with memory, MOVES
form('move_to_sr',   's', 'read1', 'move.w #0x2304,(%a0)', 'move.w (%a0),%sr')
form('move_to_sr_u', 's', 'read1', 'move.w #0x0004,(%a0)', 'move.w (%a0),%sr')
form('move_from_sr', 's', 'write1', '', 'move.w %sr,(%a1)')
form('move_to_ccr',  'u', 'read1', '', 'move.w (%a0),%ccr')
form('move_from_ccr','u', 'write1', '', 'move.w %ccr,(%a1)')
MS = ['moveq #1,%d7', 'movec %d7,%sfc', 'movec %d7,%dfc']
form('moves_w',      's', 'write1', MS, 'moves.l %d0,(%a1)')
form('moves_r',      's', 'read1', MS, 'moves.l (%a0),%d1')
form('moves_w_pi',   's', 'write1', MS, 'moves.w %d0,(%a1)+')

# ---- one read, and read-modify-write on memory
form('add_r',      'u', 'read1', '', 'add.l (%a0)+,%d0')
form('cmp_r_pd',   'u', 'read1', '', 'cmp.w -(%a0),%d1')
form('and_r_mi',   'u', 'read2', 'move.l #R2+0x180,(%a0)', 'and.l ([%a0]),%d2')
form('tst_r',      'u', 'read1', '', 'tst.l (%a0)')
form('cmpi_r',     'u', 'read1', '', 'cmpi.l #0x12345678,(%a0)')
form('btst_r',     'u', 'read1', '', 'btst #1,(%a0)')
form('addq_l',     'u', 'rw', '', 'addq.l #1,(%a0)')
form('addq_w_pi',  'u', 'rw', '', 'addq.w #3,(%a0)+')
form('not_l',      'u', 'rw', '', 'not.l (%a0)')
form('neg_b_pd',   'u', 'rw', '', 'neg.b -(%a0)')
form('asl_w',      'u', 'rw', '', 'asl.w (%a0)')
form('roxr_w',     'u', 'rw', '', 'roxr.w 8(%a0)')
form('add_l_dm',   'u', 'rw', '', 'add.l %d0,(%a0)')
form('or_w_d16',   'u', 'rw', '', 'or.w %d1,8(%a0)')
form('eori_l',     'u', 'rw', '', 'eori.l #0x0F0F0F0F,(%a0)')
form('addi_b',     'u', 'rw', '', 'addi.b #0x11,(%a0)')
form('bchg_m',     'u', 'rw', '', 'bchg #3,(%a0)')
form('bset_d',     'u', 'rw', '', 'bset %d0,(%a0)')
form('nbcd',       'u', 'rw', '', 'nbcd (%a0)')
form('subq_mi',    'u', 'rw2', 'move.l #R2+0x180,(%a0)', 'subq.l #1,([%a0])')
form('clr_l',      'u', 'write1', '', 'clr.l (%a1)')
form('st',         'u', 'write1', '', 'st (%a1)')
form('addq_cross', 'u', 'rw', '', 'addq.l #1,(%a4)')

# ---- multiply and divide with a memory operand
form('divs_w',     'u', 'read1', 'move.w #7,(%a0)', 'divs.w (%a0),%d0')
form('muls_w_pi',  'u', 'read1', '', 'muls.w (%a0)+,%d1')
form('divul_l',    'u', 'read1', 'move.l #1000,(%a0)', 'divul.l (%a0),%d2:%d3')
form('mulu_l',     'u', 'read1', '', 'mulu.l (%a0),%d4:%d5')
form('divs_l_pi',  'u', 'read1', 'move.l #-77,(%a0)', 'divs.l (%a0)+,%d1')

# ---- the instruction's own exception: the frame's pushes are bus cycles too
form('trap_u',       'u', 'exc_own', '', 'trap #3')
form('trap_s',       's', 'exc_own', '', 'trap #3')
form('trapv',        'u', 'exc_own', '', 'trapt')
form('illegal_s',    's', 'exc_own', '', 'illegal')
form('divu_zero_pi', 'u', 'exc_own', 'clr.w (%a1)', 'divu.w (%a1)+,%d0')
form('divu_zero_s',  's', 'exc_own', 'clr.w (%a1)', 'divu.w (%a1)+,%d0')
form('divs_zero_l',  's', 'exc_own', 'clr.l -4(%a1)', 'divs.l -(%a1),%d2')
form('chk_out_s',    's', 'exc_own', 'move.w #2,(%a0)', 'chk.w (%a0)+,%d4')
form('priv_u',       'u', 'exc_own', '', 'move.w (%a0)+,%sr')
form('jmp_odd_s',    's', 'exc_own', 'lea TGT+1,%a2', 'jmp (%a2)')
form('linef_s',      's', 'exc_own', '', '.word 0xFE00')

# ---- the FPU
PK = ['move.l #0x00010000,(%a0)', 'move.l #0x12345678,4(%a0)', 'move.l #0x90000000,8(%a0)']
form('fmove_s_r',   'u', 'fp_r', 'move.l #0x40490FDB,(%a0)', 'fmove.s (%a0),%fp0')
form('fmove_d_r',   'u', 'fp_r', ['move.l #0x400921FB,(%a0)', 'move.l #0x54442D18,4(%a0)'], 'fmove.d (%a0),%fp1')
form('fmove_x_r',   'u', 'fp_r', 'fmove.x %fp3,(%a0)', 'fmove.x (%a0),%fp2')
form('fmove_p_r',   'u', 'fp_r', PK, 'fmove.p (%a0),%fp3')
form('fmove_l_r',   'u', 'fp_r1', '', 'fmove.l (%a0)+,%fp0')
form('fmove_w_r',   'u', 'fp_r1', '', 'fmove.w (%a0),%fp0')
form('fadd_d_pi',   'u', 'fp_r', ['move.l #0x400921FB,(%a0)', 'move.l #0x54442D18,4(%a0)'], 'fadd.d (%a0)+,%fp0')
form('fmul_x_pd',   'u', 'fp_r', 'fmove.x %fp5,-12(%a0)', 'fmul.x -(%a0),%fp1')
form('fmove_d_cross','u', 'fp_r', ['lea R1+0x4FA,%a4', 'fmove.d %fp2,(%a4)'], 'fmove.d (%a4),%fp0')
form('ftst_x_r',    'u', 'fp_r', 'fmove.x %fp1,(%a0)', 'ftst.x (%a0)')
form('fmove_s_w',   'u', 'fp_w1', '', 'fmove.s %fp0,(%a1)')
form('fmove_d_w',   'u', 'fp_w', '', 'fmove.d %fp1,(%a1)')
form('fmove_x_w',   'u', 'fp_w', '', 'fmove.x %fp2,(%a1)')
form('fmove_p_w',   'u', 'fp_w', '', 'fmove.p %fp1,(%a1){#5}')
form('fmove_l_w_pi','u', 'fp_w1', '', 'fmove.l %fp5,(%a1)+')
form('fmove_w_w',   'u', 'fp_w1', '', 'fmove.w %fp5,(%a1)')
form('fmove_x_w_pd','u', 'fp_w', '', 'fmove.x %fp2,-(%a1)')
form('fmove_d_w_cross','u', 'fp_w', 'lea R2+0x4FA,%a4', 'fmove.d %fp1,(%a4)')
form('fmovem_x_w',  'u', 'fp_w', '', 'fmovem.x %fp0-%fp3,(%a1)')
form('fmovem_x_w_pd','u', 'fp_w', '', 'fmovem.x %fp0-%fp7,-(%sp)')
form('fmovem_x_r',  'u', 'fp_r', 'fmovem.x %fp0-%fp3,(%a0)', 'fmovem.x (%a0),%fp4-%fp7')
form('fmovem_x_r_pi','u', 'fp_r', ['fmovem.x %fp4-%fp5,SSP0'], 'fmovem.x (%sp)+,%fp0-%fp1')
form('fmovem_c_w',  'u', 'fp_w', '', 'fmovem.l %fpcr/%fpsr/%fpiar,(%a1)')
form('fmovem_c_r',  'u', 'fp_r', ['move.l #0x10,(%a0)', 'clr.l 4(%a0)', 'move.l #0x1234,8(%a0)'], 'fmovem.l (%a0),%fpcr/%fpsr/%fpiar')
form('fmove_fpcr_r','u', 'fp_r1', 'move.l #0x20,(%a0)', 'fmove.l (%a0),%fpcr')
form('fmove_fpsr_w','u', 'fp_w1', '', 'fmove.l %fpsr,(%a1)')
form('fsave',       's', 'fp_w', 'fmove.x %fp1,%fp2', 'fsave (%a1)')
form('fsave_pd',    's', 'fp_w', 'fmove.x %fp1,%fp2', 'fsave -(%sp)')
form('frestore',    's', 'fp_r', ['fmove.x %fp1,%fp2', 'fsave (%a0)'], 'frestore (%a0)')
form('frestore_pi', 's', 'fp_r', ['fmove.x %fp1,%fp2', 'fsave -(%sp)'], 'frestore (%sp)+')
form('frestore_null','s', 'fp_r1', 'clr.l (%a0)', 'frestore (%a0)')

def main(out):
    s = ['| made by tb/restart/gen.py: do not edit', '        .section .tab,"a"', '        .globl casetab,epilogue', 'casetab:']
    s.append('        .long %d,epilogue,h_bus,hb_end' % len(F))
    for i, f in enumerate(F):
        s.append('        .long 0,setup_%d,t_%d,%d' % (i, i, 0x2015 if f[1] == 's' else 0x0015))
    for i, (name, mode, cls, setup, insn) in enumerate(F):
        tg = 'tgt_%d' % i
        s += ['        .text', '| %s' % name, 'setup_%d:' % i, '        lea SSP0,%a0', '        move.l %a0,%usp',
              '        fmovem.x fpdef,%fp0-%fp7', '        fmove.l #0,%fpcr', '        fmove.l #0,%fpsr', '        fmove.l #0,%fpiar',
              '        movem.l regdef,%d0-%d7/%a0-%a6']
        if mode == 's': s.append('        lea SSP0,%sp')
        s += ['        ' + l.replace('TGT', tg) for l in setup]
        s += ['        clr.w -(%sp)', '        pea t_%d' % i, '        move.w 0x08000304,-(%sp)', '        nop', '        nop', '        rte']
        s += ['        .section .tcode,"ax"', '        .balign 256', 't_%d:' % i, '        ' + insn.replace('TGT', tg),
              '        jmp epilogue', '        .skip t_%d+0x40-.' % i, '%s:    jmp epilogue' % tg,
              '        .long 0x2468ACE0,0x13579BDF,0x0BADF00D,0x600DCAFE']
    open(out + '/cases.s', 'w').write('\n'.join(s) + '\n')
    open(out + '/cases.txt', 'w').write(''.join('%d %s %s %s %s\n' % (i, f[0], f[1], f[2], f[4].replace(' ', '_')) for i, f in enumerate(F)))
    print('%d forms' % len(F))

if __name__ == '__main__':
    main(sys.argv[1])
